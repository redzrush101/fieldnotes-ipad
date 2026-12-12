import AVFoundation
import Observation
import SwiftUI
import UIKit

// MARK: - Result

/// The finished recording handed back to the note editor.
struct AudioRecordingResult: Equatable {
    let url: URL
    let duration: TimeInterval

    init(url: URL, duration: TimeInterval) {
        self.url = url
        self.duration = duration
    }
}

// MARK: - Pure helpers

/// Foundation-only formatting used by the recorder UI and by the note
/// attachment integration. Kept free of AVFoundation so the logic can be
/// exercised without a microphone.
enum AudioRecordingFormatting {
    /// The public uniform type identifier for an AAC file in an MPEG-4
    /// container (`.m4a`), as stored on a note attachment.
    static let audioTypeIdentifier = "public.mpeg-4-audio"

    /// A filesystem-friendly attachment name for a recording made at `date`.
    static func attachmentFilename(for date: Date, calendar: Calendar = .current) -> String {
        let components = calendar.dateComponents(
            [.year, .month, .day, .hour, .minute, .second],
            from: date
        )
        return String(
            format: "Recording %04d-%02d-%02d at %02d.%02d.%02d.m4a",
            components.year ?? 0,
            components.month ?? 0,
            components.day ?? 0,
            components.hour ?? 0,
            components.minute ?? 0,
            components.second ?? 0
        )
    }

    /// `m:ss`, or `h:mm:ss` once the recording passes an hour.
    static func formattedDuration(_ duration: TimeInterval) -> String {
        guard duration.isFinite, duration > 0 else { return "0:00" }
        let totalSeconds = Int(duration)
        let hours = totalSeconds / 3_600
        let minutes = (totalSeconds % 3_600) / 60
        let seconds = totalSeconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%d:%02d", minutes, seconds)
    }

    /// Maps AVAudioRecorder's average power (dBFS, roughly −160…0) onto 0…1
    /// for the level meter. Everything below −60 dB is treated as silence so a
    /// quiet room still shows a readable floor.
    static func normalizedLevel(averagePower: Float) -> Double {
        guard averagePower.isFinite else { return 0 }
        let floor: Float = -60
        let clamped = min(0, max(floor, averagePower))
        return Double((clamped - floor) / -floor)
    }
}

// MARK: - Recording engine

/// Owns the AVAudioRecorder/AVAudioPlayer and the values the sheet displays.
@Observable
final class AudioRecorderEngine {
    enum Phase: Equatable {
        case requestingPermission
        case denied
        case recording
        case paused
        case reviewing
        case failed(String)
    }

    private(set) var phase: Phase = .requestingPermission
    private(set) var elapsed: TimeInterval = 0
    private(set) var level: Double = 0
    private(set) var recordedURL: URL?
    private(set) var recordedDuration: TimeInterval = 0
    private(set) var playbackTime: TimeInterval = 0
    private(set) var isPlaying = false
    private(set) var playbackError: String?

    @ObservationIgnored private var recorder: AVAudioRecorder?
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var meterTimer: Timer?
    @ObservationIgnored private var isFinished = false

    /// The finished recording, ready to be stored as a note attachment.
    var result: AudioRecordingResult? {
        guard let recordedURL, recordedDuration > 0 else { return nil }
        return AudioRecordingResult(url: recordedURL, duration: recordedDuration)
    }

    // MARK: Permission

    @MainActor
    func start() async {
        guard phase == .requestingPermission else { return }
        let granted = await Self.requestMicrophonePermission()
        // The sheet may have been dismissed while the permission alert was up.
        guard !isFinished, phase == .requestingPermission else { return }
        guard granted else {
            phase = .denied
            return
        }
        beginRecording()
    }

    @MainActor
    func retry() async {
        switch phase {
        case .denied, .failed:
            isFinished = false
            phase = .requestingPermission
            await start()
        default:
            break
        }
    }

