import Foundation
import Testing
#if canImport(MacKeyCore)
@testable import MacKeyCore
#else
@testable import MacKey
#endif

@Suite("Typing behavior") struct TypingTests {
    let start = Date(timeIntervalSince1970: 1_000)
    @Test func mistakesDoNotAdvanceInRetryMode() {
        var engine = TypingEngine(text: "ab")
        let wrong = engine.type("x", at: start)
        #expect(!wrong)
        #expect(engine.cursor == 0)
        let first = engine.type("a", at: start.addingTimeInterval(1))
        #expect(first)
        let second = engine.type("b", at: start.addingTimeInterval(2))
        #expect(second)
        #expect(engine.isComplete)
        #expect(engine.errors == 1)
        #expect(abs(engine.accuracy - 200.0 / 3) < 0.001)
        #expect(engine.cpm(at: start.addingTimeInterval(50)) == 60)
    }
    @Test func correctionRequiresDelete() {
        var engine = TypingEngine(text: "ab", policy: .correction)
        engine.type("x", at: start)
        engine.type("a", at: start)
        #expect(engine.cursor == 0)
        #expect(engine.attempts == 1)
        engine.backspace()
        #expect(engine.pendingMistake == nil)
        engine.type("a", at: start.addingTimeInterval(1))
        #expect(engine.cursor == 1)
        #expect(engine.errors == 1)
    }
    @Test func flowErrorsAreExcludedFromSpeed() {
        var engine = TypingEngine(text: "ab", policy: .flow)
        engine.type("x", at: start)
        engine.type("b", at: start.addingTimeInterval(2))
        #expect(engine.isComplete)
        #expect(engine.correctCount == 1)
        #expect(engine.accuracy == 50)
        #expect(engine.cpm(at: start.addingTimeInterval(2)) == 30)
    }
    @Test func pausedTimeAndInputAreExcluded() {
        var engine = TypingEngine(text: "abc")
        engine.type("a", at: start)
        engine.pause(at: start.addingTimeInterval(2))
        engine.type("b", at: start.addingTimeInterval(3))
        #expect(engine.cursor == 1)
        engine.resume(at: start.addingTimeInterval(102))
        engine.type("b", at: start.addingTimeInterval(103))
        engine.type("c", at: start.addingTimeInterval(104))
        #expect(engine.elapsed(at: start.addingTimeInterval(200)) == 4)
        #expect(engine.cpm(at: start.addingTimeInterval(200)) == 45)
    }
    @Test func deleteDoesNotEraseErrorHistoryOrProduceNegativeCursor() {
        var engine = TypingEngine(text: "abc")
        engine.backspace(); engine.type("x", at: start); engine.type("a", at: start)
        engine.backspace(); engine.backspace()
        #expect(engine.cursor == 0)
        #expect(engine.correctCount == 0)
        #expect(engine.errors == 1)
    }
    @Test func completionFreezesInputAndClock() {
        var engine = TypingEngine(text: "ab")
        engine.type("a", at: start); engine.type("b", at: start.addingTimeInterval(1))
        engine.backspace(); engine.type("c", at: start.addingTimeInterval(20))
        #expect(engine.attempts == 2)
        #expect(engine.elapsed(at: start.addingTimeInterval(100)) == 1)
    }
    @Test func unicodeAndWhitespaceAreNormalized() {
        #expect(TypingEngine.normalize("  e\u{301}\n\tмир  ") == "é мир")
        #expect(TypingEngine(text: "  ").expected == nil)
    }
}
struct SeededRandom: RandomNumberGenerator {
    var state: UInt64 = 12345
    mutating func next() -> UInt64 { state = state &* 6364136223846793005 &+ 1442695040888963407; return state }
}
@Suite("Lessons and progress") struct LessonTests {
    @Test(arguments: PracticeLanguage.allCases, [1,2,3,4,5,6]) func lessonsOnlyContainUnlockedLetters(language: PracticeLanguage, level: Int) {
        var preferences = Preferences(); preferences.language = language; preferences.wordCount = 24
        var rng = SeededRandom()
        let text = LessonGenerator.generate(preferences: preferences, level: level, weaknesses: [:], using: &rng)
        #expect(!text.isEmpty)
        #expect(text.allSatisfy { $0 == " " || language.letters(level: level).contains($0) })
        #expect(text.split(separator: " ").count == 24)
    }
    @Test func decorationsAreReachableOnTheSelectedLayout() {
        var preferences = Preferences(); preferences.capitals = true; preferences.punctuation = true; preferences.numbers = true
        var rng = SeededRandom()
        let text = LessonGenerator.generate(preferences: preferences, level: 6, weaknesses: [:], supported: KeyboardLayout.russian.supported, using: &rng)
        #expect(text.allSatisfy { KeyboardLayout.russian.supported.contains($0) })
        #expect(text.contains(where: { $0.isNumber }))
        #expect(text.contains(where: { $0.isUppercase }))
    }
    @Test func weaknessWeightingChangesThePracticeDistribution() {
        var preferences = Preferences(); preferences.wordCount = 100
        var baselineRng = SeededRandom(); var weightedRng = SeededRandom()
        let baseline = LessonGenerator.generate(preferences: preferences, level: 1, weaknesses: [:], using: &baselineRng)
        let weighted = LessonGenerator.generate(preferences: preferences, level: 1, weaknesses: ["н": KeyPerformance(attempts: 20, errors: 20)], using: &weightedRng)
        #expect(weighted.filter { $0 == "н" }.count > baseline.filter { $0 == "н" }.count)
    }
    private func record(level: Int, accuracy: Double = 100, cpm: Double = 120) -> SessionRecord {
        var result = SessionRecord(date: .distantPast, preferences: Preferences(), level: level, engine: TypingEngine(text: "a"))
        result.accuracy = accuracy; result.cpm = cpm; return result
    }
    @Test func advancementNeedsTwoSuccessfulLessons() {
        #expect(Progression.nextLevel(current: 1, recent: [record(level: 1)]) == 1)
        #expect(Progression.nextLevel(current: 1, recent: [record(level: 1), record(level: 1)]) == 2)
        #expect(Progression.nextLevel(current: 2, recent: [record(level: 2, accuracy: 80)]) == 1)
        #expect(Progression.nextLevel(current: 6, recent: [record(level: 6), record(level: 6)]) == 6)
    }
    @Test func manualAndCustomDoNotUnlockAutomaticLessons() {
        var custom = record(level: 1); custom.mode = .custom
        #expect(Progression.nextLevel(current: 1, recent: [record(level: 1), custom]) == 1)
    }
    @Test func savedProgressRoundTrips() throws {
        var state = SavedState(); state.history = [record(level: 3)]; state.levels["ru|test"] = 3
        state.customTexts = [CustomText(title: "Текст", text: "Привет, мир!")]
        let data = try JSONEncoder().encode(state)
        let restored = try JSONDecoder().decode(SavedState.self, from: data)
        #expect(restored.history.count == 1); #expect(restored.levels["ru|test"] == 3)
        #expect(restored.customTexts == state.customTexts)
    }
}
@Suite("Keyboard mapping") struct KeyboardTests {
    @Test(arguments: [KeyboardLayout.russianMac, .russian, .english, .ukrainian, .dvorak, .colemak]) func everyGlyphHasAnInputAndHint(layout: KeyboardLayout) throws {
        for character in layout.supported {
            let hint = try #require(layout.hint(for: character))
            #expect(layout.character(code: hint.code, shift: hint.shift, caps: false, option: hint.option) == character)
        }
    }
    @Test(arguments: KeyboardShape.allCases) func keyboardIncludesAllFunctionKeysAndUniqueCodes(shape: KeyboardShape) {
        let keys = KeyboardGeometry.keys(shape: shape)
        #expect(Set(keys.map(\.code)).count == keys.count)
        #expect(keys.filter { $0.label.hasPrefix("F") }.count == 12)
        #expect(keys.allSatisfy { $0.x >= 0 && $0.x + $0.width <= 15.001 && $0.y + $0.height <= 5.821 })
        #expect(keys.contains { $0.code == 10 } == (shape == .iso))
    }
    @Test func shiftAndCapsLockBehaveLikePhysicalKeys() {
        #expect(KeyboardLayout.english.character(code: 0, shift: false, caps: true) == "A")
        #expect(KeyboardLayout.english.character(code: 0, shift: true, caps: true) == "a")
        #expect(KeyboardLayout.english.character(code: 18, shift: false, caps: true) == "1")
        #expect(KeyboardLayout.russian.hint(for: "Н")?.code == 16)
    }
}

