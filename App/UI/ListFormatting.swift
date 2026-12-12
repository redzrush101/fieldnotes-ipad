import Foundation

#if canImport(UIKit)
import UIKit
#endif

/// Converts paragraphs into bulleted or numbered lists.
///
/// The plain-text entry points are pure `String` transformations, so they can
/// be unit tested without a text view. The attributed-string entry points
/// apply the same prefixes and add a hanging-indent paragraph style while
/// leaving every other attribute (font, color, links, …) untouched.
enum ListFormatting {
    enum Style: Equatable {
        case bulleted
        case numbered
    }

    /// Prefix inserted for a bulleted paragraph.
    static let bulletPrefix = "•\t"

    /// Hanging indent applied to list paragraphs.
    static let listIndent: CGFloat = 24

    // MARK: - Plain text

    /// Toggles `style` on every paragraph touched by `selection`.
    ///
    /// When all touched paragraphs already use `style` the prefixes are
    /// removed; otherwise `style` is applied to all of them. Numbered lists
    /// are renumbered afterwards so consecutive items read 1, 2, 3, …
    static func togglingList(in text: String, selection: NSRange, style: Style) -> String {
        let nsText = text as NSString
        let range = clamped(selection, in: nsText)
        let paragraphRange = nsText.paragraphRange(for: range)

        var paragraphs = paragraphRanges(in: paragraphRange, of: nsText)
        if paragraphs.isEmpty {
            paragraphs = [
                NSRange(location: min(paragraphRange.location, nsText.length), length: 0)
            ]
        }

        let shouldRemove = paragraphs.allSatisfy { hasPrefix(style, in: $0, of: nsText) }
        var result = text
        for paragraph in paragraphs.reversed() {
            result = togglingParagraph(
                result,
                range: paragraph,
                style: style,
                removing: shouldRemove
            )
        }
        return renumberingNumberedLists(in: result)
    }

    /// The list style of a single line, if it starts with a list prefix.
    static func style(of line: String) -> Style? {
        let nsLine = line as NSString
        return prefix(in: NSRange(location: 0, length: nsLine.length), of: nsLine)?.style
    }

    // MARK: - Text helpers

    private static func clamped(_ range: NSRange, in string: NSString) -> NSRange {
        let location = min(max(range.location, 0), string.length)
        let length = min(max(range.length, 0), string.length - location)
        return NSRange(location: location, length: length)
    }

    private static func paragraphRanges(in range: NSRange, of string: NSString) -> [NSRange] {
        guard range.length > 0 else { return [] }
        var ranges: [NSRange] = []
        var location = range.location
        let end = NSMaxRange(range)
        while location < end {
            let lineRange = string.lineRange(for: NSRange(location: location, length: 0))
            ranges.append(lineRange)
            guard NSMaxRange(lineRange) > location else { break }
            location = NSMaxRange(lineRange)
        }
        return ranges
    }

    /// The paragraph without its trailing newline characters.
    private static func contentRange(of paragraph: NSRange, in string: NSString) -> NSRange {
        var length = paragraph.length
        while length > 0 {
            let character = string.character(at: paragraph.location + length - 1)
            if character == 10 || character == 13 {
                length -= 1
            } else {
                break
            }
        }
        return NSRange(location: paragraph.location, length: length)
    }

    private static func prefix(
        in paragraph: NSRange,
        of string: NSString
    ) -> (range: NSRange, style: Style)? {
        let content = contentRange(of: paragraph, in: string)
        guard content.length > 0 else { return nil }

        if content.length >= 2,
           string.substring(with: NSRange(location: content.location, length: 2)) == bulletPrefix {
            return (NSRange(location: content.location, length: 2), .bulleted)
        }

        var index = content.location
        let end = NSMaxRange(content)
        while index < end, isDigit(string.character(at: index)) {
            index += 1
        }
        let digits = index - content.location
        guard digits > 0,
              index + 1 < end,
              string.character(at: index) == 46, // "."
              string.character(at: index + 1) == 9 // "\t"
        else {
            return nil
        }
        return (NSRange(location: content.location, length: digits + 2), .numbered)
    }

    private static func hasPrefix(
        _ style: Style,
        in paragraph: NSRange,
        of string: NSString
    ) -> Bool {
        prefix(in: paragraph, of: string)?.style == style
    }

    private static func isDigit(_ character: UInt16) -> Bool {
        character >= 48 && character <= 57
    }

    private static func togglingParagraph(
        _ text: String,
        range: NSRange,
        style: Style,
        removing: Bool
    ) -> String {
        let nsText = text as NSString
        let content = contentRange(of: range, in: nsText)
        let existing = prefix(in: range, of: nsText)
        let prefixRange = existing?.range ?? NSRange(location: content.location, length: 0)
        let replacement: String
        if removing {
            replacement = ""
        } else {
            replacement = style == .bulleted ? bulletPrefix : "1.\t"
        }
        return nsText.replacingCharacters(in: prefixRange, with: replacement)
    }

