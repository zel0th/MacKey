import Foundation

@main struct StoreCheck {
    @MainActor static func main() async throws {
        let base = URL.temporaryDirectory.appending(path: "MacKey-store-check-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        setenv("MACKEY_DATA_DIR", base.path, 1)
        let store = TrainingStore()
        precondition(store.preferences.layoutID == KeyboardLayout.russianMacSystemID)
        store.update { $0.language = .en }
        precondition(store.layout.language == "en")
        store.update { $0.language = .ru }
        precondition(store.preferences.layoutID == KeyboardLayout.russianMacSystemID)
        store.update { $0.layoutID = KeyboardLayout.russian.id }
        let pcSaveError = await store.flushPersistence(); precondition(pcSaveError == nil)
        precondition(TrainingStore().preferences.layoutID == KeyboardLayout.russian.id)
        store.update { $0.layoutID = "missing.layout" }
        let missingSaveError = await store.flushPersistence(); precondition(missingSaveError == nil)
        precondition(TrainingStore().preferences.layoutID == KeyboardLayout.russianMacSystemID)
        let native = store.layouts.first { $0.id == KeyboardLayout.russianMacSystemID }!
        for (code, glyph) in KeyboardLayout.russianMac.glyphs {
            precondition(native.glyphs[code]?.base == glyph.base && native.glyphs[code]?.shifted == glyph.shifted)
        }
        store.update { $0.language = .en; $0.shape = .iso }
        store.addText(title: "English", text: "hello world")
        let englishID = store.customSelection
        store.update { $0.layoutID = KeyboardLayout.colemak.id }
        precondition(store.preferences.mode == .custom && String(store.engine.characters) == "hello world")
        store.update { $0.language = .ru }
        precondition(store.preferences.mode == .automatic && store.customSelection == nil)
        precondition(store.saved.customTexts.contains { $0.id == englishID })
        precondition(store.engine.characters.allSatisfy(store.layout.supported.contains))
        precondition(store.errorMessage != nil)
        store.update { $0.language = .en; $0.layoutID = KeyboardLayout.english.id; $0.shape = .iso }
        store.addText(title: "ISO", text: "§")
        precondition(store.preferences.mode == .custom)
        store.update { $0.shape = .ansi }
        precondition(store.preferences.mode == .automatic)
        precondition(store.engine.characters.allSatisfy(store.layout.supported.contains))
        let savedCount = store.saved.customTexts.count
        store.addText(title: "Unsupported", text: "🙂")
        store.addText(title: "Oversized", text: String(repeating: "a", count: 50_001))
        precondition(store.saved.customTexts.count == savedCount)
        store.selectText(store.saved.customTexts.first { $0.title == "ISO" }!)
        precondition(store.preferences.mode == .automatic)
        store.update { $0.language = .ru; $0.sound = false }
        store.addText(title: "Compatible", text: "она")
        store.update { $0.layoutID = KeyboardLayout.russian.id }
        precondition(store.preferences.mode == .custom && String(store.engine.characters) == "она")
        let historyCount = store.saved.history.count
        while let hint = store.hint { store.receive(code: hint.code, shift: hint.shift, caps: false, option: hint.option) }
        precondition(store.engine.isComplete && store.saved.history.count == historyCount + 1)
        let finalSaveError = await store.flushPersistence(); precondition(finalSaveError == nil)
        let restored = TrainingStore()
        precondition(restored.saved.history.count == historyCount + 1)
        precondition(restored.saved.customTexts.count == savedCount + 1)
        // The report uses the same last 30 lessons as practice, filtered by
        // language and layout before taking the suffix. Never discard rare keys.
        var sample = restored.saved.history.last!
        sample.keys = ["а": KeyPerformance(attempts: 1, errors: 1)]
        sample.combinations = ["он": .init(attempts: 1, errors: 1)]
        restored.saved.history = Array(repeating: sample, count: 29)
        sample.keys = ["а": KeyPerformance(attempts: 8, errors: 2), "я": KeyPerformance(attempts: 1)]
        sample.combinations = ["он": .init(attempts: 8, errors: 2, timingSamples: 6, totalSeconds: 3)]
        restored.saved.history.append(sample)
        sample.keys = ["а": KeyPerformance(attempts: 100)]
        sample.combinations = ["он": .init(attempts: 100)]
        restored.saved.history.insert(sample, at: 0)
        sample.layoutID = KeyboardLayout.russianMacSystemID
        restored.saved.history.append(sample)
        sample.layoutID = restored.preferences.layoutID
        sample.language = .en
        restored.saved.history.append(sample)
        let totals = restored.weaknesses
        precondition(totals["а"] == KeyPerformance(attempts: 37, errors: 31))
        precondition(totals["я"] == KeyPerformance(attempts: 1))
        let report = KeyStatistic.ordered(totals)
        precondition(report.map(\.symbol) == ["а", "я"] && !report[1].hasEnoughData)
        precondition(restored.weaknesses == totals)
        precondition(restored.combinationWeaknesses["он"] == CombinationPerformance(attempts: 37, errors: 31, timingSamples: 6, totalSeconds: 3))

        restored.update { $0.language = .en; $0.mode = .manual; $0.sound = false }
        restored.update { $0.layoutID = KeyboardLayout.english.id; $0.practiceFocus = .option }
        precondition(restored.preferences.focus == .adaptive && restored.errorMessage != nil)
        restored.update { $0.practiceFocus = .shift }
        // A capital produced using Caps Lock is not a Shift exercise success.
        restored.engine = TypingEngine(text: "A")
        restored.receive(code: 0, shift: false, caps: true, option: false)
        precondition(restored.engine.errors == 1 && restored.engine.cursor == 0)
        restored.receive(code: 0, shift: true, caps: false, option: false)
        precondition(restored.engine.isComplete && restored.engine.correctCount == 1)
        restored.update { $0.practiceFocus = .pairs; $0.practiceDuration = .five }
        let timedCount = restored.saved.history.count
        let started = Date(timeIntervalSince1970: 1_000)
        restored.engine.type(restored.engine.expected!, at: started)
        precondition(restored.timerRunning)
        restored.tick(at: started.addingTimeInterval(300))
        restored.tick(at: started.addingTimeInterval(301))
        precondition(restored.engine.isComplete && !restored.timerRunning)
        precondition(restored.saved.history.count == timedCount + 1)
        precondition(restored.saved.history.last?.duration == 300)
        precondition(restored.saved.history.last?.exerciseDuration == .five)
        restored.update { $0.practiceFocus = .numeric; $0.practiceDuration = .words; $0.numericInput = .keypad }
        precondition(restored.isKeypadDrill)
        restored.engine = TypingEngine(text: "12")
        let numericCount = restored.saved.history.count
        restored.receive(code: 18, shift: false, caps: false, option: false)
        precondition(restored.engine.cursor == 0)
        restored.receive(code: 83, shift: false, caps: false, option: false)
        restored.receive(code: 84, shift: false, caps: false, option: false)
        precondition(restored.engine.isComplete && restored.saved.history.count == numericCount + 1)
        precondition(restored.saved.history.last?.numberSource == .keypad)
        restored.update { $0.practiceFocus = .code }
        precondition(restored.preferences.focus == .code && restored.engine.characters.allSatisfy(restored.layout.supported.contains))
        restored.update { $0.practiceFocus = .shortcuts }
        precondition(restored.isShortcutDrill && !restored.timerRunning)
        let ordinaryCount = restored.saved.history.count
        let shortcutCount = restored.saved.shortcutHistory?.count ?? 0
        restored.receive(code: 83, shift: false, caps: false, option: false)
        precondition(restored.shortcutQuiz.cursor == 0)
        while !restored.shortcutQuiz.isComplete {
            restored.chooseShortcut(restored.shortcutQuiz.questions[restored.shortcutQuiz.cursor].chord)
        }
        precondition(restored.saved.history.count == ordinaryCount && restored.saved.shortcutHistory?.count == shortcutCount + 1)
        precondition(restored.saved.shortcutHistory?.last?.correct == 12)
        restored.startRecommendedDrill()
        precondition(restored.preferences.focus == .plan && restored.currentPlan != nil)
        restored.addText(title: "Untimed own text", text: "hello")
        precondition(restored.engine.durationLimit == nil)
        let timedSaveError = await restored.flushPersistence(); precondition(timedSaveError == nil)
        precondition(TrainingStore().saved.shortcutHistory?.last?.correct == 12)
        precondition(FileManager.default.fileExists(atPath: base.appending(path: "state-pre-1.2.json").path))
        let state = base.appending(path: "state.json")
        try Data("invalid data".utf8).write(to: state)
        let corrupt = TrainingStore(); corrupt.persist(); _ = await corrupt.flushPersistence()
        precondition(corrupt.errorMessage != nil)
        let preserved = try String(contentsOf: state, encoding: .utf8)
        precondition(preserved == "invalid data")
        print("Verified defaults, language/layout/shape changes, valid and invalid custom texts, completed lesson persistence, reload and corrupt-file preservation")
    }
}