@Suite("Transcript pagination") struct TranscriptTests {
    @Test(arguments: [1, 8, 25, 44, 70]) func everyCharacterSurvivesWrapping(capacity: Int) {
        let characters = Array("Привет, мир! café 👩🏽‍💻 сверхдлинноесловобезпробелов и финал")
        let layout = TranscriptLayout(characters: characters, capacity: capacity)
        #expect(layout.lines.flatMap { Array(characters[$0]) } == characters)
        #expect(layout.lines.allSatisfy { !$0.isEmpty && $0.count <= capacity })
        for cursor in characters.indices {
            let visible = layout.page(containing: cursor)
            #expect(visible.count <= 2)
            #expect(visible.contains { $0.contains(cursor) })
        }
    }
    @Test func pageTurnsAndBackspaceKeepCursorVisible() {
        let layout = TranscriptLayout(characters: Array("one two three four five six"), capacity: 8)
        let first = layout.page(containing: 0)
        let boundary = first.last!.upperBound
        #expect(layout.page(containing: boundary).first?.lowerBound == boundary)
        #expect(layout.page(containing: boundary - 1) == first)
        #expect(layout.page(containing: 10_000).last == layout.lines.last)
        #expect(TranscriptLayout().page(containing: 0).isEmpty)
    }
    @Test func longLessonAndResizeDoNotLoseTheActiveCharacter() {
        let characters = Array(String(repeating: "слово ", count: 8_000))
        for width in [12, 34, 60] {
            let layout = TranscriptLayout(characters: characters, capacity: width)
            for cursor in stride(from: 0, to: characters.count, by: 239) {
                #expect(layout.page(containing: cursor).contains { $0.contains(cursor) })
            }
        }
    }
}

