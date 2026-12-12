import Foundation

#if canImport(SwiftUI)
import SwiftUI
#endif

// MARK: - Expression parser

/// A small recursive-descent arithmetic parser used by the math notes chip.
/// It deliberately avoids `NSExpression` and JavaScript evaluation so results
/// are deterministic and work offline.
///
/// Supported syntax: `+ - * / ^`, parentheses, unary minus, trailing
/// percentages, and the functions `sqrt`, `sin`, `cos`, `tan`, `abs`, `log`
/// (base 10) and `ln` (natural log).
enum MathExpression {
    /// Evaluates `expression`, or returns `nil` when it is malformed or does
    /// not produce a finite number.
    static func evaluate(_ expression: String) -> Double? {
        var tokenizer = Tokenizer(expression)
        guard let tokens = tokenizer.tokenize() else { return nil }

        var parser = Parser(tokens: tokens)
        guard let value = parser.parseExpression(), parser.isAtEnd else { return nil }
        return value.isFinite ? value : nil
    }

    private enum Token: Equatable {
        case number(Double)
        case identifier(String)
        case plus
        case minus
        case multiply
        case divide
        case power
        case percent
        case leftParen
        case rightParen
    }

    private struct Tokenizer {
        private let characters: [Character]
        private var index = 0

        init(_ source: String) {
            characters = Array(source)
        }

        mutating func tokenize() -> [Token]? {
            var tokens: [Token] = []
            while index < characters.count {
                let character = characters[index]
                if character.isWhitespace {
                    index += 1
                    continue
                }

                switch character {
                case "+":
                    tokens.append(.plus)
                    index += 1
                case "-":
                    tokens.append(.minus)
                    index += 1
                case "*":
                    tokens.append(.multiply)
                    index += 1
                case "/":
                    tokens.append(.divide)
                    index += 1
                case "^":
                    tokens.append(.power)
                    index += 1
                case "%":
                    tokens.append(.percent)
                    index += 1
                case "(":
                    tokens.append(.leftParen)
                    index += 1
                case ")":
                    tokens.append(.rightParen)
                    index += 1
                default:
                    if character.isNumber || character == "." {
                        guard let number = scanNumber() else { return nil }
                        tokens.append(.number(number))
                    } else if character.isLetter {
                        tokens.append(.identifier(scanIdentifier()))
                    } else {
                        return nil
                    }
                }
            }
            return tokens
        }

        private mutating func scanNumber() -> Double? {
            let start = index
            var sawDigit = false

            while index < characters.count, characters[index].isNumber {
                index += 1
                sawDigit = true
            }
            if index < characters.count, characters[index] == "." {
                index += 1
                while index < characters.count, characters[index].isNumber {
                    index += 1
                    sawDigit = true
                }
            }
            guard sawDigit else { return nil }

            // Scientific notation, e.g. 1.5e-3.
            if index < characters.count,
               characters[index] == "e" || characters[index] == "E" {
                var lookahead = index + 1
                if lookahead < characters.count,
                   characters[lookahead] == "+" || characters[lookahead] == "-" {
                    lookahead += 1
                }
                if lookahead < characters.count, characters[lookahead].isNumber {
                    index = lookahead
                    while index < characters.count, characters[index].isNumber {
                        index += 1
                    }
                }
            }

            return Double(String(characters[start..<index]))
        }

        private mutating func scanIdentifier() -> String {
            let start = index
            while index < characters.count, characters[index].isLetter {
                index += 1
            }
            return String(characters[start..<index])
        }
    }

    private struct Parser {
        private let tokens: [Token]
        private var index = 0

        init(tokens: [Token]) {
            self.tokens = tokens
        }

        var isAtEnd: Bool {
            index >= tokens.count
        }

        mutating func parseExpression() -> Double? {
            parseAddition()
        }

        private mutating func parseAddition() -> Double? {
            guard var value = parseMultiplication() else { return nil }
            while let token = peek() {
                switch token {
                case .plus:
                    _ = advance()
                    guard let rhs = parseMultiplication() else { return nil }
                    value += rhs
                case .minus:
                    _ = advance()
                    guard let rhs = parseMultiplication() else { return nil }
                    value -= rhs
                default:
                    return value
                }
            }
            return value
        }

        private mutating func parseMultiplication() -> Double? {
            guard var value = parseUnary() else { return nil }
            while let token = peek() {
                switch token {
                case .multiply:
                    _ = advance()
                    guard let rhs = parseUnary() else { return nil }
                    value *= rhs
                case .divide:
                    _ = advance()
                    guard let rhs = parseUnary() else { return nil }
                    value /= rhs
                default:
                    return value
                }
            }
            return value
        }

