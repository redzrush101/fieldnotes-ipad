import Foundation
import Observation
import Speech

// MARK: - Pure helpers

/// Foundation-only text cleanup shared by the controller and its tests.
enum TranscriptionText {
    /// Normalizes a raw speech transcript: control characters become spaces,
    /// every run of whitespace collapses to one space, and the result is
    /// trimmed. Returns an empty string when nothing readable remains.
    static func sanitized(_ text: String) -> String {
        let replaced = text.unicodeScalars.map { scalar in
            CharacterSet.controlCharacters.contains(scalar) ? " " : String(scalar)
        }.joined()
        return replaced
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
    }
}

// MARK: - State

/// The stages a transcription moves through, useful for driving a status view
/// next to the transcript.
enum TranscriptionState: Equatable {
    case idle
    case requestingAuthorization
    case preparing
    case recognizing
    case completed
    case cancelled
    case failed(String)

    var isBusy: Bool {
        switch self {
        case .requestingAuthorization, .preparing, .recognizing:
            return true
        case .idle, .completed, .cancelled, .failed:
            return false
        }
    }
}

enum TranscriptionError: LocalizedError, Equatable {
    case missingAudioFile
    case notAuthorized
    case recognizerUnavailable
    case emptyTranscript

    var errorDescription: String? {
        switch self {
        case .missingAudioFile:
            return "The recording could not be found."
        case .notAuthorized:
            return "Speech recognition isn't authorized. Enable it in Settings to transcribe recordings."
        case .recognizerUnavailable:
            return "Speech recognition is unavailable right now. Try again in a moment."
        case .emptyTranscript:
            return "No speech was recognized in this recording."
        }
    }
}

// MARK: - Controller

/// Turns a recorded audio file into text with the system speech recognizer.
///
/// Results stream through `partialTranscript` while `transcribe(_:)` runs and
/// settle into `finalTranscript` when it returns. On-device recognition is
/// preferred whenever the recognizer supports it; server recognition is used
/// only when on-device recognition is unavailable.
@Observable
final class TranscriptionController {
    private(set) var authorizationStatus: SFSpeechRecognizerAuthorizationStatus
    private(set) var dictationAvailable: Bool
    private(set) var state: TranscriptionState = .idle
    private(set) var partialTranscript = ""
    private(set) var finalTranscript = ""

    @ObservationIgnored private let locale: Locale
    @ObservationIgnored private var activeGate: SpeechTaskGate?

    init(locale: Locale = .current) {
        self.locale = locale
        let status = SFSpeechRecognizer.authorizationStatus()
        self.authorizationStatus = status
        self.dictationAvailable = Self.availability(for: locale, authorization: status)
    }

    /// True when a recognizer exists for the locale, it can run, and access
    /// has not been denied or restricted.
    private static func availability(
        for locale: Locale,
        authorization: SFSpeechRecognizerAuthorizationStatus
    ) -> Bool {
        guard authorization != .denied, authorization != .restricted else { return false }
        guard let recognizer = SFSpeechRecognizer(locale: locale) else { return false }
        return recognizer.isAvailable
    }

    // MARK: Authorization

    /// Asks for speech recognition access if it has not been decided yet.
    /// Returns whether the app may use the recognizer.
    @MainActor
    @discardableResult
    func requestAuthorization() async -> Bool {
        let current = SFSpeechRecognizer.authorizationStatus()
        let resolved: SFSpeechRecognizerAuthorizationStatus
        switch current {
        case .notDetermined:
            state = .requestingAuthorization
            resolved = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { status in
                    continuation.resume(returning: status)
                }
            }
        case .authorized, .denied, .restricted:
            resolved = current
        @unknown default:
            resolved = current
        }