@Suite("Default layout") struct DefaultLayoutTests {
    @Test func russianPrefersNativeMacEvenWhenPCComesFirst() {
        var native = KeyboardLayout.russianMac
        native.id = KeyboardLayout.russianMacSystemID
        let layouts = [KeyboardLayout.russian, .english, .russianMac, native]
        #expect(Preferences().layoutID == native.id)
        #expect(KeyboardLayout.preferred(for: .ru, among: layouts) == native)
        #expect(KeyboardLayout.preferred(for: .en, among: layouts) == .english)
    }
    @Test func missingSystemLayoutFallsBackToMacPunctuation() {
        let layout = KeyboardLayout.preferred(for: .ru, among: [.russian, .english])
        #expect(layout == .russianMac)
        #expect(layout.character(code: 42, shift: false, caps: false) == "ё")
        #expect(layout.character(code: 44, shift: true, caps: false) == "?")
        #expect(layout.character(code: 22, shift: true, caps: false) == ",")
        #expect(layout.character(code: 26, shift: true, caps: false) == ".")
        #expect(layout.character(code: 21, shift: true, caps: false) == "%")
        #expect(layout.character(code: 10, shift: false, caps: false) == ">")
    }
    @Test func existingPCPreferenceSurvivesPersistence() throws {
        var settings = Preferences(); settings.layoutID = KeyboardLayout.russian.id
        let restored = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(settings))
        #expect(restored.layoutID == "builtin.ru")
    }
}

@Suite("Per-symbol statistics") struct KeyStatisticTests {
    @Test(arguments: ErrorPolicy.allCases)
    func errorsBelongToExpectedSymbol(policy: ErrorPolicy) {
        let now = Date(timeIntervalSince1970: 1_000)
        var engine = TypingEngine(text: "А а", policy: policy)
        engine.type("х", at: now)
        if policy == .correction {
            engine.type("А", at: now) // Ignored until Delete.
            engine.backspace()
        }
        if policy != .flow { engine.type("А", at: now) }
        engine.type(" ", at: now)
        engine.type("а", at: now)
        let record = SessionRecord(date: now, preferences: Preferences(), level: 1, engine: engine)
        #expect(engine.isComplete)
        #expect(record.keys["х"] == nil)
        #expect(record.keys["А"] == KeyPerformance(attempts: policy == .flow ? 1 : 2, errors: 1))
        #expect(record.keys[" "] == KeyPerformance(attempts: 1))
        #expect(record.keys["а"] == KeyPerformance(attempts: 1))
    }

    @Test func smallSamplesComeLastWithoutAccuracyRanking() {
        let entries = KeyStatistic.ordered([
            "б": .init(attempts: 1, errors: 1), "а": .init(attempts: 9),
            "ж": .init(attempts: 10), "ю": .init(attempts: 10, errors: 2),
            "п": .init(attempts: 20, errors: 4)
        ])
        #expect(entries.map(\.symbol) == ["п", "ю", "ж", "а", "б"])
        #expect(entries.map(\.status) == ["80%", "80%", "100%", "Мало данных", "Мало данных"])
        #expect(KeyStatistic.ordered([:]).isEmpty)
    }

    @Test(arguments: [
        (0, 1, "0 ошибок из 1 попытки"), (1, 2, "1 ошибка из 2 попыток"),
        (2, 37, "2 ошибки из 37 попыток"), (11, 11, "11 ошибок из 11 попыток"),
        (14, 21, "14 ошибок из 21 попытки"), (21, 22, "21 ошибка из 22 попыток"),
        (22, 111, "22 ошибки из 111 попыток")
    ])
    func russianCounts(errors: Int, attempts: Int, expected: String) throws {
        let entry = try #require(KeyStatistic.ordered([" ": .init(attempts: attempts, errors: errors)]).first)
        #expect(entry.counts == expected)
        #expect(entry.accessibilityLabel.hasPrefix("Пробел, \(expected), "))
    }

    @Test func accessibleDescriptionsDistinguishCaseAndPunctuation() {
        let entries = KeyStatistic.ordered([
            "Я": .init(attempts: 37, errors: 2), "я": .init(attempts: 1), ",": .init(attempts: 1, errors: 1)
        ])
        #expect(entries.map(\.accessibilityLabel) == [
            "Заглавная Я, 2 ошибки из 37 попыток, точность 94,6%",
            "Запятая, 1 ошибка из 1 попытки, Мало данных",
            "Строчная я, 0 ошибок из 1 попытки, Мало данных"
        ])
    }
}

