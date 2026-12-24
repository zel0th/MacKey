import Foundation

/// Value-type training state. Injected dates make timing and pauses deterministic in tests.
public struct TypingEngine: Sendable {
    public private(set) var characters: [Character]
    public let policy: ErrorPolicy
    public let durationLimit: TimeInterval?
    public private(set) var cursor = 0
    public private(set) var attempts = 0
    public private(set) var errors = 0
    public private(set) var accepted: [Bool] = []
    public private(set) var pendingMistake: Character?
    public private(set) var keyPerformance: [String: KeyPerformance] = [:]
    public private(set) var combinationPerformance: [String: CombinationPerformance] = [:]
    private var lastCorrectElapsed: TimeInterval?
    private var acceptedCorrectCount = 0
    public private(set) var startedAt: Date?
    public private(set) var finishedAt: Date?
    public private(set) var pausedAt: Date?
    private var pausedDuration: TimeInterval = 0
    public init(text: String, policy: ErrorPolicy = .retry, durationLimit: TimeInterval? = nil) {
        characters = Array(Self.normalize(text)); self.policy = policy
        self.durationLimit = durationLimit.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
    }
    public static func normalize(_ text: String) -> String {
        text.precomposedStringWithCanonicalMapping
            .components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
    }
    public var expected: Character? { finishedAt == nil && cursor < characters.count ? characters[cursor] : nil }
    public var isComplete: Bool { finishedAt != nil || (!characters.isEmpty && cursor == characters.count) }
    public var correctCount: Int { acceptedCorrectCount }
    public var accuracy: Double { attempts == 0 ? 100 : Double(attempts - errors) / Double(attempts) * 100 }
    public var progress: Double { characters.isEmpty ? 0 : Double(cursor) / Double(characters.count) }
    public func elapsed(at date: Date) -> TimeInterval {
        guard let start = startedAt else { return 0 }
        let active = max(0, (finishedAt ?? pausedAt ?? date).timeIntervalSince(start) - pausedDuration)
        return min(active, durationLimit ?? active)
    }
    public func cpm(at date: Date) -> Double {
        let duration = elapsed(at: date)
        return duration >= 1 ? Double(correctCount) * 60 / duration : 0
    }
    public func progress(at date: Date) -> Double {
        guard let durationLimit else { return progress }
        return min(1, elapsed(at: date) / durationLimit)
    }
    /// Extend a timed exercise before reaching the end. No saved progress is discarded.
    public mutating func appendLesson(_ text: String, separator: String = " ") {
        guard durationLimit != nil, !isComplete else { return }
        let next = Self.normalize(text)
        guard !next.isEmpty else { return }
        if !characters.isEmpty { characters.append(contentsOf: separator) }
        characters.append(contentsOf: next)
    }
    /// May be called from a timer or immediately before handling an input event.
    @discardableResult public mutating func finishIfTimeExpired(at date: Date) -> Bool {
        guard !isComplete, pausedAt == nil, let start = startedAt, let limit = durationLimit,
              elapsed(at: date) >= limit else { return false }
        finishedAt = start.addingTimeInterval(pausedDuration + limit)
        pendingMistake = nil
        return true
    }
    @discardableResult public mutating func type(_ character: Character, at date: Date, modifierMatch: Bool = true) -> Bool {
        _ = finishIfTimeExpired(at: date)
        guard !isComplete, pausedAt == nil, pendingMistake == nil, let expected else { return false }
        if startedAt == nil { startedAt = date }
        attempts += 1
        let matches = character == expected && modifierMatch
        var key = keyPerformance[String(expected), default: KeyPerformance()]
        key.attempts += 1
        if !matches { errors += 1; key.errors += 1 }
        keyPerformance[String(expected)] = key
        let active = elapsed(at: date)
        if cursor > 0, accepted.last == true, characters[cursor - 1] != " ", expected != " " {
            let pair = String(characters[cursor - 1]) + String(expected)
            var stats = combinationPerformance[pair, default: CombinationPerformance()]
            stats.attempts += 1
            if !matches { stats.errors += 1 }
            if matches, let previous = lastCorrectElapsed, active > previous {
                stats.timingSamples += 1
                stats.totalSeconds += active - previous
            }
            combinationPerformance[pair] = stats
        }
        if matches || policy == .flow {
            accepted.append(matches); cursor += 1
            if matches { acceptedCorrectCount += 1; lastCorrectElapsed = active }
            else { lastCorrectElapsed = nil }
            if isComplete { finishedAt = date }
        } else if policy == .correction { pendingMistake = character }
        return matches
    }
    public mutating func backspace() {
        guard !isComplete, pausedAt == nil else { return }
        if pendingMistake != nil { pendingMistake = nil; return }
        guard cursor > 0 else { return }
        cursor -= 1
        if accepted.removeLast() { acceptedCorrectCount -= 1 }
        lastCorrectElapsed = nil
    }
    public mutating func pause(at date: Date) {
        guard startedAt != nil, !isComplete, pausedAt == nil else { return }
        pausedAt = date
    }
    public mutating func resume(at date: Date) {
        guard let pausedAt else { return }
        pausedDuration += max(0, date.timeIntervalSince(pausedAt)); self.pausedAt = nil
    }
}
