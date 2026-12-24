import Foundation

/// A deterministic recommendation based on recent observations in the current layout.
/// A plan is snapshotted when a lesson begins, so its targets do not change mid-session.
public struct PracticePlan: Equatable, Sendable {
    public struct Target: Equatable, Sendable {
        public let text: String
        public let isPair: Bool
        public let measuredAccuracy: Double
        public let measuredLatency: TimeInterval?
    }
    public let targets: [Target]
    public let minimumAttempts = 5
    public let accuracyGoal = 95.0

    public init(preferences: Preferences, level: Int, layout: KeyboardLayout,
                weaknesses: [String: KeyPerformance], combinations: [String: CombinationPerformance]) {
        let alphabet = Set(preferences.language.letters(level: preferences.mode == .expert ? 6 : level)).intersection(layout.supported)
        let allowed: (String) -> Bool = { $0.allSatisfy(alphabet.contains) }
        let keys = weaknesses.filter { $0.key.count == 1 && allowed($0.key) && $0.value.attempts >= KeyStatistic.minimumAttempts && $0.value.accuracy < 95 }
            .sorted { a, b in a.value.accuracy == b.value.accuracy ? a.key < b.key : a.value.accuracy < b.value.accuracy }
        let pairs = combinations.filter { $0.key.count == 2 && allowed($0.key) && $0.value.attempts >= 5 && ($0.value.accuracy < 95 || ($0.value.timingSamples >= 5 && ($0.value.averageSeconds ?? 0) >= 0.6)) }
            .sorted { a, b in a.value.weakness == b.value.weakness ? a.key < b.key : a.value.weakness > b.value.weakness }
        targets = keys.prefix(2).map { Target(text: $0.key, isPair: false, measuredAccuracy: $0.value.accuracy, measuredLatency: nil) }
            + pairs.prefix(2).map { Target(text: $0.key, isPair: true, measuredAccuracy: $0.value.accuracy, measuredLatency: $0.value.timingSamples >= 5 ? $0.value.averageSeconds : nil) }
    }

    /// Do not label a result successful if a target was barely encountered or never typed.
    public func result(for target: Target, engine: TypingEngine) -> (attempts: Int, accuracy: Double?, reached: Bool) {
        let attempts: Int, accuracy: Double, latency: TimeInterval?, timingSamples: Int
        if target.isPair {
            let stats = engine.combinationPerformance[target.text, default: .init()]
            attempts = stats.attempts; accuracy = stats.accuracy; latency = stats.averageSeconds; timingSamples = stats.timingSamples
        } else {
            let stats = engine.keyPerformance[target.text, default: .init()]
            attempts = stats.attempts; accuracy = stats.accuracy; latency = nil; timingSamples = 0
        }
        let latencyGoal = target.measuredLatency.map { $0 >= 0.6 } ?? false
        let latencyReached = !latencyGoal || (timingSamples >= minimumAttempts && (latency ?? .infinity) < 0.6)
        return (attempts, attempts > 0 ? accuracy : nil, attempts >= minimumAttempts && accuracy >= accuracyGoal && latencyReached)
    }

    public func lesson(preferences: Preferences, level: Int, layout: KeyboardLayout) -> String {
        var rng = SystemRandomNumberGenerator()
        return lesson(preferences: preferences, level: level, layout: layout, using: &rng)
    }

    public func lesson<R: RandomNumberGenerator>(preferences: Preferences, level: Int, layout: KeyboardLayout, using rng: inout R) -> String {
        var p = preferences; p.practiceFocus = .adaptive; p.capitals = false; p.numbers = false; p.punctuation = false
        let baseline = LessonGenerator.generate(preferences: p, level: level, weaknesses: [:], supported: layout.supported, using: &rng)
        guard !targets.isEmpty else { return baseline }
        // Every target is explicitly repeated six times in isolated chunks.
        // Pair practice has genuine adjacent transitions. Extra repetition and
        // ordinary words give enough evidence without silently changing level.
        var blocks = targets.map { target in Array(repeating: target.text, count: 6).joined(separator: " ") }
        blocks.shuffle(using: &rng)
        if !baseline.isEmpty { blocks.append(baseline) }
        return blocks.joined(separator: " ")
    }
}

