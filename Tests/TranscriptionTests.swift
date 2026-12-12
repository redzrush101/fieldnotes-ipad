import XCTest
@testable import Fieldnotes

final class TranscriptionTests: XCTestCase {
    // MARK: - Duration formatting

    func testFormattedDurationCoversMinutesHoursAndEdgeCases() {
        XCTAssertEqual(AudioRecordingFormatting.formattedDuration(0), "0:00")
        XCTAssertEqual(AudioRecordingFormatting.formattedDuration(7.9), "0:07")
        XCTAssertEqual(AudioRecordingFormatting.formattedDuration(65), "1:05")
        XCTAssertEqual(AudioRecordingFormatting.formattedDuration(3_599), "59:59")
        XCTAssertEqual(AudioRecordingFormatting.formattedDuration(3_600), "1:00:00")
        XCTAssertEqual(AudioRecordingFormatting.formattedDuration(3_661), "1:01:01")
        XCTAssertEqual(AudioRecordingFormatting.formattedDuration(-5), "0:00")
        XCTAssertEqual(AudioRecordingFormatting.formattedDuration(.infinity), "0:00")
    }

    // MARK: - Level meter

    func testNormalizedLevelMapsDecibelsIntoUnitRange() {
        XCTAssertEqual(
            AudioRecordingFormatting.normalizedLevel(averagePower: 0),
            1,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            AudioRecordingFormatting.normalizedLevel(averagePower: -30),
            0.5,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            AudioRecordingFormatting.normalizedLevel(averagePower: -60),
            0,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            AudioRecordingFormatting.normalizedLevel(averagePower: -160),
            0,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            AudioRecordingFormatting.normalizedLevel(averagePower: 6),
            1,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            AudioRecordingFormatting.normalizedLevel(averagePower: .nan),
            0,
            accuracy: 0.0001
        )
    }

    // MARK: - Attachment metadata

    func testAttachmentFilenameUsesAStableTimestamp() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let date = calendar.date(from: DateComponents(
            year: 2026,
            month: 12,
            day: 12,
            hour: 9,
            minute: 5,
            second: 7
        ))!

        XCTAssertEqual(
            AudioRecordingFormatting.attachmentFilename(for: date, calendar: calendar),
            "Recording 2026-12-12 at 09.05.07.m4a"
        )
    }

    func testAudioAttachmentTypeIdentifierIsThePublicM4AIdentifier() {
        XCTAssertEqual(AudioRecordingFormatting.audioTypeIdentifier, "public.mpeg-4-audio")
    }

    func testRecordingResultCarriesTheURLAndDuration() {
        let url = URL(fileURLWithPath: "/tmp/recording.m4a")
        let result = AudioRecordingResult(url: url, duration: 12.5)

        XCTAssertEqual(result.url, url)
        XCTAssertEqual(result.duration, 12.5, accuracy: 0.0001)
    }

    // MARK: - Transcript sanitizing

    func testSanitizedTranscriptCollapsesWhitespaceAndControlCharacters() {
        let raw = "  Hello,\n\nworld!\u{0}  This\tis  a test.  "
        XCTAssertEqual(TranscriptionText.sanitized(raw), "Hello, world! This is a test.")
    }

    func testSanitizedTranscriptKeepsUnicodeAndPunctuation() {
        XCTAssertEqual(
            TranscriptionText.sanitized("  Café ☕️ — 日本語.  "),
            "Café ☕️ — 日本語."
        )
    }

    func testSanitizedTranscriptHandlesEmptyInput() {
        XCTAssertEqual(TranscriptionText.sanitized(""), "")
        XCTAssertEqual(TranscriptionText.sanitized(" \n\t "), "")
    }
}
