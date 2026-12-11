import Foundation

/// Display-only interpretation of the existing per-symbol totals.
/// Lesson generation continues to use every attempt, even below this threshold.
public struct KeyStatistic: Sendable {
    public static let minimumAttempts = 10
    public let symbol: String
    public let totals: KeyPerformance
    public var hasEnoughData: Bool { totals.attempts >= Self.minimumAttempts }

    public static func ordered(_ statistics: [String: KeyPerformance]) -> [Self] {
        statistics.map { Self(symbol: $0.key, totals: $0.value) }.sorted { lhs, rhs in
            if lhs.hasEnoughData != rhs.hasEnoughData { return lhs.hasEnoughData }
            if lhs.hasEnoughData, lhs.totals.accuracy != rhs.totals.accuracy {
                return lhs.totals.accuracy < rhs.totals.accuracy
            }
            return lhs.symbol < rhs.symbol
        }
    }

    public var counts: String {
        let errors = Self.form(totals.errors, "ошибка", "ошибки", "ошибок")
        let attempts = Self.form(totals.attempts, "попытки", "попыток", "попыток")
        return "\(totals.errors) \(errors) из \(totals.attempts) \(attempts)"
    }

    public var status: String {
        guard hasEnoughData else { return "Мало данных" }
        let value = totals.accuracy.formatted(.number.locale(Locale(identifier: "ru_RU")).precision(.fractionLength(0...1)))
        return "\(value)%"
    }

    public var accessibilityLabel: String {
        let result = hasEnoughData ? "точность \(status)" : status
        return "\(spokenSymbol), \(counts), \(result)"
    }

    private var spokenSymbol: String {
        if let name = Self.symbolNames[symbol] { return name }
        if symbol.first?.isUppercase == true { return "Заглавная \(symbol)" }
        if symbol.first?.isLowercase == true { return "Строчная \(symbol)" }
        return "Символ \(symbol)"
    }

    private static let symbolNames = [
        " ": "Пробел", ".": "Точка", ",": "Запятая", "!": "Восклицательный знак",
        "?": "Вопросительный знак", ":": "Двоеточие", ";": "Точка с запятой",
        "-": "Дефис", "—": "Тире", "_": "Подчёркивание", "…": "Многоточие",
        "\"": "Кавычка", "'": "Апостроф", "«": "Открывающая кавычка", "»": "Закрывающая кавычка",
        "(": "Открывающая скобка", ")": "Закрывающая скобка", "/": "Косая черта",
        "\\": "Обратная косая черта", "%": "Знак процента", "№": "Знак номера"
    ]

    private static func form(_ count: Int, _ one: String, _ few: String, _ many: String) -> String {
        if (11...14).contains(count % 100) { return many }
        switch count % 10 {
        case 1: return one
        case 2...4: return few
        default: return many
        }
    }
}