public enum NumericInput: String, Codable, CaseIterable, Sendable {
    case numberRow, keypad
    public var title: String { self == .keypad ? "Цифровой блок" : "Верхний ряд цифр" }
}

public enum NumericPractice {
    // Apple virtual key codes for the physical numeric pad, independent of text locale.
    public static let keypad: [Int: Character] = [82:"0", 83:"1", 84:"2", 85:"3", 86:"4", 87:"5", 88:"6", 89:"7", 91:"8", 92:"9"]
    public static let digits = Set("0123456789")
    public static let rowCodes = Set(KeyboardLayout.numberCodes)

    public static func hint(for character: Character, input: NumericInput, layout: KeyboardLayout) -> (code: Int, shift: Bool, option: Bool)? {
        guard digits.contains(character) else { return nil }
        if input == .keypad {
            return keypad.first(where: { $0.value == character }).map { ($0.key, false, false) }
        }
        var row = layout
        row.glyphs = row.glyphs.filter { rowCodes.contains($0.key) }
        return row.hint(for: character)
    }

    public static func character(code: Int, shift: Bool, caps: Bool, option: Bool, input: NumericInput, layout: KeyboardLayout) -> Character? {
        if input == .keypad { return shift || option ? nil : keypad[code] }
        guard rowCodes.contains(code), let character = layout.character(code: code, shift: shift, caps: caps, option: option), digits.contains(character) else { return nil }
        return character
    }

    public static func lesson<R: RandomNumberGenerator>(input: NumericInput, layout: KeyboardLayout, count: Int, using rng: inout R) -> String {
        let available = digits.sorted().filter { hint(for: $0, input: input, layout: layout) != nil }
        guard !available.isEmpty else { return "" }
        return String((0..<(min(100, max(5, count)) * 4)).compactMap { _ in available.randomElement(using: &rng) })
    }
}

public enum CodePractice {
    // Short, original, non-executed examples. Whitespace is normalized, as in ordinary text exercises;
    // this is syntax-character practice, not writing or running a program.
    public static let snippets = [
        "let total = values.reduce(0, +)", "if score >= 10 { print(score) }", "for i in 0..<3 { values[i] += 1 }",
        "const names = ['Ada', 'Grace'];", "function add(a, b) { return a + b; }", "const ok = value !== null;",
        "def square(x): return x ** 2", "items = [x for x in range(10)]", "config = {\"name\": \"MacKey\"}",
        "while count > 0 { count -= 1 }", "result = (a + b) / 2", "let key = \"value\";"
    ]
    public static func available(in layout: KeyboardLayout) -> [String] {
        snippets.filter { $0.allSatisfy(layout.supported.contains) }
    }
    public static func lesson<R: RandomNumberGenerator>(layout: KeyboardLayout, count: Int, using rng: inout R) -> String {
        let pool = available(in: layout)
        guard !pool.isEmpty else { return "" }
        return (0..<max(2, min(12, count / 4))).compactMap { _ in pool.randomElement(using: &rng) }.joined(separator: " ")
    }
}

