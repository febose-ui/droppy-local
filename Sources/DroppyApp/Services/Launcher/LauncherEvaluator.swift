import Foundation

// The evaluator is intentionally a small, self-contained language. There is
// no `eval`, no `NSExpression` and no scripting bridge: a hand-written scanner
// and recursive-descent parser cover exactly the operators we advertise.

enum LauncherCalcError: Error, Equatable, Sendable {
    case invalid
    case divisionByZero
}

enum LauncherEvaluation: Sendable {
    case arithmetic(Double)
    case conversion(value: Double, from: String, to: String, result: Double)
    case currency(value: Double, from: String, to: String, result: Double)
    case error(String)
}

// MARK: - Unit table

enum LauncherUnitCategory: String, Sendable {
    case length, mass, temperature, time, data
}

struct LauncherUnit: Sendable {
    let canonical: String
    let category: LauncherUnitCategory
    /// Value in the category's base unit = (value - offset) * factor.
    let factor: Double
    let offset: Double

    static func linear(_ canonical: String, _ category: LauncherUnitCategory, _ factor: Double) -> LauncherUnit {
        LauncherUnit(canonical: canonical, category: category, factor: factor, offset: 0)
    }

    static func shifted(_ canonical: String, _ category: LauncherUnitCategory, _ factor: Double, _ offset: Double) -> LauncherUnit {
        LauncherUnit(canonical: canonical, category: category, factor: factor, offset: offset)
    }
}

/// Pure conversion table. All length/mass/time/data units share one base unit
/// per category; temperature uses an offset so Celsius, Fahrenheit and Kelvin
/// can round-trip through the same two-line formula.
enum LauncherUnitTable {
    private static let units: [String: LauncherUnit] = {
        var table: [String: LauncherUnit] = [:]
        func add(_ aliases: [String], _ unit: LauncherUnit) {
            for alias in aliases { table[alias] = unit }
        }
        // Length — base: metre
        let metre = LauncherUnit.linear("m", .length, 1)
        add(["m", "meter", "meters", "metre", "metres"], metre)
        add(["km", "kilometer", "kilometers", "kilometre", "kilometres"], .linear("m", .length, 1_000))
        add(["cm", "centimeter", "centimeters", "centimetre", "centimetres"], .linear("m", .length, 0.01))
        add(["mm", "millimeter", "millimeters", "millimetre", "millimetres"], .linear("m", .length, 0.001))
        add(["mi", "mile", "miles"], .linear("m", .length, 1_609.344))
        add(["yd", "yard", "yards"], .linear("m", .length, 0.9144))
        add(["ft", "foot", "feet"], .linear("m", .length, 0.3048))
        add(["in", "inch", "inches"], .linear("m", .length, 0.0254))
        // Mass — base: kilogram
        add(["kg", "kilogram", "kilograms"], .linear("kg", .mass, 1))
        add(["g", "gram", "grams"], .linear("kg", .mass, 0.001))
        add(["mg", "milligram", "milligrams"], .linear("kg", .mass, 1e-6))
        add(["lb", "lbs", "pound", "pounds"], .linear("kg", .mass, 0.453_592_37))
        add(["oz", "ounce", "ounces"], .linear("kg", .mass, 0.028_349_523_125))
        // Time — base: second
        add(["s", "sec", "secs", "second", "seconds"], .linear("s", .time, 1))
        add(["min", "mins", "minute", "minutes"], .linear("s", .time, 60))
        add(["h", "hr", "hrs", "hour", "hours"], .linear("s", .time, 3_600))
        add(["d", "day", "days"], .linear("s", .time, 86_400))
        // Data — base: byte
        add(["b", "byte", "bytes"], .linear("B", .data, 1))
        add(["kb", "kilobyte", "kilobytes"], .linear("B", .data, 1_000))
        add(["mb", "megabyte", "megabytes"], .linear("B", .data, 1e6))
        add(["gb", "gigabyte", "gigabytes"], .linear("B", .data, 1e9))
        add(["tb", "terabyte", "terabytes"], .linear("B", .data, 1e12))
        add(["kib", "kibibyte", "kibibytes"], .linear("B", .data, 1_024))
        add(["mib", "mebibyte", "mebibytes"], .linear("B", .data, 1_048_576))
        add(["gib", "gibibyte", "gibibytes"], .linear("B", .data, 1_073_741_824))
        // Temperature — base: Celsius (F = C * 9/5 + 32, K = C + 273.15)
        add(["c", "celsius", "degc", "°c"], .shifted("C", .temperature, 1, 0))
        add(["f", "fahrenheit", "degf", "°f"], .shifted("C", .temperature, 5.0 / 9.0, 32))
        add(["k", "kelvin"], .shifted("C", .temperature, 1, 273.15))
        return table
    }()

