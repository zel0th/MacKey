import AppKit
import SwiftUI
import Observation
#if canImport(MacKeyCore)
import MacKeyCore
#endif

enum Panel: String, Identifiable { case settings, statistics, library, help, about; var id: String { rawValue } }

@MainActor @Observable final class TrainingStore {
    var saved: SavedState
    var engine = TypingEngine(text: "")
    var panel: Panel? { didSet { if panel != nil { pause() } } }
    var paused = false
    var pressedCodes: Set<Int> = []
    var shift = false
    var capsLock = false
    var option = false
    var lastError = false
    var errorMessage: String?
    var customSelection: UUID?
    var shortcutQuiz = ShortcutQuiz()
    var currentPlan: PracticePlan?
    var nextPlan: PracticePlan?
    var promotion: String?
    let layouts: [KeyboardLayout]
    private let storageURL: URL
    private let persistence: StatePersistence
    private var canSave = true
    private var recorded = false
    private var sessionPreferences = Preferences()
    private var sessionLevel = 1
    private var sessionWeaknesses: [String: KeyPerformance] = [:]
    private var sessionCombinations: [String: CombinationPerformance] = [:]
    var preferences: Preferences { saved.preferences }
    var stateWritable: Bool { canSave }
    var layout: KeyboardLayout {
        var selected = layouts.first { $0.id == preferences.layoutID }
            ?? KeyboardLayout.preferred(for: preferences.language, among: layouts)
        if preferences.shape == .ansi { selected.glyphs.removeValue(forKey: 10) }
        return selected
    }
    var progressKey: String { "\(preferences.language.rawValue)|\(preferences.layoutID)" }
    var level: Int { preferences.mode == .expert ? 6 : preferences.mode == .automatic ? saved.levels[progressKey, default: 1] : preferences.manualLevel }
    var history: [SessionRecord] { saved.history.filter { $0.language == preferences.language && $0.layoutID == preferences.layoutID } }
    var availableLayouts: [KeyboardLayout] {
        let matching = layouts.filter { $0.language == preferences.language.rawValue }
        return matching.isEmpty ? layouts : matching
    }
    private func recentHistory(excludingSpecialText: Bool = false) -> [SessionRecord] {
        let language = preferences.language, layoutID = preferences.layoutID
        return Array(saved.history.reversed().lazy.filter { session in
            session.language == language && session.layoutID == layoutID &&
            (!excludingSpecialText || (session.focus != .numeric && session.focus != .code))
        }.prefix(30))
    }
    var weaknesses: [String: KeyPerformance] {
        var result: [String: KeyPerformance] = [:]
        for session in recentHistory() {
            for (key, stats) in session.keys {
                result[key, default: KeyPerformance()].attempts += stats.attempts
                result[key, default: KeyPerformance()].errors += stats.errors
            }
        }
        return result
    }
    var combinationWeaknesses: [String: CombinationPerformance] {
        var result: [String: CombinationPerformance] = [:]
        for session in recentHistory() {
            for (pair, stats) in session.combinations ?? [:] {
                result[pair, default: CombinationPerformance()].merge(stats)
            }
        }
        return result
    }
    var isShortcutDrill: Bool { preferences.mode != .custom && preferences.focus == .shortcuts }
    var isNumericDrill: Bool { preferences.mode != .custom && preferences.focus == .numeric }
    var isKeypadDrill: Bool { isNumericDrill && preferences.numberSource == .keypad }
    var recommendation: PracticePlan {
        var keys: [String: KeyPerformance] = [:]
        var pairs: [String: CombinationPerformance] = [:]
        for session in recentHistory(excludingSpecialText: true) {
            for (key, stats) in session.keys {
                keys[key, default: .init()].attempts += stats.attempts
                keys[key, default: .init()].errors += stats.errors
            }
            for (pair, stats) in session.combinations ?? [:] { pairs[pair, default: .init()].merge(stats) }
        }
        return PracticePlan(preferences: preferences, level: level, layout: layout, weaknesses: keys, combinations: pairs)
    }
    func startRecommendedDrill() { update { $0.practiceFocus = .plan; if $0.mode == .custom { $0.mode = .automatic } } }
    func chooseShortcut(_ chord: String) {
        guard isShortcutDrill, panel == nil, !paused, !shortcutQuiz.isComplete else { return }
        guard shortcutQuiz.choose(chord) != nil else { return }
        if shortcutQuiz.isComplete {
            var records = saved.shortcutHistory ?? []
            records.append(ShortcutPracticeRecord(date: Date(), correct: shortcutQuiz.correct, questions: shortcutQuiz.questions.count))
            saved.shortcutHistory = records
            persist()
        }
    }
    var timerRunning: Bool {
        engine.durationLimit != nil && engine.startedAt != nil && !paused && !engine.isComplete
    }
    private func generatedLesson() -> String {
        let focus = preferences.focus
        if focus == .plan {
            return (currentPlan ?? recommendation).lesson(preferences: preferences, level: level, layout: layout)
        }
        var rng = SystemRandomNumberGenerator()
        if focus == .numeric { return NumericPractice.lesson(input: preferences.numberSource, layout: layout, count: preferences.wordCount, using: &rng) }
        if focus == .code { return CodePractice.lesson(layout: layout, count: preferences.wordCount, using: &rng) }
        if focus == .shortcuts { return "" }
        if focus == .shift || focus == .option {
            return LessonGenerator.generateModifierDrill(preferences: preferences, layout: layout, weaknesses: sessionWeaknesses)
        }
        return LessonGenerator.generate(preferences: preferences, level: level, weaknesses: sessionWeaknesses,
                                        combinations: sessionCombinations, supported: layout.supported)
    }
    var hint: (code: Int, shift: Bool, option: Bool)? {
        engine.expected.flatMap { character in
            if isNumericDrill { return NumericPractice.hint(for: character, input: preferences.numberSource, layout: layout) }
            return layout.hint(for: character)
        }
    }
    var activeFinger: Finger? { hint.flatMap { hint in KeyboardGeometry.keys(shape: preferences.shape).first { $0.code == hint.code }?.finger } }
    var hintsEnabled: Bool { preferences.mode != .expert && !engine.isComplete }
    init() {
        layouts = LayoutCatalog.load()
        let base: URL
        if let override = ProcessInfo.processInfo.environment["MACKEY_DATA_DIR"] { base = URL(fileURLWithPath: override, isDirectory: true) }
        else { base = URL.applicationSupportDirectory.appending(path: "MacKey", directoryHint: .isDirectory) }
        storageURL = base.appending(path: "state.json")
        persistence = StatePersistence(url: storageURL)
        saved = SavedState()
        do {
            if FileManager.default.fileExists(atPath: storageURL.path) {
                let loaded = try JSONDecoder().decode(SavedState.self, from: Data(contentsOf: storageURL))
                guard loaded.version == 1 else { throw CocoaError(.fileReadCorruptFile) }
                saved = loaded
                saved.preferences.manualLevel = min(6, max(1, saved.preferences.manualLevel))
                saved.preferences.wordCount = min(100, max(5, saved.preferences.wordCount))
                saved.preferences.fontSize = min(48, max(22, saved.preferences.fontSize))
                saved.levels = saved.levels.mapValues { min(6, max(1, $0)) }
            }
        } catch { canSave = false; errorMessage = "Не удалось прочитать сохранённые данные. Исходный файл сохранён без изменений: \(storageURL.path). \(error.localizedDescription)" }
        if !layouts.contains(where: { $0.id == preferences.layoutID }) {
            saved.preferences.layoutID = KeyboardLayout.preferred(for: preferences.language, among: layouts).id
        }
        if saved.preferences.mode == .custom { saved.preferences.mode = .automatic }
        persistence.onError = { [weak self] error in self?.errorMessage = "Не удалось сохранить прогресс: \(error)" }
        restart()
    }
    func persist() {
        guard canSave else { return }
        persistence.enqueue(saved)
    }
    func flushPersistence() async -> String? { await persistence.flush() }
    func update(_ change: (inout Preferences) -> Void, restartLesson: Bool = true) {
        let oldLanguage = preferences.language
        change(&saved.preferences)
        if preferences.language != oldLanguage {
            saved.preferences.layoutID = KeyboardLayout.preferred(for: preferences.language, among: layouts).id
        }
        if restartLesson { restart() }
        persist()
    }
    func restart() {
        if preferences.mode == .custom {
            if let selected = saved.customTexts.first(where: { $0.id == customSelection }) {
                let validation = TextValidation(text: selected.text, supported: layout.supported)
                if !validation.canStart {
                    errorMessage = "Текст «\(selected.title)» сохранён в библиотеке, но его нельзя набрать в раскладке «\(layout.name)» на клавиатуре \(preferences.shape.rawValue). Начат обычный урок."
                    saved.preferences.mode = .automatic; customSelection = nil
                    persist()
                }
            } else {
                saved.preferences.mode = .automatic; customSelection = nil
            }
        }
        if preferences.mode != .custom && (preferences.focus == .shift || preferences.focus == .option),
           LessonGenerator.modifierCharacters(for: preferences.focus, layout: layout).isEmpty {
            errorMessage = "В раскладке «\(layout.name)» нет доступных символов для этой тренировки. Выберите другую раскладку. Начат обычный урок."
            saved.preferences.practiceFocus = nil
            persist()
        }
        if preferences.mode != .custom && preferences.focus == .code && CodePractice.available(in: layout).isEmpty {
            errorMessage = "В этой раскладке нет всех символов для примеров кода. Выберите латинскую раскладку, затем упражнение «Программный код». Начат обычный урок."
            saved.preferences.practiceFocus = nil
            persist()
        }
        if preferences.mode != .custom && preferences.focus == .numeric && preferences.numberSource == .numberRow,
           NumericPractice.digits.allSatisfy({ NumericPractice.hint(for: $0, input: .numberRow, layout: layout) == nil }) {
            errorMessage = "Цифры недоступны на верхнем ряду этой раскладки. Выберите другую раскладку или физический цифровой блок."
            saved.preferences.practiceFocus = nil
            persist()
        }
        sessionPreferences = preferences; sessionLevel = level
        nextPlan = recommendation
        currentPlan = preferences.mode != .custom && preferences.focus == .plan ? nextPlan : nil
        shortcutQuiz = ShortcutQuiz()
        sessionWeaknesses = weaknesses; sessionCombinations = combinationWeaknesses
        let text: String
        if preferences.mode == .custom, let selected = saved.customTexts.first(where: { $0.id == customSelection }) {
            text = selected.text
        } else {
            text = generatedLesson()
        }
        engine = TypingEngine(text: text, policy: preferences.errorPolicy,
                              durationLimit: preferences.mode == .custom || isShortcutDrill ? nil : preferences.exerciseDuration.seconds)
        recorded = false; lastError = false; paused = false; pressedCodes = []; promotion = nil
    }
    func tick(at date: Date = Date()) {
        if engine.finishIfTimeExpired(at: date) { finish() }
    }
    func pause() {
        let date = Date()
        tick(at: date)
        engine.pause(at: date); paused = true; pressedCodes = []
    }
    func resume() { engine.resume(at: Date()); paused = false }
    func togglePause() { paused ? resume() : pause() }
    func receive(code: Int, shift: Bool, caps: Bool, option: Bool) {
        guard panel == nil, !isShortcutDrill else { return }
        pressedCodes.insert(code)
        if code == 53 { togglePause(); return }
        if code == 36 || code == 76 { restart(); return }
        guard !paused else { return }
        let date = Date()
        tick(at: date)
        if code == 51 { engine.backspace(); lastError = false; return }
        let entered: Character?
        if isNumericDrill { entered = NumericPractice.character(code: code, shift: shift, caps: caps, option: option, input: preferences.numberSource, layout: layout) }
        else { entered = layout.character(code: code, shift: shift, caps: caps, option: option) }
        guard let character = entered, !engine.isComplete else { return }
        // Keep enough text ahead of the cursor in timed mode.
        if engine.durationLimit != nil && engine.characters.count - engine.cursor < 12 {
            engine.appendLesson(generatedLesson(), separator: isNumericDrill ? "" : " ")
        }
        let hadPending = engine.pendingMistake != nil
        let requireModifier = sessionPreferences.mode != .custom &&
            (sessionPreferences.focus == .shift || sessionPreferences.focus == .option)
        let modifierMatch: Bool
        if requireModifier, engine.expected != " ", let hint {
            modifierMatch = shift == hint.shift && option == hint.option
        } else { modifierMatch = true }
        lastError = !engine.type(character, at: date, modifierMatch: modifierMatch)
        if lastError && preferences.sound && !hadPending { NSSound(named: "Tink")?.play() }
        if engine.isComplete { finish() }
    }
    private func finish() {
        guard !recorded else { return }
        recorded = true
        saved.history.append(SessionRecord(date: engine.finishedAt ?? Date(), preferences: sessionPreferences, level: sessionLevel, engine: engine))
        if sessionPreferences.mode == .automatic && sessionPreferences.focus == .adaptive {
            let next = Progression.nextLevel(current: level, recent: history)
            if next != level {
                promotion = next > level ? "Отлично! Следующий урок — \(next)." : "Закрепим знакомые буквы в уроке \(next)."
                saved.levels[progressKey] = next
            }
        }
        nextPlan = recommendation
        persist()
    }
    func addText(title: String, text: String) {
        let validation = TextValidation(text: text, supported: layout.supported)
        guard validateCustomText(validation) else { return }
        let item = CustomText(title: title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Мой текст" : title, text: validation.normalized)
        saved.customTexts.append(item); selectText(item)
    }
    func selectText(_ item: CustomText) {
        guard validateCustomText(TextValidation(text: item.text, supported: layout.supported)) else { return }
        customSelection = item.id; saved.preferences.mode = .custom
        panel = nil; persist(); restart()
    }
    private func validateCustomText(_ validation: TextValidation) -> Bool {
        guard validation.canStart else {
            errorMessage = validation.isTooLong ? "Разделите текст на фрагменты до 50 000 символов."
                : validation.normalized.isEmpty ? "Добавьте текст для тренировки."
                : "Этот текст нельзя набрать в раскладке «\(layout.name)». Выберите подходящую раскладку в настройках."
            return false
        }
        return true
    }
    func exportHistory() {
        let panel = NSSavePanel(); panel.allowedContentTypes = [.commaSeparatedText]; panel.nameFieldStringValue = "MacKey-statistics.csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let rows = ["date,language,layout,mode,level,cpm,accuracy,errors,characters,seconds,focus,target_minutes,numeric_input"] + saved.history.map { s in
            [s.date.ISO8601Format(), s.language.rawValue, s.layoutID, s.mode.rawValue, String(s.level), String(format: "%.2f", s.cpm), String(format: "%.2f", s.accuracy), String(s.errors), String(s.characters), String(format: "%.2f", s.duration), s.focus.rawValue, String(s.exerciseDuration.rawValue), s.focus == .numeric ? s.numberSource.rawValue : ""].map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }.joined(separator: ",")
        }
        do { try rows.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8) }
        catch { errorMessage = "Не удалось экспортировать статистику: \(error.localizedDescription)" }
    }
}