    private static func requestMicrophonePermission() async -> Bool {
        await withCheckedContinuation { continuation in
            AVAudioApplication.requestRecordPermission { granted in
                continuation.resume(returning: granted)
            }
        }
    }

    // MARK: Recording

    @MainActor
    private func beginRecording() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .default, options: [])
            try session.setActive(true)

            let directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("FieldnotesRecordings", isDirectory: true)
            try FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true
            )
            let url = directory.appendingPathComponent(
                AudioRecordingFormatting.attachmentFilename(for: .now)
            )

            let settings: [String: Any] = [
                AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                AVSampleRateKey: 44_100.0,
                AVNumberOfChannelsKey: 1,
                AVEncoderBitRateKey: 128_000,
                AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
            ]
            let recorder = try AVAudioRecorder(url: url, settings: settings)
            recorder.isMeteringEnabled = true
            guard recorder.prepareToRecord(), recorder.record() else {
                throw AudioRecorderEngineError.couldNotStart
            }

            self.recorder = recorder
            recordedURL = url
            recordedDuration = 0
            playbackTime = 0
            playbackError = nil
            elapsed = 0
            level = 0
            isPlaying = false
            phase = .recording
            startMetering()
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    @MainActor
    func pause() {
        guard phase == .recording, let recorder else { return }
        recorder.pause()
        phase = .paused
        level = 0
    }

    @MainActor
    func resume() {
        guard phase == .paused, let recorder else { return }
        recorder.record()
        phase = .recording
    }

    @MainActor
    func stop() {
        guard (phase == .recording || phase == .paused), let recorder else { return }
        let duration = recorder.currentTime
        recorder.stop()
        self.recorder = nil
        recordedDuration = max(duration, 0)
        elapsed = recordedDuration
        level = 0
        phase = .reviewing
        preparePlayback()
    }

    // MARK: Playback

    @MainActor
    private func preparePlayback() {
        guard let recordedURL else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [])
            try session.setActive(true)

            let player = try AVAudioPlayer(contentsOf: recordedURL)
            player.prepareToPlay()
            self.player = player
            playbackTime = 0
            isPlaying = false
        } catch {
            playbackError = "Playback isn't available for this recording."
        }
    }

    @MainActor
    func togglePlayback() {
        guard let player else { return }
        if player.isPlaying {
            player.pause()
            isPlaying = false
            playbackTime = player.currentTime
        } else {
            if player.currentTime >= player.duration {
                player.currentTime = 0
            }
            player.play()
            isPlaying = true
        }
    }

    // MARK: Metering

    @MainActor
    private func startMetering() {
        guard meterTimer == nil else { return }
        meterTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.sample()
            }
        }
    }

    @MainActor
    private func sample() {
        switch phase {
        case .recording:
            guard let recorder else { return }
            // An interruption (call, another app taking the microphone)
            // stops the recorder without telling the sheet; treat it as a
            // normal stop so the take stays available for playback.
            guard recorder.isRecording else {
                stop()
                return
            }
            recorder.updateMeters()
            elapsed = recorder.currentTime
            level = AudioRecordingFormatting.normalizedLevel(
                averagePower: recorder.averagePower(forChannel: 0)
            )
        case .reviewing:
            guard let player else { return }
            if player.isPlaying {
                playbackTime = player.currentTime
            } else if isPlaying {
                isPlaying = false
                playbackTime = 0
            }
        default:
            break
        }
    }

    // MARK: Teardown

    /// Stops audio and timers. The temporary file is left in place for the
    /// caller, which reads it when saving the attachment.
    @MainActor
    func finish() {
        isFinished = true
        meterTimer?.invalidate()
        meterTimer = nil
        recorder?.stop()
        recorder = nil
        player?.stop()
        player = nil
        isPlaying = false
        try? AVAudioSession.sharedInstance().setActive(
            false,
            options: .notifyOthersOnDeactivation
        )
    }

    /// Stops audio and deletes the unfinished recording.
    @MainActor
    func discard() {
        finish()
        if let recordedURL {
            try? FileManager.default.removeItem(at: recordedURL)
        }
        recordedURL = nil
    }
}