    static func unit(for token: String) -> LauncherUnit? {
        units[token.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)]
    }

    static func convert(_ value: Double, from source: String, to target: String) -> Double? {
        guard value.isFinite,
              let a = unit(for: source), let b = unit(for: target), a.category == b.category else { return nil }
        let base = (value - a.offset) * a.factor
        let result = base / b.factor + b.offset
        return result.isFinite ? result : nil
    }

    private static let currencies: Set<String> = [
        "usd", "eur", "gbp", "jpy", "cad", "aud", "chf", "cny", "sek", "nok",
        "dkk", "nzd", "inr", "sgd", "hkd", "krw", "brl", "mxn", "zar", "pln"
    ]

    static func isCurrency(_ token: String) -> Bool {
        currencies.contains(token.lowercased())
    }
}

// MARK: - Safe arithmetic parser

private enum Token: Equatable {
    case number(Double)
    case plus, minus, times, divide, modulo
    case leftParen, rightParen
}

private struct Scanner {
    static func tokenize(_ text: String) -> Result<[Token], LauncherCalcError> {
        var tokens: [Token] = []
        var index = text.startIndex
        while index < text.endIndex {
            let char = text[index]
            if char.isWhitespace {
                index = text.index(after: index)
                continue
            }
            if char.isNumber || char == "." {
                var literal = ""
                var dots = 0
                while index < text.endIndex {
                    let current = text[index]
                    if current.isNumber {
                        literal.append(current)
                        index = text.index(after: index)
                    } else if current == "." {
                        dots += 1
                        guard dots == 1 else { return .failure(.invalid) }
                        literal.append(".")
                        index = text.index(after: index)
                    } else {
                        break
                    }
                }
                guard let value = Double(literal), value.isFinite else { return .failure(.invalid) }
                tokens.append(.number(value))
                continue
            }
            switch char {
            case "+": tokens.append(.plus)
            case "-": tokens.append(.minus)
            case "*": tokens.append(.times)
            case "/": tokens.append(.divide)
            case "%": tokens.append(.modulo)
            case "(": tokens.append(.leftParen)
            case ")": tokens.append(.rightParen)
            default: return .failure(.invalid)
            }
            index = text.index(after: index)
        }
        return .success(tokens)
    }
}

/// Recursive-descent parser: expression → term → factor → primary.
/// `%` is modulo (fmod), not "percent of".
private struct ExpressionParser {
    private static let maxDepth = 64
    private let tokens: [Token]
    private var position = 0

    init(_ tokens: [Token]) { self.tokens = tokens }

    mutating func parse() -> Result<Double, LauncherCalcError> {
        guard !tokens.isEmpty else { return .failure(.invalid) }
        let value = parseExpression(depth: 0)
        switch value {
        case .failure(let error):
            // Preserve the specific reason (division by zero) so the UI can
            // say what happened instead of a generic "Check the expression".
            return .failure(error)
        case .success(let result) where position == tokens.count:
            return result.isFinite ? .success(result) : .failure(.invalid)
        default:
            return .failure(.invalid)
        }
    }

    private mutating func parseExpression(depth: Int) -> Result<Double, LauncherCalcError> {
        guard depth <= Self.maxDepth else { return .failure(.invalid) }
        var left = parseTerm(depth: depth)
        while case .success(let lhs) = left, position < tokens.count {
            let op = tokens[position]
            guard op == .plus || op == .minus else { break }
            position += 1
            let right = parseTerm(depth: depth)
            switch right {
            case .success(let rhs):
                left = .success(op == .plus ? lhs + rhs : lhs - rhs)
            case .failure: return right
            }
        }
        return left
    }