@Suite("Statistics pagination") struct StatisticsPaginationTests {
    @Test(arguments: [0, 1, 8, 9, 24, 25, 65, 5_000], [8, 24])
    func pagesCoverEveryItemExactlyOnce(count: Int, size: Int) {
        let first = PageWindow(itemCount: count, pageSize: size, requestedIndex: 0)
        let pages = (0..<first.pageCount).map { PageWindow(itemCount: count, pageSize: size, requestedIndex: $0) }
        #expect(pages.flatMap { Array($0.range) } == Array(0..<count))
        #expect(pages.allSatisfy { $0.range.count <= size })
        #expect(!first.hasPrevious)
        #expect(pages.last?.hasNext == false)
    }
    @Test func shrinkingHistoryAndInvalidRequestsStayInBounds() {
        let last = PageWindow(itemCount: 9, pageSize: 8, requestedIndex: 999)
        #expect(last.index == 1 && last.range == 8..<9)
        #expect(last.hasPrevious && !last.hasNext)
        #expect(PageWindow(itemCount: 9, pageSize: 8, requestedIndex: -1).index == 0)
        #expect(PageWindow(itemCount: 0, pageSize: 8, requestedIndex: 2).range.isEmpty)
        #expect(PageWindow(itemCount: -1, pageSize: 0, requestedIndex: -1).pageCount == 1)
    }
}

@Suite("Custom text validation") struct TextValidationTests {
    @Test(arguments: [0, 1, 50_000, 50_001]) func lengthBoundary(count: Int) {
        let result = TextValidation(text: String(repeating: "a", count: count), supported: ["a", " "])
        #expect(result.characterCount == count)
        #expect(result.canStart == (count > 0 && count <= 50_000))
        #expect(result.isTooLong == (count > 50_000))
        #expect(result.issue == (count == 0 ? .empty : count > 50_000 ? .tooLong : nil))
        if result.isTooLong { #expect(result.normalized.isEmpty && result.unsupported.isEmpty) }
    }
    @Test func normalizationAndUnsupportedCharactersAgreeWithEngine() {
        let result = TextValidation(text: "  e\u{301}\t🙂\n🙂  б ", supported: ["é", " "])
        #expect(result.normalized == "é 🙂 🙂 б")
        #expect(result.unsupported == ["б", "🙂"])
        #expect(!result.canStart)
        #expect(result.issue == .unsupportedCharacters)
        #expect(Array(result.normalized) == TypingEngine(text: result.normalized).characters)
        #expect(!TextValidation(text: " \n\t ", supported: [" "]).canStart)
        #expect(TextValidation(text: " \n\t ", supported: [" "]).issue == .empty)
    }
    @Test func keyboardLayersNeverMergeOrSplitGraphemes() throws {
        let layout = KeyboardLayout(id: "test", name: "Test", language: "en", glyphs: [
            0: KeyGlyph("a", "A", option: "¨", optionShift: "\u{0308}"),
            1: KeyGlyph("ß", "SS", option: "ab", optionShift: "👨‍👩‍👧‍👦")
        ])
        #expect(layout.supported == ["a", "A", "¨", "\u{0308}", "ß", "👨‍👩‍👧‍👦", " "])
        #expect(!layout.supported.contains("¨\u{0308}"))
        #expect(!layout.supported.contains("S"))
        for character in layout.supported {
            let hint = try #require(layout.hint(for: character))
            #expect(layout.character(code: hint.code, shift: hint.shift, caps: false, option: hint.option) == character)
        }
        #expect(TextValidation(text: "¨", supported: layout.supported).canStart)
        #expect(!TextValidation(text: "¨\u{0308}", supported: layout.supported).canStart)
    }
}

// The lock protects the test probe shared with the disk queue, not application state.
private final class WriteProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [(Int, Bool)] = []
    func append(_ value: Int) { lock.withLock { entries.append((value, Thread.isMainThread)) } }
    var values: [Int] { lock.withLock { entries.map(\.0) } }
    var usedMainThread: Bool { lock.withLock { entries.contains { $0.1 } } }
}