/// The shortcut drill is an on-screen quiz. It never posts key events, installs
/// a global event tap, or intercepts real macOS Command/Control shortcuts.
public struct ShortcutPrompt: Identifiable, Equatable, Sendable {
    public let id: String
    public let action: String
    public let chord: String
    public static let all: [Self] = [
        .init(id: "copy", action: "Скопировать выделенное", chord: "⌘ C"),
        .init(id: "paste", action: "Вставить из буфера обмена", chord: "⌘ V"),
        .init(id: "cut", action: "Вырезать выделенное", chord: "⌘ X"),
        .init(id: "undo", action: "Отменить действие", chord: "⌘ Z"),
        .init(id: "redo", action: "Повторить отменённое действие", chord: "⇧ ⌘ Z"),
        .init(id: "select", action: "Выделить всё", chord: "⌘ A"),
        .init(id: "find", action: "Найти текст", chord: "⌘ F"),
        .init(id: "save", action: "Сохранить документ", chord: "⌘ S"),
        .init(id: "close", action: "Закрыть окно", chord: "⌘ W"),
        .init(id: "print", action: "Открыть печать", chord: "⌘ P"),
        .init(id: "settings", action: "Открыть настройки приложения", chord: "⌘ ,"),
        .init(id: "screenshot", action: "Снимок области экрана", chord: "⇧ ⌘ 4"),
    ]
}
public struct ShortcutQuiz: Sendable {
    public let questions: [ShortcutPrompt]
    public let answers: [[String]]
    public private(set) var cursor = 0
    public private(set) var correct = 0
    public private(set) var previousCorrect: Bool?
    public var isComplete: Bool { cursor == questions.count }
    public init<R: RandomNumberGenerator>(using rng: inout R) {
        let prompts = ShortcutPrompt.all.shuffled(using: &rng)
        questions = prompts
        answers = prompts.map { q in
            var choices = ShortcutPrompt.all.filter { $0.id != q.id }.shuffled(using: &rng).prefix(3).map(\.chord)
            choices.append(q.chord)
            return choices.shuffled(using: &rng)
        }
    }
    public init() { var rng = SystemRandomNumberGenerator(); self.init(using: &rng) }
    @discardableResult public mutating func choose(_ chord: String) -> Bool? {
        guard !isComplete, answers[cursor].contains(chord) else { return nil }
        let matched = questions[cursor].chord == chord
        if matched { correct += 1 }
        previousCorrect = matched; cursor += 1
        return matched
    }
}

public struct ShortcutPracticeRecord: Codable, Identifiable, Sendable {
    public var id = UUID()
    public var date: Date
    public var correct: Int
    public var questions: Int
    public init(date: Date, correct: Int, questions: Int) { self.date = date; self.correct = correct; self.questions = questions }
}

/// Daily summaries are calculated only for one comparable type/layout at a time.
/// Accuracy is weighted by actual attempts and speed by valid active time.
public struct PracticeDay: Identifiable, Sendable {
    public let date: Date
    public var id: Date { date }
    public let sessions: Int
    public let attempts: Int
    public let errors: Int
    public let speedCharacters: Int
    public let speedDuration: TimeInterval
    public let activeSeconds: TimeInterval
    public var accuracy: Double? { attempts > 0 ? 100 * Double(attempts - errors) / Double(attempts) : nil }
    public var cpm: Double? { speedDuration > 0 ? Double(speedCharacters) * 60 / speedDuration : nil }
}
public enum PracticeTrend {
    private struct Accumulator {
        var sessions = 0, attempts = 0, errors = 0, speedCharacters = 0
        var speedDuration: TimeInterval = 0, activeSeconds: TimeInterval = 0
        mutating func add(_ session: SessionRecord) {
            sessions += 1
            if session.duration.isFinite && session.duration >= 0 {
                activeSeconds += session.duration
                if session.duration >= 1 && session.characters >= 0 {
                    speedCharacters += session.characters; speedDuration += session.duration
                }
            }
            for key in session.keys.values where key.attempts > 0 && key.errors >= 0 && key.errors <= key.attempts {
                attempts += key.attempts; errors += key.errors
            }
        }
        func summary(date: Date) -> PracticeDay {
            PracticeDay(date: date, sessions: sessions, attempts: attempts, errors: errors,
                        speedCharacters: speedCharacters, speedDuration: speedDuration, activeSeconds: activeSeconds)
        }
    }
    public static func daily(history: [SessionRecord], days: Int, now: Date, calendar: Calendar = .current) -> [PracticeDay] {
        let count = max(1, min(60, days))
        let today = calendar.startOfDay(for: now)
        let start = calendar.date(byAdding: .day, value: 1 - count, to: today) ?? today
        // At most `count` daily accumulators; do not retain a second copy of the
        // session arrays, or use one chart observation per keystroke.
        var grouped: [Date: Accumulator] = [:]
        for s in history where s.date >= start && s.date <= now {
            grouped[calendar.startOfDay(for: s.date), default: .init()].add(s)
        }
        return (0..<count).compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: offset, to: start) else { return nil }
            return grouped[date, default: .init()].summary(date: date)
        }
    }
    public static func summarize(_ sessions: [SessionRecord], date: Date) -> PracticeDay {
        var result = Accumulator()
        for session in sessions { result.add(session) }
        return result.summary(date: date)
    }
}