    private mutating func parseTerm(depth: Int) -> Result<Double, LauncherCalcError> {
        var left = parseFactor(depth: depth)
        while case .success(let lhs) = left, position < tokens.count {
            let op = tokens[position]
            if op == .leftParen {
                // Implicit multiplication, e.g. 2(3 + 4).
                let right = parseFactor(depth: depth)
                switch right {
                case .success(let rhs): left = .success(lhs * rhs)
                case .failure: return right
                }
                continue
            }
            guard op == .times || op == .divide || op == .modulo else { break }
            position += 1
            let right = parseFactor(depth: depth)
            switch right {
            case .success(let rhs):
                switch op {
                case .times: left = .success(lhs * rhs)
                case .divide:
                    guard rhs != 0 else { return .failure(.divisionByZero) }
                    left = .success(lhs / rhs)
                case .modulo:
                    guard rhs != 0 else { return .failure(.divisionByZero) }
                    left = .success(lhs.truncatingRemainder(dividingBy: rhs))
                default: break
                }
            case .failure: return right
            }
        }
        return left
    }

    private mutating func parseFactor(depth: Int) -> Result<Double, LauncherCalcError> {
        guard depth <= Self.maxDepth, position < tokens.count else { return .failure(.invalid) }
        switch tokens[position] {
        case .plus:
            position += 1
            return parseFactor(depth: depth + 1)
        case .minus:
            position += 1
            switch parseFactor(depth: depth + 1) {
            case .success(let value): return .success(-value)
            case .failure(let error): return .failure(error)
            }
        default:
            return parsePrimary(depth: depth)
        }
    }

    private mutating func parsePrimary(depth: Int) -> Result<Double, LauncherCalcError> {
        guard depth <= Self.maxDepth, position < tokens.count else { return .failure(.invalid) }
        let token = tokens[position]
        switch token {
        case .number(let value):
            position += 1
            return .success(value)
        case .leftParen:
            position += 1
            let inner = parseExpression(depth: depth + 1)
            guard position < tokens.count, tokens[position] == .rightParen else { return .failure(.invalid) }
            position += 1
            return inner
        default:
            return .failure(.invalid)
        }
    }
}