        authorizationStatus = resolved
        dictationAvailable = Self.availability(for: locale, authorization: resolved)
        return resolved == .authorized
    }

    // MARK: Transcription

    /// Transcribes a recorded audio file and returns the cleaned text.
    @MainActor
    @discardableResult
    func transcribe(_ url: URL) async throws -> String {
        try await transcribe(url) { _, _ in }
    }

    /// Transcribes a recorded audio file and returns the cleaned text.
    ///
    /// `partialTranscript` updates while recognition runs; `onUpdate` receives
    /// the same text plus whether it is final. Throws `CancellationError` when
    /// the enclosing task is cancelled (see also `cancel()`).
    @MainActor
    @discardableResult
    func transcribe(
        _ url: URL,
        onUpdate: @escaping (_ transcript: String, _ isFinal: Bool) -> Void
    ) async throws -> String {
        guard FileManager.default.fileExists(atPath: url.path) else {
            state = .failed(TranscriptionError.missingAudioFile.localizedDescription)
            throw TranscriptionError.missingAudioFile
        }

        if authorizationStatus != .authorized {
            guard await requestAuthorization() else {
                state = .failed(TranscriptionError.notAuthorized.localizedDescription)
                throw TranscriptionError.notAuthorized
            }
        }

        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable else {
            dictationAvailable = false
            state = .failed(TranscriptionError.recognizerUnavailable.localizedDescription)
            throw TranscriptionError.recognizerUnavailable
        }

        partialTranscript = ""
        finalTranscript = ""
        state = .preparing

        let request = SFSpeechURLRecognitionRequest(url: url)
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        // Prefer the on-device model; only fall back to Apple's servers when
        // this device cannot recognize speech locally.
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition

        state = .recognizing
        do {
            let raw = try await recognize(request, with: recognizer, onUpdate: onUpdate)
            let transcript = TranscriptionText.sanitized(raw)
            guard !transcript.isEmpty else {
                throw TranscriptionError.emptyTranscript
            }
            finalTranscript = transcript
            partialTranscript = ""
            state = .completed
            return transcript
        } catch {
            if error is CancellationError || Task.isCancelled {
                state = .cancelled
                throw CancellationError()
            }
            state = .failed(error.localizedDescription)
            throw error
        }
    }

    /// Cancels the recognition currently in progress, if any.
    @MainActor
    func cancel() {
        activeGate?.cancel()
    }

    // MARK: Recognition bridge

    @MainActor
    private func recognize(
        _ request: SFSpeechURLRecognitionRequest,
        with recognizer: SFSpeechRecognizer,
        onUpdate: @escaping (_ transcript: String, _ isFinal: Bool) -> Void
    ) async throws -> String {
        let gate = SpeechTaskGate()
        activeGate = gate
        defer { activeGate = nil }

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                gate.attach(continuation)
                let task = recognizer.recognitionTask(with: request) { [weak self] result, error in
                    let transcript = result?.bestTranscription.formattedString ?? ""
                    let isFinal = result?.isFinal ?? false
                    Task { @MainActor [weak self] in
                        guard !gate.cancelled else { return }
                        guard let self else {
                            gate.finish(with: .failure(CancellationError()))
                            return
                        }

                        if !transcript.isEmpty {
                            let cleaned = TranscriptionText.sanitized(transcript)
                            if isFinal {
                                self.finalTranscript = cleaned
                            } else {
                                self.partialTranscript = cleaned
                            }
                            onUpdate(cleaned, isFinal)
                        }

                        if let error {
                            gate.finish(with: .failure(error))
                        } else if isFinal {
                            gate.finish(with: .success(transcript))
                        }
                    }
                }
                gate.setTask(task)
            }
        } onCancel: {
            gate.cancel()
        }
    }
}

// MARK: - Continuation gate

/// Bridges Speech's callback API to a single async continuation.
///
/// The continuation is resumed at most once even when Speech reports both a
/// final result and an error, and the gate survives cancellation arriving
/// before or after the recognition task exists.
private final class SpeechTaskGate: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<String, Error>?
    private var task: SFSpeechRecognitionTask?
    private var pendingResult: Result<String, Error>?
    private var isCancelled = false
    private var isFinished = false

    var cancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return isCancelled
    }

    func attach(_ continuation: CheckedContinuation<String, Error>) {
        lock.lock()
        if let pendingResult {
            self.pendingResult = nil
            lock.unlock()
            continuation.resume(with: pendingResult)
        } else if isCancelled {
            lock.unlock()
            continuation.resume(throwing: CancellationError())
        } else {
            self.continuation = continuation
            lock.unlock()
        }
    }

    func setTask(_ task: SFSpeechRecognitionTask) {
        lock.lock()
        self.task = task
        let shouldCancel = isCancelled
        lock.unlock()
        if shouldCancel {
            task.cancel()
        }
    }

    func finish(with result: Result<String, Error>) {
        lock.lock()
        guard !isFinished else {
            lock.unlock()
            return
        }
        isFinished = true
        let continuation = self.continuation
        self.continuation = nil
        self.task = nil
        if continuation == nil {
            pendingResult = result
        }
        lock.unlock()
        continuation?.resume(with: result)
    }

    func cancel() {
        lock.lock()
        isCancelled = true
        let task = self.task
        let continuation = self.continuation
        self.task = nil
        self.continuation = nil
        let alreadyFinished = isFinished
        isFinished = true
        lock.unlock()

        task?.cancel()
        if !alreadyFinished {
            continuation?.resume(throwing: CancellationError())
        }
    }
}