        private mutating func parseUnary() -> Double? {
            switch peek() {
            case .minus?:
                _ = advance()
                guard let value = parseUnary() else { return nil }
                return -value
            case .plus?:
                _ = advance()
                return parseUnary()
            default:
                return parsePower()
            }
        }

        private mutating func parsePower() -> Double? {
            guard let base = parsePostfix() else { return nil }
            guard case .power? = peek() else { return base }
            _ = advance()
            guard let exponent = parseUnary() else { return nil }
            return pow(base, exponent)
        }

        private mutating func parsePostfix() -> Double? {
            guard var value = parsePrimary() else { return nil }
            while case .percent? = peek() {
                _ = advance()
                value /= 100
            }
            return value
        }

        private mutating func parsePrimary() -> Double? {
            guard let token = advance() else { return nil }
            switch token {
            case .number(let value):
                return value
            case .leftParen:
                guard let value = parseExpression(), case .rightParen? = peek() else {
                    return nil
                }
                _ = advance()
                return value
            case .identifier(let name):
                guard case .leftParen? = peek() else { return nil }
                _ = advance()
                guard let argument = parseExpression(), case .rightParen? = peek() else {
                    return nil
                }
                _ = advance()
                return apply(function: name, to: argument)
            default:
                return nil
            }
        }

        private func apply(function name: String, to value: Double) -> Double? {
            switch name.lowercased() {
            case "sqrt":
                return sqrt(value)
            case "sin":
                return sin(value)
            case "cos":
                return cos(value)
            case "tan":
                return tan(value)
            case "abs":
                return abs(value)
            case "log":
                return log10(value)
            case "ln":
                return log(value)
            default:
                return nil
            }
        }

        private func peek() -> Token? {
            index < tokens.count ? tokens[index] : nil
        }

        @discardableResult
        private mutating func advance() -> Token? {
            guard index < tokens.count else { return nil }
            defer { index += 1 }
            return tokens[index]
        }
    }
}

// MARK: - Controller

/// Finds and evaluates the math part of a line, in the style of Apple's Math
/// Notes: `Distance = 2 * 21` or `2 + 3 =`.
struct MathNotesController {
    struct Evaluation: Equatable {
        let expression: String
        let value: Double

        var formattedValue: String {
            MathNotesController.format(value)
        }
    }

    /// Evaluates the text after the last `=` on the line, or the text before it
    /// when the line ends with `=`. Returns `nil` when the line has no `=` or
    /// the expression is invalid.
    static func evaluation(in line: String) -> Evaluation? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard let equals = trimmed.lastIndex(of: "=") else { return nil }

        // Comparisons such as `>=` or `==` are prose, not math notes.
        if equals > trimmed.startIndex {
            let previous = trimmed[trimmed.index(before: equals)]
            guard !"=<>!".contains(previous) else { return nil }
        }

        let after = String(trimmed[trimmed.index(after: equals)...])
            .trimmingCharacters(in: .whitespaces)
        let before = String(trimmed[..<equals])
            .trimmingCharacters(in: .whitespaces)
        let expression = after.isEmpty ? before : after

        guard !expression.isEmpty,
              let value = MathExpression.evaluate(expression) else {
            return nil
        }
        return Evaluation(expression: expression, value: value)
    }

    static func formattedResult(in line: String) -> String? {
        evaluation(in: line)?.formattedValue
    }

    /// Formats a result without a trailing `.0` and without a locale-specific
    /// decimal separator.
    static func format(_ value: Double) -> String {
        guard value.isFinite else { return "Error" }
        if value == value.rounded(), abs(value) < 1e15 {
            return String(Int64(value))
        }
        return String(
            format: "%.10g",
            locale: Locale(identifier: "en_US_POSIX"),
            value
        )
    }
}

// MARK: - Result chip

#if canImport(SwiftUI)
/// The floating result chip shown beside the current line while it contains a
/// math expression. Tapping inserts the formatted result.
struct MathNotesView: View {
    let line: String
    let onInsert: (String) -> Void

    init(line: String, onInsert: @escaping (String) -> Void) {
        self.line = line
        self.onInsert = onInsert
    }

    var body: some View {
        if let evaluation = MathNotesController.evaluation(in: line) {
            Button {
                onInsert(evaluation.formattedValue)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "function")
                        .font(.caption2.weight(.bold))
                    Text("= \(evaluation.formattedValue)")
                        .font(.callout.monospacedDigit().weight(.semibold))
                    Image(systemName: "arrow.down.to.line")
                        .font(.caption2)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .foregroundStyle(.primary)
                .background(.thinMaterial, in: Capsule())
                .overlay {
                    Capsule()
                        .strokeBorder(Color.secondary.opacity(0.25))
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Insert result \(evaluation.formattedValue)")
            .accessibilityHint("Replaces the expression with its result")
        }
    }
}
#endif
