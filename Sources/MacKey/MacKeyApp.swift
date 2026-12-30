import SwiftUI
import AppKit
#if canImport(MacKeyCore)
import MacKeyCore
#endif

@main
struct MacKeyApp: App {
    @NSApplicationDelegateAdaptor(MacKeyAppDelegate.self) private var appDelegate
    @ViewState<TrainingStore> private var store = TrainingStore()
    var body: some Scene {
        Window("MacKey", id: "main") {
            MainView(store: store)
                .onAppear { appDelegate.store = store }
                .preferredColorScheme(store.preferences.appearance == .system ? nil : store.preferences.appearance == .dark ? .dark : .light)
        }
        .defaultSize(width: 1220, height: 880)
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("О программе MacKey") { store.panel = .about }
            }
            CommandGroup(replacing: .newItem) {}
            CommandGroup(replacing: .appSettings) { Button("Настройки…") { store.panel = .settings }.keyboardShortcut(",") }
            CommandMenu("Тренировка") {
                Button("Новый урок") { store.restart() }.keyboardShortcut("r")
                Button(store.paused ? "Продолжить" : "Пауза") { store.togglePause() }.keyboardShortcut("p")
                Divider()
                Button("Мои тексты…") { store.panel = .library }.keyboardShortcut("o")
                Button("Статистика…") { store.panel = .statistics }.keyboardShortcut("s", modifiers: [.command, .shift])
                Button("Персональный план") { store.startRecommendedDrill() }.keyboardShortcut("l", modifiers: [.command, .shift])
                Button("Сохранить прогресс сейчас") { store.persist() }.disabled(!store.stateWritable)
                Button("Во весь экран") { NSApp.keyWindow?.toggleFullScreen(nil) }.keyboardShortcut("f", modifiers: [.control, .command])
            }
            CommandGroup(replacing: .help) {
                Button("Как заниматься в MacKey") { store.panel = .help }
                Button("Проверить обновления на GitHub…") {
                    if let url = URL(string: "https://github.com/zel0th/MacKey/releases") { NSWorkspace.shared.open(url) }
                }
            }
        }
    }
}
@MainActor final class MacKeyAppDelegate: NSObject, NSApplicationDelegate {
    weak var store: TrainingStore?
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let store else { return .terminateNow }
        Task { @MainActor in
            let error = await store.flushPersistence()
            if let error {
                let alert = NSAlert()
                alert.messageText = "Не удалось сохранить прогресс"
                alert.informativeText = "\(error)\nМожно остаться в приложении и повторить сохранение."
                alert.addButton(withTitle: "Остаться")
                alert.addButton(withTitle: "Выйти без сохранения")
                sender.reply(toApplicationShouldTerminate: alert.runModal() == .alertSecondButtonReturn)
            } else { sender.reply(toApplicationShouldTerminate: true) }
        }
        return .terminateLater
    }
}
struct MainView: View {
    @Bindable var store: TrainingStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var scenePhase
    @State private var showPlanDetails = false
    var body: some View {
        ZStack {
            MacKeyWindowBackdrop()
            VStack(spacing: 0) {
                header
                // The center receives only the height left after the fixed
                // header and footer. The keyboard then fits the actual space
                // left by metrics, transcript and the compact plan row.
                if store.isShortcutDrill {
                    shortcutArea.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    trainingContent
                }
                footer
            }
            KeyboardInput(store: store).frame(width: 0, height: 0)
        }
        .tint(MacKeyTheme.accent)
        .frame(minWidth: 960, minHeight: 740)
        .sheet(item: $store.panel) { panel in
            Group {
                switch panel {
                case .settings: TrainingSettingsView(store: store)
                case .statistics: StatisticsView(store: store)
                case .library: TextLibraryView(store: store)
                case .help: HelpView { store.panel = nil }
                case .about: AboutMacKeyView { store.panel = nil }
                }
            }.preferredColorScheme(scheme).macKeyGlassSheet()
        }
        .onChange(of: scenePhase) { if scenePhase != .active { store.pause() } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in store.pause() }
        .task(id: store.timerRunning) {
            // No repeating task at all in ordinary, paused or finished lessons.
            guard store.timerRunning else { return }
            while !Task.isCancelled && store.timerRunning {
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                guard !Task.isCancelled else { return }
                store.tick()
            }
        }
        .alert("MacKey", isPresented: Binding(get: { store.errorMessage != nil }, set: { if !$0 { store.errorMessage = nil } })) {
            Button("Понятно") { store.errorMessage = nil }
        } message: { Text(store.errorMessage ?? "") }
    }
    private var showsPlan: Bool {
        store.preferences.mode != .custom && (store.preferences.focus == .adaptive || store.preferences.focus == .plan)
    }
    private var trainingContent: some View {
        VStack(spacing: 10) {
            metrics.fixedSize(horizontal: false, vertical: true)
            practiceArea.fixedSize(horizontal: false, vertical: true)
            if store.preferences.showKeyboard {
                GeometryReader { slot in
                    if store.isKeypadDrill {
                        keypadArea(availableHeight: slot.size.height)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        let legend = store.preferences.showFingerHint ? KeyboardView.legendHeight : 0
                        let width = KeyboardViewport.fitWidth(availableWidth: slot.size.width, availableHeight: slot.size.height, legendHeight: legend)
                        if width >= 240 {
                            KeyboardView(store: store)
                                .frame(width: width, height: width * KeyboardViewport.aspectHeight + legend)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else {
                            Text("Увеличьте высоту окна для отображения клавиатуры")
                                .font(.caption).foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                }
                .layoutPriority(1)
            } else {
                Spacer(minLength: 0)
            }
            if showsPlan { compactPlanArea.fixedSize(horizontal: false, vertical: true) }
        }
        .padding(.horizontal, 32).padding(.vertical, 10)
        .frame(maxWidth: 1280)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    private var header: some View {
        HStack(spacing: 18) {
            HStack(spacing: 9) { Image(systemName: "keyboard").foregroundStyle(MacKeyTheme.accent); Text("MacKey").font(.system(size: 15, weight: .semibold, design: .rounded)) }
            Spacer()
            Button { store.panel = .settings } label: {
                HStack(spacing: 8) {
                    Text(store.preferences.language.title)
                    Text("/").foregroundStyle(.tertiary)
                    Text(store.preferences.mode == .custom ? "Свой текст" : store.preferences.focus != .adaptive ? store.preferences.focus.title : store.preferences.mode == .expert ? "Эксперт" : "Урок \(store.level) из 6")
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                }.font(.system(size: 12)).foregroundStyle(.secondary)
            }.buttonStyle(.plain).help("Выбрать язык и урок")
            Spacer()
            Button { store.panel = .library } label: { Image(systemName: "text.book.closed") }.help("Мои тексты").accessibilityLabel("Мои тексты")
            Button { store.panel = .settings } label: { Image(systemName: "slider.horizontal.3") }.help("Настройки").accessibilityLabel("Настройки")
        }.buttonStyle(.plain).padding(.horizontal, 28).padding(.top, 15).padding(.bottom, 14)
        .macKeyGlassChrome()
    }
    @ViewBuilder private var metrics: some View {
        // CPM is stable before the lesson starts, during pause and after
        // completion. Don't keep an idle timeline running in those states.
        if store.engine.startedAt != nil && !store.paused && !store.engine.isComplete {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                metricsRow(at: context.date)
            }
        } else {
            metricsRow(at: .now)
        }
    }
    private func metricsRow(at date: Date) -> some View {
        HStack(spacing: 36) {
            MetricView(symbol: "wind", value: String(Int(store.engine.cpm(at: date) / (store.preferences.wordsPerMinute ? 5 : 1))), label: store.preferences.wordsPerMinute ? "слов / мин" : "символов / мин")
            MetricView(symbol: "scope", value: String(format: "%.0f", store.engine.accuracy), suffix: "%", label: "точность")
            MetricView(symbol: "delete.left", value: String(store.engine.errors), label: "ошибок")
        }.frame(maxWidth: .infinity)
    }
    private var practiceArea: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                HStack(spacing: 7) {
                    Circle().fill(store.engine.isComplete ? Color.green : MacKeyTheme.accent).frame(width: 5, height: 5)
                    Text(store.engine.isComplete ? "Урок завершён" : store.paused ? "Пауза" : store.engine.startedAt == nil ? "Начните печатать" : "Сохраняйте спокойный ритм")
                }
                Spacer()
                Text(store.preferences.mode == .custom ? "Свой текст" : store.preferences.focus != .adaptive ? store.preferences.focus.title : store.preferences.mode == .expert ? "Без подсказок" : store.preferences.language.letters(level: store.level).map(String.init).joined(separator: "  "))
                    .lineLimit(1).truncationMode(.tail)
            }.font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
            ZStack {
                TranscriptView(engine: store.engine, fontSize: Double(store.preferences.fontSize))
                    .opacity(store.paused && !store.engine.isComplete ? 0.16 : 1)
                if store.paused && !store.engine.isComplete {
                    Button { store.resume() } label: { Label("Продолжить тренировку", systemImage: "play.fill").padding(.horizontal, 8).padding(.vertical, 4) }.buttonStyle(.borderedProminent).controlSize(.large)
                }
            }.frame(height: TranscriptView.height(for: Double(store.preferences.fontSize)))
            if let limit = store.engine.durationLimit {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    HStack(spacing: 12) {
                        ProgressView(value: store.engine.isComplete ? 1 : store.engine.progress(at: context.date))
                            .tint(store.engine.isComplete ? .green : MacKeyTheme.accent).scaleEffect(x: 1, y: 0.5)
                        let seconds = Int(ceil(max(0, limit - store.engine.elapsed(at: context.date))))
                        Text(String(format: "%02d:%02d", seconds / 60, seconds % 60))
                            .font(.caption.monospacedDigit())
                            .accessibilityLabel("Осталось \(seconds) секунд")
                    }
                }
            } else {
                ProgressView(value: store.engine.progress).tint(store.engine.isComplete ? .green : MacKeyTheme.accent).scaleEffect(x: 1, y: 0.5)
            }
            HStack {
                if store.engine.pendingMistake != nil { Label("Нажмите Delete, чтобы исправить ошибку", systemImage: "delete.left").foregroundStyle(.red) }
                else if store.engine.isComplete { Text(store.promotion ?? "Готово. Нажмите Return для следующего урока.").foregroundStyle(.green) }
                else { Text(store.isNumericDrill ? "Источник: \(store.preferences.numberSource.title)" : store.hintDescription).foregroundStyle(.secondary) }
                Spacer()
                Text(store.engine.durationLimit == nil ? "\(store.engine.cursor) / \(store.engine.characters.count)" : "\(store.engine.correctCount) верно")
                    .monospacedDigit().foregroundStyle(.tertiary)
            }.font(.system(size: 11)).frame(height: 16)
        }
    }
    private var compactPlanArea: some View {
        let plan = store.currentPlan ?? store.nextPlan
        let title = store.currentPlan == nil ? "Следующая тренировка" : "Цели текущей тренировки"
        let summary = plan.flatMap { $0.targets.isEmpty ? nil : $0.targets.map(\.text).joined(separator: " · ") } ?? "Пока нет подтверждённых слабых символов"
        return HStack(spacing: 10) {
            Label(title, systemImage: "target")
                .font(.system(size: 12, weight: .semibold)).lineLimit(1)
            Text(summary).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button { showPlanDetails.toggle() } label: { Image(systemName: "info.circle") }
                .buttonStyle(.plain)
                .help("Подробности плана").accessibilityLabel("Подробности плана")
                .popover(isPresented: $showPlanDetails, arrowEdge: .bottom) {
                    planArea.frame(width: 530).padding(10)
                }
            if store.currentPlan == nil || store.engine.isComplete {
                Button(store.engine.isComplete ? "Следующий план" : "Начать план") { store.startRecommendedDrill() }
                    .buttonStyle(.bordered).controlSize(.small)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
    }
    private var planArea: some View {
        let plan = store.currentPlan ?? store.nextPlan
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(store.currentPlan == nil ? "Следующая тренировка" : "Цели текущей тренировки", systemImage: "target").font(.headline)
                Spacer()
                if store.currentPlan == nil || store.engine.isComplete {
                    Button(store.engine.isComplete ? "Следующий план" : "Начать план") { store.startRecommendedDrill() }
                        .buttonStyle(.bordered)
                }
            }
            if let plan, !plan.targets.isEmpty {
                Text("Цель: не менее 5 попыток и 95% точности по каждой цели; для медленных пар — средний переход менее 600 мс.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    ForEach(Array(plan.targets.enumerated()), id: \.offset) { _, target in
                        let result = plan.result(for: target, engine: store.engine)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: target.text).font(.callout.monospaced().weight(.semibold))
                            Text(String(format: "Было %.0f%%", target.measuredAccuracy) + (target.measuredLatency.map { " · \(Int(min(999999, $0 * 1000))) мс" } ?? ""))
                                .font(.caption2).foregroundStyle(.secondary)
                            if store.currentPlan != nil {
                                Text(result.reached ? "Цель достигнута" : "\(result.attempts)/5 попыток · " + (result.accuracy.map { String(format: "%.0f%%", $0) } ?? "—"))
                                    .font(.caption2).foregroundStyle(result.reached ? Color.green : Color.secondary)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(8).background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                    }
                }
            } else {
                Text("Пока нет подтверждённых слабых символов или сочетаний на этом уровне. Обычная практика соберёт данные; точность важнее скорости.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.padding(12).background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
    }
    private func keypadArea(availableHeight: Double) -> some View {
        let keyHeight = max(28, min(55, (availableHeight - 70) / 4))
        return VStack(spacing: 6) {
            Text("Физический цифровой блок · только цифры").font(.caption).foregroundStyle(.secondary)
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                ForEach([[89,91,92], [86,87,88], [83,84,85], [82]], id: \.self) { row in
                    GridRow {
                        ForEach(row, id: \.self) { code in
                            let target = store.hintsEnabled && store.preferences.showKeyHint && store.hint?.code == code
                            let pressed = store.pressedCodes.contains(code)
                            Text(String(NumericPractice.keypad[code] ?? " "))
                                .font(.system(size: min(28, keyHeight * 0.53)).monospacedDigit()).frame(width: min(72, keyHeight * 1.3), height: keyHeight)
                                .foregroundStyle(pressed && store.lastError ? Color.red : target ? MacKeyTheme.accent : Color.primary)
                                .background(.primary.opacity(pressed ? 0.13 : 0.055), in: RoundedRectangle(cornerRadius: 10))
                                .overlay { RoundedRectangle(cornerRadius: 10).stroke(target ? MacKeyTheme.accent : Color.clear, lineWidth: 2) }
                                .accessibilityLabel("\(String(NumericPractice.keypad[code] ?? " "))\(target ? ", следующая клавиша" : "")")
                        }
                    }
                }
            }
            Text("Нет цифрового блока? Выберите «Верхний ряд цифр» в настройках.").font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity)
    }
    private var shortcutArea: some View {
        let quiz = store.shortcutQuiz
        return VStack(alignment: .leading, spacing: 18) {
            Text("Сочетания клавиш macOS").font(.title2.weight(.semibold))
            Text("Выбирайте вариант на экране. Нажатия настоящих комбинаций не симулируются и продолжают работать как обычно. Это викторина на запоминание, не тест скорости печати.")
                .foregroundStyle(.secondary)
            ProgressView(value: Double(quiz.cursor), total: Double(quiz.questions.count))
            Text("\(quiz.cursor) из \(quiz.questions.count) · правильных: \(quiz.correct)").font(.caption.monospacedDigit())
            if let last = quiz.previousCorrect {
                let prompt = quiz.questions[quiz.cursor - 1]
                Text(last ? "Верно: \(prompt.chord)" : "Правильно: \(prompt.chord)").foregroundStyle(last ? Color.green : Color.orange)
            }
            if quiz.isComplete {
                Text("Результат сохранён отдельно от статистики набора.").font(.headline)
                Button("Повторить викторину") { store.restart() }.buttonStyle(.borderedProminent)
            } else if store.paused {
                Button("Продолжить") { store.resume() }.buttonStyle(.borderedProminent)
            } else {
                Text(quiz.questions[quiz.cursor].action).font(.title3)
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                    ForEach(quiz.answers[quiz.cursor], id: \.self) { choice in
                        Button { store.chooseShortcut(choice) } label: { Text(choice).font(.title2.monospaced()).frame(maxWidth: .infinity, minHeight: 44) }.buttonStyle(.bordered)
                    }
                }
            }
            if let last = store.saved.shortcutHistory?.last {
                Text("Последняя завершённая викторина: \(last.correct)/\(last.questions) · \(last.date.formatted(date: .abbreviated, time: .omitted))")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.padding(30).frame(maxWidth: 720)
    }
    private var footer: some View {
        HStack {
            Button { store.panel = .help } label: { Label("Как заниматься", systemImage: "questionmark.circle") }
            Spacer()
            Button { store.togglePause() } label: { Image(systemName: store.paused ? "play" : "pause") }.help("Пауза · Esc").accessibilityLabel(store.paused ? "Продолжить" : "Пауза")
            Button { store.restart() } label: { Label("Новый урок", systemImage: "arrow.clockwise") }.help("Новый урок · Return")
            Spacer()
            Button { store.panel = .statistics } label: { Label("Статистика", systemImage: "chart.xyaxis.line") }
        }.font(.system(size: 12)).foregroundStyle(.secondary).buttonStyle(.plain).padding(.horizontal, 28).padding(.vertical, 18).macKeyGlassChrome()
    }
}
struct MetricView: View {
    let symbol: String
    let value: String
    var suffix = ""
    let label: String
    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: symbol).font(.system(size: 17, weight: .light)).foregroundStyle(.secondary).frame(width: 34, height: 34).background(.primary.opacity(0.045), in: Circle())
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 2) { Text(value).font(.system(size: 30, weight: .light, design: .rounded)); Text(suffix).font(.system(size: 13)) }.monospacedDigit()
                Text(label).font(.system(size: 10)).foregroundStyle(.secondary)
            }.frame(minWidth: 83, alignment: .leading)
        }.accessibilityElement(children: .ignore).accessibilityLabel("\(label): \(value)\(suffix)")
    }
}
extension TrainingStore {
    var hintDescription: String {
        guard hintsEnabled else { return "Точность важнее скорости" }
        guard let hint else { return engine.expected == nil ? "" : "Этот символ отсутствует в выбранной раскладке — смените её в настройках" }
        var parts: [String] = []
        if preferences.showFingerHint { parts.append(activeFinger?.fullTitle ?? "Большой палец") }
        if hint.shift { parts.append("Shift противоположной рукой") }
        if hint.option { parts.append("Option") }
        if capsLock { parts.append("Caps Lock включён") }
        return parts.joined(separator: "  ·  ")
    }
}
