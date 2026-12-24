import Foundation

// MARK: - Safe expression evaluator
//
// A small recursive-descent parser: no `eval`, no NSExpression, no scripting
// bridge. Only numbers, the four operations, power, percent and parentheses
// are understood, so a pasted string can never run code.

enum CalculatorError: Error, Equatable {
    case empty
    case invalidCharacter(Character)
    case divisionByZero
    case unmatchedParenthesis
    case unexpectedToken
    case overflow

    var message: String {
        switch self {
        case .empty: L10n.s("Enter an expression")
        case .invalidCharacter(let ch): L10n.f("Can't use “%@”", String(ch))
        case .divisionByZero: L10n.s("Can't divide by zero")
        case .unmatchedParenthesis: L10n.s("Check your parentheses")
        case .unexpectedToken: L10n.s("Incomplete expression")
        case .overflow: L10n.s("Number is too large")
        }
    }
}

enum CalculatorEvaluator {
    static func result(_ expression: String) -> Result<Double, CalculatorError> {
        do { return .success(try evaluate(expression)) }
        catch let error as CalculatorError { return .failure(error) }
        catch { return .failure(.unexpectedToken) }
    }

    static func evaluate(_ expression: String) throws -> Double {
        let tokens = try tokenize(expression)
        var parser = Parser(tokens: tokens)
        return try parser.parse()
    }

    private enum Token: Equatable {
        case number(Double)
        case plus, minus, multiply, divide, power, percent
        case lparen, rparen
    }

    private static func tokenize(_ text: String) throws -> [Token] {
        var tokens: [Token] = []
        let chars = Array(text)
        var i = 0
        var literal = ""

        func flush() throws {
            guard !literal.isEmpty else { return }
            let dots = literal.filter { $0 == "." }.count
            guard dots <= 1, literal != "." else {
                throw CalculatorError.unexpectedToken
            }
            guard let value = Double(literal), value.isFinite else {
                throw CalculatorError.overflow
            }
            tokens.append(.number(value))
            literal = ""
        }

        while i < chars.count {
            let ch = chars[i]
            if (ch.isASCII && ch.isNumber) || ch == "." {
                literal.append(ch)
                i += 1
                continue
            }
            try flush()
            switch ch {
            case "+": tokens.append(.plus)
            case "-": tokens.append(.minus)
            case "*", "×": tokens.append(.multiply)
            case "/", "÷": tokens.append(.divide)
            case "^": tokens.append(.power)
            case "%": tokens.append(.percent)
            case "(": tokens.append(.lparen)
            case ")": tokens.append(.rparen)
            default:
                if ch == " " || ch == "\t" || ch == "\n" { break }
                throw CalculatorError.invalidCharacter(ch)
            }
            i += 1
        }
        try flush()
        return tokens
    }

    private struct Parser {
        private static let maxDepth = 128
        let tokens: [Token]
        var index = 0
        var depth = 0

        mutating func parse() throws -> Double {
            guard !tokens.isEmpty else { throw CalculatorError.empty }
            let value = try expression()
            guard index == tokens.count else { throw CalculatorError.unexpectedToken }
            guard value.isFinite else { throw CalculatorError.overflow }
            return value
        }

        private mutating func descend<T>(_ work: (inout Parser) throws -> T) throws -> T {
            depth += 1
            defer { depth -= 1 }
            guard depth <= Self.maxDepth else { throw CalculatorError.unexpectedToken }
            return try work(&self)
        }

        mutating func expression() throws -> Double {
            var value = try term()
            while index < tokens.count {
                switch tokens[index] {
                case .plus:
                    index += 1
                    value += try term()
                case .minus:
                    index += 1
                    value -= try term()
                default:
                    return value
                }
            }
            return value
        }

        mutating func term() throws -> Double {
            var value = try factor()
            while index < tokens.count {
                switch tokens[index] {
                case .multiply:
                    index += 1
                    value *= try factor()
                case .divide:
                    index += 1
                    let divisor = try factor()
                    guard divisor != 0 else { throw CalculatorError.divisionByZero }
                    value /= divisor
                default:
                    return value
                }
            }
            return value
        }

        mutating func factor() throws -> Double {
            var base = try unary()
            if index < tokens.count, case .power = tokens[index] {
                index += 1
                let exponent = try descend { try $0.factor() } // right associative: 2^3^2 = 512
                base = pow(base, exponent)
            }
            return base
        }

        mutating func unary() throws -> Double {
            guard index < tokens.count else { throw CalculatorError.unexpectedToken }
            switch tokens[index] {
            case .plus:
                index += 1
                return try descend { try $0.unary() }
            case .minus:
                index += 1
                return -(try descend { try $0.unary() })
            default:
                return try primary()
            }
        }

        mutating func primary() throws -> Double {
            guard index < tokens.count else { throw CalculatorError.unexpectedToken }
            var value: Double
            switch tokens[index] {
            case .number(let number):
                index += 1
                value = number
            case .lparen:
                index += 1
                value = try descend { try $0.expression() }
                guard index < tokens.count, case .rparen = tokens[index] else {
                    throw CalculatorError.unmatchedParenthesis
                }
                index += 1
            case .rparen:
                throw CalculatorError.unmatchedParenthesis
            default:
                throw CalculatorError.unexpectedToken
            }
            while index < tokens.count, case .percent = tokens[index] {
                index += 1
                value /= 100
            }
            return value
        }
    }
}

// MARK: - Running service

@MainActor
final class CalculatorDropletService: ObservableObject, DropletStartable {
    static let shared = CalculatorDropletService()

    @Published var expression = ""
    @Published private(set) var resultText = "0"
    @Published private(set) var error: CalculatorError?

    let defaults: UserDefaults
    init(defaults: UserDefaults = .droppy) { self.defaults = defaults }

    var isEnabled: Bool { defaults.bool(forKey: DropletKeys.calculator) }

    func start() {}
    func stop() {}
    func settingsChanged() {}

    func press(_ key: String) {
        expression += key
        recompute()
    }

    func backspace() {
        guard !expression.isEmpty else { return }
        expression.removeLast()
        recompute()
    }

    func clear() {
        expression = ""
        error = nil
        resultText = "0"
    }

    func recompute() {
        switch CalculatorEvaluator.result(expression) {
        case .success(let value):
            error = nil
            resultText = Self.display(value)
        case .failure(let failure):
            error = failure
            resultText = "—"
        }
    }

    static func display(_ value: Double) -> String {
        guard value.isFinite else { return "—" }
        if value.rounded() == value, abs(value) < 1e15 {
            return String(format: "%.0f", value)
        }
        var text = value.formatted(.number.precision(.fractionLength(0...8)))
        if text.hasSuffix(".0") { text.removeLast(2) }
        return text
    }
}