@Suite("Background persistence", .timeLimit(.minutes(1))) @MainActor struct PersistenceTests {
    @Test func writesCompleteStateAndPreservesSubmittedSnapshot() async throws {
        let folder = URL.temporaryDirectory.appending(path: "MacKey-persistence-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "state.json")
        let writer = StatePersistence(url: url)
        var state = SavedState()
        state.preferences.fontSize = 44
        state.levels["ru|test"] = 3
        state.customTexts = [CustomText(title: "Тест", text: "она")]
        state.history = [SessionRecord(date: .distantPast, preferences: state.preferences, level: 3, engine: TypingEngine(text: "она"))]
        writer.enqueue(state)
        state.preferences.fontSize = 22
        state.customTexts.removeAll()
        let error = await writer.flush()
        #expect(error == nil)
        let loaded = try JSONDecoder().decode(SavedState.self, from: Data(contentsOf: url))
        #expect(loaded.preferences.fontSize == 44)
        #expect(loaded.levels["ru|test"] == 3)
        #expect(loaded.customTexts.first?.text == "она")
        #expect(loaded.history.count == 1)
    }
    @Test func slowWritesAreOffMainActorAndCoalesceToNewestState() async throws {
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let started = AsyncStream<Void>.makeStream()
        let probe = WriteProbe()
        let writer = StatePersistence { state in
            if state.preferences.fontSize == 22 {
                started.continuation.yield(())
                guard gate.wait(timeout: .now() + 10) == .success else { throw CocoaError(.fileWriteUnknown) }
            }
            probe.append(state.preferences.fontSize)
        }
        var state = SavedState(); state.preferences.fontSize = 22
        writer.enqueue(state)
        var iterator = started.stream.makeAsyncIterator()
        _ = await iterator.next() // The main actor remains responsive while disk is blocked.
        for size in 23...48 { state.preferences.fontSize = size; writer.enqueue(state) }
        async let first = writer.flush()
        async let second = writer.flush()
        gate.signal()
        let results = await (first, second)
        #expect(results.0 == nil && results.1 == nil)
        #expect(probe.values == [22, 48])
        #expect(!probe.usedMainThread)
        started.continuation.finish()
    }
    @Test func failureIsReportedAndLaterSaveCanRecover() async throws {
        let root = URL.temporaryDirectory.appending(path: "MacKey-failed-write-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let parent = root.appending(path: "blocked")
        try Data("preserve me".utf8).write(to: parent)
        let url = parent.appending(path: "state.json")
        let writer = StatePersistence(url: url)
        var errors: [String] = []
        writer.onError = { errors.append($0) }
        writer.enqueue(SavedState())
        let failed = await writer.flush()
        #expect(failed != nil && errors.count == 1)
        #expect(try String(contentsOf: parent, encoding: .utf8) == "preserve me")
        try FileManager.default.removeItem(at: parent)
        var newest = SavedState(); newest.preferences.fontSize = 48
        writer.enqueue(newest)
        let recovered = await writer.flush()
        #expect(recovered == nil && writer.lastError == nil)
        #expect(try JSONDecoder().decode(SavedState.self, from: Data(contentsOf: url)).preferences.fontSize == 48)
    }
}

@Suite("Adaptive combinations and timed lessons") struct PracticeTests {
    let start = Date(timeIntervalSince1970: 1000)

    @Test(arguments: ErrorPolicy.allCases)
    func combinationsAttributeErrorsToSecondExpectedSymbol(policy: ErrorPolicy) {
        var engine = TypingEngine(text: "аб вг", policy: policy)
        engine.type("а", at: start)
        engine.type("х", at: start.addingTimeInterval(0.25))
        if policy == .correction { engine.type("б", at: start.addingTimeInterval(0.3)); engine.backspace() }
        if policy != .flow { engine.type("б", at: start.addingTimeInterval(0.5)) }
        engine.type(" ", at: start.addingTimeInterval(0.75))
        engine.type("в", at: start.addingTimeInterval(1))
        engine.pause(at: start.addingTimeInterval(1.25))
        engine.resume(at: start.addingTimeInterval(20.25))
        engine.type("г", at: start.addingTimeInterval(20.5))
        #expect(engine.combinationPerformance["аб"]?.attempts == (policy == .flow ? 1 : 2))
        #expect(engine.combinationPerformance["аб"]?.errors == 1)
        #expect(engine.combinationPerformance["аб"]?.timingSamples == (policy == .flow ? 0 : 1))
        #expect(engine.combinationPerformance["вг"]?.averageSeconds == 0.5)
        #expect(Set(engine.combinationPerformance.keys) == Set(["аб", "вг"]))
    }

    @Test func correctingWithBackspaceDoesNotAttributeStaleTiming() {
        var engine = TypingEngine(text: "abc")
        engine.type("a", at: start); engine.type("b", at: start.addingTimeInterval(1))
        engine.backspace()
        engine.type("b", at: start.addingTimeInterval(2)); engine.type("c", at: start.addingTimeInterval(3))
        #expect(engine.correctCount == 3)
        #expect(engine.combinationPerformance["ab"]?.attempts == 2)
        #expect(engine.combinationPerformance["ab"]?.timingSamples == 1)
        #expect(engine.combinationPerformance["bc"]?.averageSeconds == 1)
    }

    @Test(arguments: [PracticeDuration.five, .ten, .fifteen])
    func timedLessonCountsOnlyUnpausedTimeAndFreezesAtDeadline(duration: PracticeDuration) throws {
        let limit = try #require(duration.seconds)
        var engine = TypingEngine(text: "ab", durationLimit: limit)
        let finishedBeforeStart = engine.finishIfTimeExpired(at: start)
        #expect(!finishedBeforeStart)
        engine.type("a", at: start)
        engine.appendLesson(" cd ")
        #expect(String(engine.characters) == "ab cd")
        engine.pause(at: start.addingTimeInterval(10))
        let finishedWhilePaused = engine.finishIfTimeExpired(at: start.addingTimeInterval(limit + 20))
        #expect(!finishedWhilePaused)
        engine.resume(at: start.addingTimeInterval(40))
        let deadline = start.addingTimeInterval(limit + 30)
        let finishedBeforeDeadline = engine.finishIfTimeExpired(at: deadline.addingTimeInterval(-1))
        #expect(!finishedBeforeDeadline)
        let finishedAfterDeadline = engine.finishIfTimeExpired(at: deadline.addingTimeInterval(20))
        #expect(finishedAfterDeadline)
        #expect(engine.isComplete && engine.expected == nil)
        #expect(engine.finishedAt == deadline)
        #expect(engine.elapsed(at: deadline.addingTimeInterval(30)) == limit)
        #expect(engine.correctCount == 1 && engine.attempts == 1)
        let acceptedAfterDeadline = engine.type("b", at: deadline.addingTimeInterval(40))
        #expect(!acceptedAfterDeadline)
        #expect(engine.progress(at: deadline) == 1)
    }

    @Test func deadlineRejectsLateInputAndFinishesEvenDuringCorrection() {
        var engine = TypingEngine(text: "abc", policy: .correction, durationLimit: 5)
        engine.type("x", at: start)
        #expect(engine.pendingMistake != nil)
        let acceptedAtDeadline = engine.type("a", at: start.addingTimeInterval(5))
        #expect(!acceptedAtDeadline)
        #expect(engine.isComplete && engine.pendingMistake == nil && engine.attempts == 1)
    }

    @Test func modifierMismatchCountsAsErrorDespiteMatchingCharacter() {
        var engine = TypingEngine(text: "А")
        let acceptedWrongModifier = engine.type("А", at: start, modifierMatch: false)
        #expect(!acceptedWrongModifier)
        #expect(engine.cursor == 0 && engine.errors == 1)
        let acceptedRightModifier = engine.type("А", at: start.addingTimeInterval(1), modifierMatch: true)
        #expect(acceptedRightModifier)
        #expect(engine.isComplete)
    }

    @Test func weightedPairsArePracticedAndRemainInExistingAlphabet() {
        var p = Preferences(); p.practiceFocus = .pairs; p.wordCount = 100
        var defaultRng = SeededRandom(), weightedRng = SeededRandom()
        let weak = CombinationPerformance(attempts: 20, errors: 12, timingSamples: 8, totalSeconds: 16)
        let baseline = LessonGenerator.generate(preferences: p, level: 1, weaknesses: [:],
            combinations: ["он": .init()], using: &defaultRng)
        let trained = LessonGenerator.generate(preferences: p, level: 1, weaknesses: [:],
            combinations: ["он": weak], supported: KeyboardLayout.russianMac.supported, using: &weightedRng)
        #expect(trained.split(separator: " ").filter { $0 == "он" }.count > baseline.split(separator: " ").filter { $0 == "он" }.count)
        #expect(trained.split(separator: " ").allSatisfy { $0.count == 2 && $0.allSatisfy { p.language.letters(level: 1).contains($0) } })
    }

    @Test func shiftAndOptionDrillsUseOnlyTypeableModifierOutputs() {
        var layout = KeyboardLayout.english
        layout.glyphs[0] = KeyGlyph("a", "A", option: "å", optionShift: "Å")
        layout.glyphs[1] = KeyGlyph("s", "S", option: "\u{0308}", optionShift: "ab")
        for focus in [PracticeFocus.shift, .option] {
            var p = Preferences(); p.practiceFocus = focus
            var rng = SeededRandom()
            let text = LessonGenerator.generateModifierDrill(preferences: p, layout: layout, weaknesses: [:], using: &rng)
            #expect(!text.isEmpty)
            for character in text where character != " " {
                let hint = layout.hint(for: character)!
                #expect(layout.character(code: hint.code, shift: hint.shift, caps: false, option: hint.option) == character)
                #expect(focus == .shift ? hint.shift && !hint.option : hint.option)
            }
        }
        #expect(LessonGenerator.modifierCharacters(for: .option, layout: KeyboardLayout.english).isEmpty)
        #expect(Set(LessonGenerator.modifierCharacters(for: .option, layout: layout)) == Set<Character>(["Å", "å"]))
    }

    @Test func legacyStateDecodesWithoutNewFieldsAndNewStatisticsRoundTrip() throws {
        var p = Preferences()
        var engine = TypingEngine(text: "аб"); engine.type("а", at: start); engine.type("б", at: start.addingTimeInterval(0.5))
        var state = SavedState()
        state.history = [SessionRecord(date: start.addingTimeInterval(0.5), preferences: p, level: 1, engine: engine)]
        var legacy = try JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) as! [String: Any]
        var legacyHistory = legacy["history"] as! [[String: Any]]
        legacyHistory[0].removeValue(forKey: "combinations")
        legacy["history"] = legacyHistory
        let restored = try JSONDecoder().decode(SavedState.self, from: JSONSerialization.data(withJSONObject: legacy))
        #expect(restored.version == 1 && restored.history.count == 1)
        #expect(restored.preferences.focus == .adaptive && restored.preferences.exerciseDuration == .words)
        #expect(restored.history[0].combinations == nil && restored.history[0].keys == state.history[0].keys)
        p.practiceFocus = .pairs; p.practiceDuration = .five; state.preferences = p
        state.history = [SessionRecord(date: start.addingTimeInterval(0.5), preferences: p, level: 1, engine: engine)]
        let current = try JSONDecoder().decode(SavedState.self, from: JSONEncoder().encode(state))
        #expect(current.preferences == p)
        #expect(current.history[0].focus == .pairs && current.history[0].exerciseDuration == .five)
        #expect(current.history[0].combinations == engine.combinationPerformance)
        #expect(Progression.nextLevel(current: 1, recent: [state.history[0], state.history[0]]) == 1)
    }
}

@Suite("Personal practice, numeric keypad and daily trend") struct PersonalPracticeTests {
    let start = Date(timeIntervalSince1970: 1_700_000_000)

    @Test func planTargetsOnlyMeasuredAndUnlockedKeysAndPairs() throws {
        var p = Preferences(); p.practiceFocus = .plan; p.wordCount = 12
        let plan = PracticePlan(preferences: p, level: 1, layout: .russianMac,
            weaknesses: ["о": .init(attempts: 20, errors: 5), "е": .init(attempts: 2, errors: 2), "ш": .init(attempts: 30, errors: 25)],
            combinations: ["он": .init(attempts: 10, errors: 0, timingSamples: 10, totalSeconds: 8), "ео": .init(attempts: 2, errors: 2)])
        #expect(plan.targets.map(\.text) == ["о", "он"])
        var a = SeededRandom(); var b = SeededRandom()
        let lesson = plan.lesson(preferences: p, level: 1, layout: .russianMac, using: &a)
        #expect(lesson == plan.lesson(preferences: p, level: 1, layout: .russianMac, using: &b))
        #expect(lesson.split(separator: " ").filter { $0 == "он" }.count >= 6)
        #expect(lesson.allSatisfy { $0 == " " || p.language.letters(level: 1).contains($0) })
        let slowTarget = try #require(plan.targets.last)
        var insufficient = TypingEngine(text: "он")
        insufficient.type("о", at: start); insufficient.type("н", at: start.addingTimeInterval(0.1))
        #expect(!plan.result(for: slowTarget, engine: insufficient).reached)
        var trained = TypingEngine(text: lesson)
        while let expected = trained.expected { trained.type(expected, at: start.addingTimeInterval(Double(trained.attempts) * 0.1)) }
        #expect(plan.targets.allSatisfy { plan.result(for: $0, engine: trained).reached })
    }

    @Test func numericInputUsesSelectedPhysicalSourceAndReachableDigits() throws {
        var rng = SeededRandom()
        let pad = NumericPractice.lesson(input: .keypad, layout: .russianMac, count: 12, using: &rng)
        #expect(pad.count == 48 && pad.allSatisfy(NumericPractice.digits.contains))
        for (physicalCode, digit) in NumericPractice.keypad {
            #expect(NumericPractice.hint(for: digit, input: .keypad, layout: .english)?.code == physicalCode)
            #expect(NumericPractice.character(code: physicalCode, shift: false, caps: false, option: false, input: .keypad, layout: .english) == digit)
            #expect(NumericPractice.character(code: physicalCode, shift: false, caps: false, option: false, input: .numberRow, layout: .english) == nil)
        }
        #expect(NumericPractice.character(code: 18, shift: false, caps: false, option: false, input: .keypad, layout: .english) == nil)
        var layout = KeyboardLayout.english; layout.glyphs[18] = KeyGlyph("&", "1")
        let hint = try #require(NumericPractice.hint(for: "1", input: .numberRow, layout: layout))
        #expect(hint.shift && hint.code == 18)
        #expect(NumericPractice.character(code: 18, shift: true, caps: false, option: false, input: .numberRow, layout: layout) == "1")
        var engine = TypingEngine(text: "12", durationLimit: 5); engine.type("1", at: start)
        engine.appendLesson("34", separator: "")
        #expect(String(engine.characters) == "1234")
    }

    @Test func codeSnippetsAreTypeableAndNeverExecute() {
        var rng = SeededRandom()
        let lesson = CodePractice.lesson(layout: .english, count: 12, using: &rng)
        #expect(!lesson.isEmpty && lesson.allSatisfy(KeyboardLayout.english.supported.contains))
        #expect(CodePractice.available(in: .russianMac).isEmpty)
        for layout in [KeyboardLayout.english, .colemak, .dvorak] {
            for snippet in CodePractice.available(in: layout) {
                #expect(snippet.allSatisfy { layout.hint(for: $0) != nil })
            }
        }
    }

    @Test func shortcutQuizUsesOnlyUniqueOnScreenChoices() {
        var a = SeededRandom(); var b = SeededRandom()
        var quiz = ShortcutQuiz(using: &a); let replay = ShortcutQuiz(using: &b)
        #expect(quiz.questions == replay.questions && quiz.answers == replay.answers)
        #expect(quiz.questions.count == 12)
        #expect(quiz.choose("invalid") == nil && quiz.cursor == 0)
        while !quiz.isComplete {
            let q = quiz.questions[quiz.cursor]; let options = quiz.answers[quiz.cursor]
            #expect(Set(options).count == 4 && options.contains(q.chord))
            let accepted = quiz.choose(q.chord)
            #expect(accepted == true)
        }
        #expect(quiz.correct == 12 && quiz.choose("⌘ C") == nil)
    }

    @Test func dailyTrendsUseTimeAndAttemptWeightedMeansAndMissingDays() throws {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(secondsFromGMT: 0)!
        var a = SessionRecord(date: start, preferences: Preferences(), level: 1, engine: .init(text: ""))
        a.duration = 60; a.characters = 100; a.keys = ["о": .init(attempts: 100, errors: 10)]
        var b = a; b.date = start.addingTimeInterval(60); b.duration = 120; b.characters = 60; b.keys = ["о": .init(attempts: 20, errors: 10)]
        var zero = a; zero.date = start.addingTimeInterval(-86400); zero.duration = 0.5; zero.characters = 10; zero.keys = [:]
        var old = a; old.date = start.addingTimeInterval(-86400 * 10)
        var future = a; future.date = start.addingTimeInterval(3600)
        let days = PracticeTrend.daily(history: [a,b,zero,old,future], days: 7, now: start.addingTimeInterval(120), calendar: cal)
        #expect(days.count == 7 && days[0].sessions == 0 && days[0].accuracy == nil && days[0].cpm == nil)
        #expect(days[5].sessions == 1 && days[5].accuracy == nil && days[5].cpm == nil)
        let current = try #require(days.last)
        #expect(current.sessions == 2)
        #expect(abs((current.cpm ?? 0) - 160 * 60 / 180.0) < 0.0001)
        #expect(abs((current.accuracy ?? 0) - 100 * 100 / 120.0) < 0.0001)
        #expect(PracticeTrend.daily(history: [], days: 30, now: start, calendar: cal).count == 30)
    }

    @Test func newStateRoundTripsAndOldMissingFieldsAreOptional() throws {
        var state = SavedState(); state.preferences.practiceFocus = .numeric; state.preferences.numericInput = .keypad
        state.shortcutHistory = [.init(date: start, correct: 7, questions: 12)]
        state.history = [.init(date: start, preferences: state.preferences, level: 1, engine: .init(text: "123"))]
        let reopened = try JSONDecoder().decode(SavedState.self, from: JSONEncoder().encode(state))
        #expect(reopened.preferences.numberSource == .keypad && reopened.history[0].numberSource == .keypad)
        #expect(reopened.shortcutHistory?.first?.correct == 7)
        var old = try JSONSerialization.jsonObject(with: JSONEncoder().encode(SavedState())) as! [String: Any]
        old.removeValue(forKey: "shortcutHistory")
        var preferences = old["preferences"] as! [String: Any]
        for key in ["numericInput", "practiceFocus", "practiceDuration"] { preferences.removeValue(forKey: key) }
        old["preferences"] = preferences
        let restored = try JSONDecoder().decode(SavedState.self, from: JSONSerialization.data(withJSONObject: old))
        #expect(restored.shortcutHistory == nil && restored.preferences.numberSource == .numberRow)
    }

    @MainActor @Test func upgradeBackupNeverOverwritesOriginalSnapshot() async throws {
        let folder = URL.temporaryDirectory.appendingPathComponent("MacKey-upgrade-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("state.json")
        let original = try JSONEncoder().encode(SavedState())
        try original.write(to: url)
        let writer = StatePersistence(url: url)
        var next = SavedState(); next.preferences.practiceFocus = .plan
        writer.enqueue(next); let firstError = await writer.flush(); #expect(firstError == nil)
        next.preferences.practiceFocus = .code
        writer.enqueue(next); let secondError = await writer.flush(); #expect(secondError == nil)
        let backup = folder.appendingPathComponent("state-pre-1.2.json")
        #expect(try Data(contentsOf: backup) == original)
        #expect(try JSONDecoder().decode(SavedState.self, from: Data(contentsOf: url)).preferences.focus == .code)
    }
}


@Suite("Keyboard viewport") struct KeyboardViewportTests {
    @Test func widthBoundKeepsAspect() {
        let w = KeyboardViewport.fitWidth(availableWidth: 850, availableHeight: 600, legendHeight: 30)
        #expect(w == 850)
        #expect(w * KeyboardViewport.aspectHeight + 30 <= 600)
    }
    @Test func heightBoundReservesLegend() {
        let w = KeyboardViewport.fitWidth(availableWidth: 1400, availableHeight: 290, legendHeight: 30)
        #expect(w < 1400)
        #expect(abs(w * KeyboardViewport.aspectHeight + 30 - 290) < 0.00001)
        let noLegend = KeyboardViewport.fitWidth(availableWidth: 1400, availableHeight: 290, legendHeight: 0)
        #expect(noLegend > w)
        #expect(abs(noLegend * KeyboardViewport.aspectHeight - 290) < 0.00001)
    }
    @Test func unavailableOrInvalidBoundsDoNotProduceNegativeFrames() {
        #expect(KeyboardViewport.fitWidth(availableWidth: 900, availableHeight: 25, legendHeight: 30) == 0)
        #expect(KeyboardViewport.fitWidth(availableWidth: -10, availableHeight: 400, legendHeight: 0) == 0)
        #expect(KeyboardViewport.fitWidth(availableWidth: .infinity, availableHeight: 400, legendHeight: 0) == 0)
    }
}