enum LauncherEvaluator {
    /// A query like "100 usd to eur" is evaluated; ordinary searches are not,
    /// so a word such as "add" never produces a bogus result row.
    static func looksEvaluable(_ query: String) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.contains(where: \.isNumber) else { return false }
        if parseConversion(trimmed) != nil { return true }
        return trimmed.contains(where: { "+-*/%()".contains($0) })
    }

    /// Full evaluation. Currency uses an injected provider in tests; the
    /// default is a live, keyless rate service and never a guessed number.
    static func evaluate(
        query: String,
        rateProvider: (@Sendable (String, String) async throws -> Double)? = nil
    ) async -> LauncherEvaluation? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if let conversion = parseConversion(trimmed) {
            return await evaluateConversion(conversion, rateProvider: rateProvider)
        }
        if trimmed.contains(where: \.isNumber), trimmed.contains(where: { "+-*/%()".contains($0) }) {
            return evaluateArithmetic(trimmed)
        }
        return nil
    }

    static func evaluateArithmetic(_ expression: String) -> LauncherEvaluation {
        switch arithmetic(expression) {
        case .success(let value): return .arithmetic(value)
        case .failure(.divisionByZero): return .error(L10n.s("Can’t divide by zero."))
        case .failure(.invalid): return .error(L10n.s("Check the expression."))
        }
    }

    private static func arithmetic(_ expression: String) -> Result<Double, LauncherCalcError> {
        switch Scanner.tokenize(expression) {
        case .failure(let error): return .failure(error)
        case .success(let tokens):
            var parser = ExpressionParser(tokens)
            return parser.parse()
        }
    }

    /// Splits "10 km to mi" into its three parts. The last separator token
    /// wins so "10 in to cm" reads the first `in` as the inch unit.
    static func parseConversion(_ text: String) -> (value: Double, from: String, to: String)? {
        let tokens = text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard tokens.count >= 3 else { return nil }
        let separators = tokens.enumerated().filter { ["to", "in", "as"].contains($0.element.lowercased()) }
        for separator in separators.reversed() {
            let left = Array(tokens[..<separator.offset])
            let right = Array(tokens[(separator.offset + 1)...])
            guard left.count >= 2, let value = Double(left[0]), value.isFinite else { continue }
            let from = left.dropFirst().joined(separator: " ")
            let to = right.joined(separator: " ")
            guard !from.isEmpty, !to.isEmpty else { continue }
            return (value, from, to)
        }
        return nil
    }

    private static func evaluateConversion(
        _ conversion: (value: Double, from: String, to: String),
        rateProvider: (@Sendable (String, String) async throws -> Double)?
    ) async -> LauncherEvaluation {
        let from = conversion.from
        let to = conversion.to
        if let result = LauncherUnitTable.convert(conversion.value, from: from, to: to) {
            return .conversion(value: conversion.value, from: from, to: to, result: result)
        }
        guard LauncherUnitTable.isCurrency(from), LauncherUnitTable.isCurrency(to) else {
            return .error(L10n.s("I don’t know that unit."))
        }
        let source = from.uppercased()
        let target = to.uppercased()
        if source == target {
            return .conversion(value: conversion.value, from: source, to: target, result: conversion.value)
        }
        do {
            let provider: @Sendable (String, String) async throws -> Double = rateProvider ?? { from, to in
                try await liveRate(from, to)
            }
            let rate = try await provider(source, target)
            let converted = conversion.value * rate
            guard rate.isFinite, rate > 0, converted.isFinite else { return .error(currencyUnavailableMessage) }
            return .currency(value: conversion.value, from: source, to: target,
                             result: converted)
        } catch {
            return .error(currencyUnavailableMessage)
        }
    }

    /// Honest offline copy — no number is shown when no rate was fetched.
    static var currencyUnavailableMessage: String {
        L10n.s("Live rates need an internet connection — no exchange rate shown offline.")
    }
    static var currencyLabel: String { L10n.s("live rate, online only") }

    /// Public, keyless endpoint. `from` / `to` are validated three-letter codes
    /// before this is ever called.
    static func liveRate(_ from: String, _ to: String) async throws -> Double {
        guard LauncherUnitTable.isCurrency(from), LauncherUnitTable.isCurrency(to),
              var components = URLComponents(string: "https://api.frankfurter.app/latest") else {
            throw URLError(.badURL)
        }
        components.queryItems = [URLQueryItem(name: "from", value: from), URLQueryItem(name: "to", value: to)]
        guard let url = components.url else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.timeoutInterval = 3
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        struct Reply: Decodable { let rates: [String: Double] }
        let reply = try JSONDecoder().decode(Reply.self, from: data)
        guard let rate = reply.rates[to.uppercased()] else { throw URLError(.cannotParseResponse) }
        return rate
    }

    /// Presentation helper shared by the panel and the tests.
    static func display(_ evaluation: LauncherEvaluation) -> (title: String, detail: String?) {
        switch evaluation {
        case .arithmetic(let value):
            return (format(value), L10n.s("Calculator"))
        case .conversion(let value, let from, let to, let result):
            return ("\(format(value)) \(from) = \(format(result)) \(to)", L10n.s("Unit conversion"))
        case .currency(let value, let from, let to, let result):
            return ("\(format(value)) \(from) = \(format(result)) \(to)", currencyLabel)
        case .error(let message):
            return (message, L10n.s("Pulse"))
        }
    }

    static func format(_ value: Double) -> String {
        guard value.isFinite, value.truncatingRemainder(dividingBy: 1) != 0 else {
            return String(format: "%.0f", value)
        }
        // Four decimals, or four significant digits for values below 1, so
        // "1 mg in kg" reads 0.000001 rather than rounding away to "0".
        let magnitude = abs(value)
        let leadingZeros = magnitude < 1 ? Int((-log10(magnitude)).rounded(.up)) - 1 : 0
        var formatted = String(format: "%.\(min(4 + leadingZeros, 15))f", value)
        if formatted.contains(".") {
            while formatted.last == "0" { formatted.removeLast() }
            if formatted.last == "." { formatted.removeLast() }
        }
        return formatted
    }
}