    /// Renumbers every numbered line from the top of the text so blocks read
    /// 1, 2, 3, … again after an insertion or removal.
    private static func renumberingNumberedLists(in text: String) -> String {
        let nsText = text as NSString
        var counter = 0
        var replacements: [(range: NSRange, text: String)] = []
        var location = 0

        while location < nsText.length {
            let lineRange = nsText.lineRange(for: NSRange(location: location, length: 0))
            if let existing = prefix(in: lineRange, of: nsText), existing.style == .numbered {
                counter += 1
                let digitsRange = NSRange(
                    location: existing.range.location,
                    length: existing.range.length - 2
                )
                let desired = "\(counter)"
                if nsText.substring(with: digitsRange) != desired {
                    replacements.append((digitsRange, desired))
                }
            } else {
                counter = 0
            }
            location = NSMaxRange(lineRange)
        }

        var result = text
        for replacement in replacements.reversed() {
            result = (result as NSString).replacingCharacters(
                in: replacement.range,
                with: replacement.text
            )
        }
        return result
    }

    // MARK: - Attributed string

    #if canImport(UIKit)
    /// Toggles `style` on the paragraphs touched by `selection`. Only the list
    /// prefix and the paragraph's hanging indent change; fonts, colors and
    /// every other attribute are preserved.
    static func toggle(
        _ style: Style,
        in storage: NSMutableAttributedString,
        selection: NSRange
    ) {
        let nsText = storage.string as NSString
        let range = clamped(selection, in: nsText)
        let paragraphRange = nsText.paragraphRange(for: range)

        var paragraphs = paragraphRanges(in: paragraphRange, of: nsText)
        if paragraphs.isEmpty {
            paragraphs = [
                NSRange(location: min(paragraphRange.location, nsText.length), length: 0)
            ]
        }

        let shouldRemove = paragraphs.allSatisfy { hasPrefix(style, in: $0, of: nsText) }
        for paragraph in paragraphs.reversed() {
            toggleParagraph(
                style,
                removing: shouldRemove,
                paragraph: paragraph,
                in: storage
            )
        }
        renumberNumberedLists(in: storage)
    }

    static func toggleBulleted(in storage: NSMutableAttributedString, selection: NSRange) {
        toggle(.bulleted, in: storage, selection: selection)
    }

    static func toggleNumbered(in storage: NSMutableAttributedString, selection: NSRange) {
        toggle(.numbered, in: storage, selection: selection)
    }

    private static func toggleParagraph(
        _ style: Style,
        removing: Bool,
        paragraph: NSRange,
        in storage: NSMutableAttributedString
    ) {
        let nsText = storage.string as NSString
        let content = contentRange(of: paragraph, in: nsText)
        let existing = prefix(in: paragraph, of: nsText)
        let prefixRange = existing?.range ?? NSRange(location: content.location, length: 0)
        let replacement = removing ? "" : (style == .bulleted ? bulletPrefix : "1.\t")

        let attributes: [NSAttributedString.Key: Any]
        if storage.length > 0 {
            let index = min(prefixRange.location, storage.length - 1)
            attributes = storage.attributes(at: index, effectiveRange: nil)
        } else {
            attributes = [:]
        }

        storage.replaceCharacters(
            in: prefixRange,
            with: NSAttributedString(string: replacement, attributes: attributes)
        )

        let newLength = paragraph.length - prefixRange.length
            + (replacement as NSString).length
        applyParagraphStyle(
            listed: !removing,
            to: NSRange(location: paragraph.location, length: max(0, newLength)),
            in: storage
        )
    }

    private static func applyParagraphStyle(
        listed: Bool,
        to range: NSRange,
        in storage: NSMutableAttributedString
    ) {
        let clampedRange = clamped(range, in: storage.string as NSString)
        guard clampedRange.length > 0 else { return }

        let existing = storage.attribute(
            .paragraphStyle,
            at: clampedRange.location,
            effectiveRange: nil
        ) as? NSParagraphStyle
        let style = (existing?.mutableCopy() as? NSMutableParagraphStyle)
            ?? NSMutableParagraphStyle()

        if listed {
            style.firstLineHeadIndent = 0
            style.headIndent = listIndent
            style.tabStops = [NSTextTab(textAlignment: .left, location: listIndent)]
        } else {
            style.firstLineHeadIndent = 0
            style.headIndent = 0
            style.tabStops = []
        }

        storage.addAttribute(.paragraphStyle, value: style, range: clampedRange)
    }

    private static func renumberNumberedLists(in storage: NSMutableAttributedString) {
        let nsText = storage.string as NSString
        var counter = 0
        var replacements: [(range: NSRange, text: String)] = []
        var location = 0

        while location < nsText.length {
            let lineRange = nsText.lineRange(for: NSRange(location: location, length: 0))
            if let existing = prefix(in: lineRange, of: nsText), existing.style == .numbered {
                counter += 1
                let digitsRange = NSRange(
                    location: existing.range.location,
                    length: existing.range.length - 2
                )
                let desired = "\(counter)"
                if nsText.substring(with: digitsRange) != desired {
                    replacements.append((digitsRange, desired))
                }
            } else {
                counter = 0
            }
            location = NSMaxRange(lineRange)
        }

        for replacement in replacements.reversed() {
            let attributes = storage.attributes(
                at: replacement.range.location,
                effectiveRange: nil
            )
            storage.replaceCharacters(
                in: replacement.range,
                with: NSAttributedString(string: replacement.text, attributes: attributes)
            )
        }
    }
    #endif
}