private enum AudioRecorderEngineError: LocalizedError {
    case couldNotStart

    var errorDescription: String? {
        "The recorder could not start. Check that no other app is using the microphone."
    }
}

// MARK: - Sheet

/// Records a voice attachment for a note: asks for microphone access, records
/// AAC audio into a temporary `.m4a`, meters the input live, and lets the
/// person listen back before handing the file to `onFinish`.
struct AudioRecorderView: View {
    let onFinish: (AudioRecordingResult) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var engine = AudioRecorderEngine()
    @State private var transcriber = TranscriptionController()
    @State private var levels = Array(repeating: 0.05, count: 40)

    init(onFinish: @escaping (AudioRecordingResult) -> Void) {
        self.onFinish = onFinish
    }

    var body: some View {
        NavigationStack {
            content
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(uiColor: .systemBackground))
                .navigationTitle("Audio Recording")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") {
                            engine.discard()
                            dismiss()
                        }
                    }
                }
                .task { await engine.start() }
                .task(id: engine.phase) { await prepareTranscript() }
                .onDisappear {
                    transcriber.cancel()
                    engine.finish()
                }
        }
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        switch engine.phase {
        case .requestingPermission:
            VStack(spacing: 16) {
                ProgressView()
                Text("Requesting microphone access…")
                    .foregroundStyle(.secondary)
            }
        case .denied:
            ContentUnavailableView {
                Label("Microphone access is off", systemImage: "mic.slash")
            } description: {
                Text(
                    "Fieldnotes needs microphone access to record audio for your notes. "
                        + "You can turn it on in Settings."
                )
            } actions: {
                Button("Open Settings") { openSettings() }
                    .buttonStyle(.borderedProminent)
                    .tint(Color(uiColor: .systemYellow))
                Button("Try again") {
                    Task { await engine.retry() }
                }
                Button("Not now", role: .cancel) { dismiss() }
            }
        case .failed(let message):
            ContentUnavailableView {
                Label("Couldn't record audio", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button("Try again") {
                    Task { await engine.retry() }
                }
                .buttonStyle(.borderedProminent)
                .tint(Color(uiColor: .systemYellow))
                Button("Cancel", role: .cancel) {
                    engine.discard()
                    dismiss()
                }
            }
        case .recording, .paused:
            recordingContent
        case .reviewing:
            reviewContent
        }
    }

    private var recordingContent: some View {
        VStack(spacing: 28) {
            statusLabel

            Text(AudioRecordingFormatting.formattedDuration(engine.elapsed))
                .font(.system(size: 56, weight: .light))
                .monospacedDigit()
                .accessibilityLabel(
                    "Elapsed time \(AudioRecordingFormatting.formattedDuration(engine.elapsed))"
                )

            liveWaveform

            HStack(spacing: 44) {
                pauseResumeButton
                stopButton
            }
        }
    }

    private var statusLabel: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(engine.phase == .paused ? Color(uiColor: .systemOrange) : Color.red)
                .frame(width: 9, height: 9)
            Text(engine.phase == .paused ? "Paused" : "Recording")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
        }
    }

    private var liveWaveform: some View {
        HStack(alignment: .center, spacing: 3) {
            ForEach(levels.indices, id: \.self) { index in
                Capsule()
                    .fill(
                        Color(uiColor: .systemYellow)
                            .opacity(0.45 + levels[index] * 0.55)
                    )
                    .frame(width: 3, height: max(4, 8 + CGFloat(levels[index]) * 44))
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 56)
        .animation(.linear(duration: 0.06), value: levels)
        .onChange(of: engine.level) { _, newLevel in
            levels.removeFirst()
            levels.append(min(1, max(0, newLevel)))
        }
        .accessibilityElement()
        .accessibilityLabel("Input level")
        .accessibilityValue("\(Int(engine.level * 100)) percent")
    }

    private var pauseResumeButton: some View {
        Button {
            if engine.phase == .recording {
                engine.pause()
            } else {
                engine.resume()
            }
        } label: {
            Image(systemName: engine.phase == .recording ? "pause.fill" : "play.fill")
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 60, height: 60)
                .background(Color(uiColor: .secondarySystemFill), in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            engine.phase == .recording ? "Pause recording" : "Resume recording"
        )
    }

    private var stopButton: some View {
        Button {
            engine.stop()
        } label: {
            ZStack {
                Circle()
                    .fill(Color.red)
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(.white)
                    .frame(width: 26, height: 26)
            }
            .frame(width: 86, height: 86)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Stop recording")
    }

    private var reviewContent: some View {
        VStack(spacing: 22) {
            VStack(spacing: 4) {
                Text("Recorded")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(AudioRecordingFormatting.formattedDuration(engine.recordedDuration))
                    .font(.system(size: 48, weight: .light))
                    .monospacedDigit()
            }

            playbackControls
            transcriptPreview

            if let playbackError = engine.playbackError {
                Text(playbackError)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
            }

            Spacer(minLength: 8)
            insertButton
        }
    }

    private var playbackControls: some View {
        VStack(spacing: 10) {
            Button {
                engine.togglePlayback()
            } label: {
                Image(systemName: engine.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                    .font(.system(size: 52))
                    .foregroundStyle(Color(uiColor: .systemYellow))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(engine.isPlaying ? "Pause playback" : "Play recording")

            playbackProgress

            HStack {
                Text(AudioRecordingFormatting.formattedDuration(engine.playbackTime))
                Spacer()
                Text(AudioRecordingFormatting.formattedDuration(engine.recordedDuration))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }

    private var playbackProgress: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color(uiColor: .secondarySystemFill))
                Capsule()
                    .fill(Color(uiColor: .systemYellow))
                    .frame(width: proxy.size.width * playbackFraction)
            }
        }
        .frame(height: 6)
        .accessibilityElement()
        .accessibilityLabel("Playback position")
        .accessibilityValue("\(Int(playbackFraction * 100)) percent")
    }

    private var playbackFraction: CGFloat {
        guard engine.recordedDuration > 0 else { return 0 }
        return CGFloat(min(max(engine.playbackTime / engine.recordedDuration, 0), 1))
    }

    @ViewBuilder
    private var transcriptPreview: some View {
        let text = liveTranscript
        if !text.isEmpty || transcriber.state.isBusy {
            VStack(alignment: .leading, spacing: 8) {
                Divider()

                HStack(spacing: 8) {
                    Image(systemName: "text.quote")
                        .font(.caption)
                        .foregroundStyle(Color(uiColor: .systemYellow))
                    Text("Transcript")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    if transcriber.state.isBusy {
                        ProgressView()
                            .controlSize(.mini)
                    }
                }

                Text(text.isEmpty ? "Transcribing…" : text)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            .padding(.top, 2)
        }
    }

    private var liveTranscript: String {
        transcriber.partialTranscript.isEmpty
            ? transcriber.finalTranscript
            : transcriber.partialTranscript
    }

    private var insertButton: some View {
        Button {
            save()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "square.and.arrow.down")
                Text("Insert into Note")
            }
            .font(.headline)
            .foregroundStyle(.black)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 15)
            .background(
                Color(uiColor: .systemYellow),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
        }
        .buttonStyle(.plain)
        .disabled(engine.result == nil)
        .opacity(engine.result == nil ? 0.4 : 1)
    }

    @MainActor
    private func prepareTranscript() async {
        guard engine.phase == .reviewing, let url = engine.recordedURL else { return }
        do {
            _ = try await transcriber.transcribe(url)
        } catch {
            // Transcription is optional; the recording can still be inserted.
        }
    }

    // MARK: Actions

    private func save() {
        guard let result = engine.result else { return }
        onFinish(result)
        dismiss()
    }

    private func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        openURL(url)
    }
}
