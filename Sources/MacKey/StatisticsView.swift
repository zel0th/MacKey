import SwiftUI
import Charts
#if canImport(MacKeyCore)
import MacKeyCore
#endif

struct StatisticsView: View {
    @Environment(\.colorScheme) private var colorScheme
    let store: TrainingStore
    @ViewState<SessionRecord?> private var selected = nil
    @ViewState<Section> private var section = .overview
    @ViewState<Int> private var historyPage = 0
    @ViewState<Int> private var keysPage = 0
    @ViewState<Int> private var pairsPage = 0
    @ViewState<PairMetric> private var pairMetric = .errors
    @ViewState<Int> private var trendDays = 7
    @ViewState<PracticeFocus> private var trendFocus = .adaptive
    @ViewState<NumericInput> private var trendNumeric = .numberRow
    private enum PairMetric: String, CaseIterable { case errors = "Точность", speed = "Скорость" }
    private struct PairEntry: Identifiable {
        let pair: String
        let performance: CombinationPerformance
        var id: String { pair }
    }
    private enum Section: String, CaseIterable { case overview = "Обзор", trend = "Динамика", keys = "Клавиши", pairs = "Сочетания", history = "История" }
    private var history: [SessionRecord] { store.history }
    private var speedUnit: String { store.preferences.wordsPerMinute ? "слов/мин" : "сим/мин" }
    private func speed(_ cpm: Double) -> Double { cpm / (store.preferences.wordsPerMinute ? 5 : 1) }

    var body: some View {
        VStack(spacing: 0) {
            PanelHeading(title: "Ваш прогресс", subtitle: store.layout.name) { store.panel = nil }
            if history.isEmpty && (store.saved.shortcutHistory?.isEmpty ?? true) {
                ContentUnavailableView("Первый шаг впереди", systemImage: "chart.xyaxis.line", description: Text("Завершите урок в этой раскладке, чтобы увидеть скорость, точность и прогресс по клавишам."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Picker("Раздел статистики", selection: $section) {
                    ForEach(Section.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).labelsHidden().padding(.horizontal, 24)
                Group {
                    switch section {
                    case .overview: overview
                    case .trend: trend
                    case .keys: keys
                    case .pairs: pairs
                    case .history: sessions
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(24)
            }
            Divider()
            HStack {
                Text("Данные на вашем Mac · CSV включает все раскладки").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Экспорт CSV…") { store.exportHistory() }.disabled(store.saved.history.isEmpty)
            }.padding(20).macKeyGlassChrome()
        }.frame(width: 860, height: 620)
        .sheet(item: $selected) { session in
            VStack(spacing: 0) {
                PanelHeading(title: "Результат занятия", subtitle: session.date.formatted(date: .long, time: .shortened)) { selected = nil }
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 24) {
                        metric("wind", String(Int(speed(session.cpm))), speedUnit)
                        metric("scope", "\(Int(session.accuracy))%", "точность")
                    }
                    Text("\(session.characters) верных символов · \(session.errors) ошибок · \(Int(session.duration)) секунд")
                    Text("\(session.mode.title)\(session.mode == .custom ? "" : " · Урок \(session.level)")\(session.focus != .adaptive ? " · \(session.focus.title)" : "")\(session.exerciseDuration != .words ? " · \(session.exerciseDuration.title)" : "")\(session.focus == .adaptive && session.capitals ? " · Заглавные" : "")\(session.focus == .adaptive && session.numbers ? " · Числа" : "")\(session.focus == .adaptive && session.punctuation ? " · Пунктуация" : "")")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }.padding(24)
                Button("Готово") { selected = nil }.keyboardShortcut(.defaultAction)
                    .frame(maxWidth: .infinity, alignment: .trailing).padding(20).macKeyGlassChrome()
            }.frame(width: 590).macKeyGlassSheet()
        }
    }
    private var overview: some View {
        let ordinary = history.filter { $0.mode != .custom && $0.focus == .adaptive }
        return VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                metric("trophy", ordinary.isEmpty ? "—" : String(Int(speed(ordinary.map(\.cpm).max() ?? 0))), "рекорд обычного набора, \(speedUnit)")
                metric("checkmark.circle", String(history.count), "занятий")
                metric("clock", String(Int(history.map(\.duration).reduce(0, +) / 60)), "минут практики")
            }
            HStack(spacing: 10) {
                ForEach(1...6, id: \.self) { level in
                    let sessions = history.filter { $0.level == level && $0.mode != .custom && $0.mode != .expert && $0.focus == .adaptive }
                    let stars = sessions.map(\.stars).max() ?? 0
                    VStack(spacing: 6) {
                        Text("Урок \(level)").font(.callout)
                        Text(String(repeating: "★", count: stars) + String(repeating: "☆", count: 3 - stars)).foregroundStyle(MacKeyTheme.panelAccent(colorScheme))
                        Text(sessions.isEmpty ? "—" : "\(Int(speed(sessions.map(\.cpm).max() ?? 0))) \(speedUnit)").font(.caption).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity).padding(.vertical, 12).background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
                }
            }
            Text("Скорость последних 60 занятий обычного набора").font(.headline)
            Chart(Array(ordinary.suffix(60))) { session in
                LineMark(x: .value("Дата", session.date), y: .value(speedUnit, speed(session.cpm))).foregroundStyle(MacKeyTheme.panelAccent(colorScheme)).interpolationMethod(.linear)
                PointMark(x: .value("Дата", session.date), y: .value(speedUnit, speed(session.cpm))).foregroundStyle(MacKeyTheme.panelAccent(colorScheme))
            }.chartYAxisLabel(speedUnit).frame(maxHeight: .infinity)
                .accessibilityLabel("График скорости обычного набора, \(speedUnit)")
            if let last = store.saved.shortcutHistory?.last { Text("Сочетания macOS: последняя викторина \(last.correct)/\(last.questions), всего \(store.saved.shortcutHistory?.count ?? 0). Не включаются в скорость печати.").font(.caption).foregroundStyle(.secondary) }
        }
    }
    private var trend: some View {
        let now = Date()
        let calendar = Calendar.current
        let start = calendar.date(byAdding: .day, value: 1 - trendDays, to: calendar.startOfDay(for: now)) ?? now
        let scoped = history.filter { session in
            session.date >= start && session.date <= now &&
            session.mode != .custom && session.focus == trendFocus &&
            (trendFocus != .numeric || session.numberSource == trendNumeric)
        }
        let daily = PracticeTrend.daily(history: scoped, days: trendDays, now: now)
        let summary = PracticeTrend.summarize(scoped, date: start)
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Picker("Упражнение", selection: $trendFocus) {
                    ForEach(PracticeFocus.allCases.filter { $0 != .shortcuts }, id: \.self) { Text($0.title).tag($0) }
                }.frame(maxWidth: 350)
                Spacer()
                Picker("Период", selection: $trendDays) { Text("7 дней").tag(7); Text("30 дней").tag(30) }
                    .pickerStyle(.segmented).frame(width: 190)
            }
            if trendFocus == .numeric {
                Picker("Источник цифр", selection: $trendNumeric) {
                    ForEach(NumericInput.allCases, id: \.self) { Text($0.title).tag($0) }
                }.frame(maxWidth: 350)
            }
            HStack(spacing: 10) {
                metric("clock", "\(Int(summary.activeSeconds / 60))", "минут практики")
                metric("wind", summary.cpm.map { String(format: "%.0f", speed($0)) } ?? "—", speedUnit)
                metric("scope", summary.accuracy.map { String(format: "%.0f%%", $0) } ?? "—", "точность")
            }
            Text("\(summary.sessions) занятий, \(daily.filter { $0.sessions > 0 }.count) активных дней. Скорость взвешена по активному времени, точность — по попыткам. Сегодняшний день может быть неполным.")
                .font(.caption).foregroundStyle(.secondary)
            if summary.sessions == 0 {
                ContentUnavailableView("Нет занятий за этот период", systemImage: "calendar", description: Text("Выберите другой тип упражнения или завершите занятие."))
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Скорость по дням").font(.caption.weight(.semibold))
                    Chart(daily) { day in
                        if let value = day.cpm {
                            BarMark(x: .value("День", day.date, unit: .day), y: .value(speedUnit, speed(value)))
                                .foregroundStyle(MacKeyTheme.panelAccent(colorScheme))
                        }
                    }.chartYAxisLabel(speedUnit).chartXScale(domain: start...now).frame(minHeight: 65, maxHeight: .infinity)
                        .accessibilityLabel("Скорость по активным дням; дни без данных пустые")
                    Text("Точность по дням").font(.caption.weight(.semibold))
                    Chart(daily) { day in
                        if let accuracy = day.accuracy {
                            PointMark(x: .value("День", day.date, unit: .day), y: .value("Точность, %", accuracy))
                                .foregroundStyle(MacKeyTheme.panelAccent(colorScheme))
                        }
                    }.chartYScale(domain: 0.0...100.0).chartYAxisLabel("%").chartXScale(domain: start...now).frame(minHeight: 65, maxHeight: .infinity)
                        .accessibilityLabel("Точность по активным дням; дни без данных пустые")
                }.frame(maxHeight: .infinity)
            }
            Text("Дни без данных не считаются нулевой скоростью. Уроки короче секунды исключены из скорости; свои тексты и викторины не смешиваются с набором.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
    private var keys: some View {
        let entries = KeyStatistic.ordered(store.weaknesses)
        let page = PageWindow(itemCount: entries.count, pageSize: 24, requestedIndex: keysPage)
        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Точность по символам за последние 30 занятий в этой раскладке").font(.headline)
                Text("Ошибки относятся к ожидаемому символу (все виды набора, оба источника цифр). Сначала показана низкая точность. До \(KeyStatistic.minimumAttempts) попыток — «Мало данных».")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if entries.isEmpty {
                ContentUnavailableView("Пока нет данных по клавишам", systemImage: "keyboard", description: Text("Они появятся после следующего завершённого урока."))
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 7) {
                    ForEach(entries[page.range], id: \.symbol) { entry in
                        KeyStatisticCard(entry: entry)
                    }
                }
            }
            pageControls(page, total: entries.count, noun: "Клавиши", selection: $keysPage)
                .frame(maxHeight: .infinity, alignment: .bottom)
        }
    }
    private var pairs: some View {
        let metric = pairMetric
        let entries = store.combinationWeaknesses.sorted { a, b in
            let aValue = pairValue(a.value, metric: metric)
            let bValue = pairValue(b.value, metric: metric)
            if let aValue, let bValue, aValue != bValue {
                return metric == .errors ? aValue < bValue : aValue > bValue
            }
            if (aValue != nil) != (bValue != nil) { return aValue != nil }
            return a.key < b.key
        }
        let page = PageWindow(itemCount: entries.count, pageSize: 16, requestedIndex: pairsPage)
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Карта сочетаний за последние 30 занятий").font(.headline)
                Spacer()
                Picker("Показатель", selection: $pairMetric) {
                    ForEach(PairMetric.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).labelsHidden().frame(width: 240)
                  .onChange(of: pairMetric) { pairsPage = 0 }
            }
            Text(metric == .errors
                 ? "Ошибки на втором символе после правильного первого. Чем насыщеннее цвет, тем ниже точность."
                 : "Среднее время между двумя правильными символами, без пауз. Чем насыщеннее цвет, тем медленнее переход.")
                .font(.callout).foregroundStyle(.secondary)
            Text("До 5 попыток или 5 измерений скорости — «Мало данных».")
                .font(.caption).foregroundStyle(.secondary)
            if entries.isEmpty {
                ContentUnavailableView("Пока нет данных по сочетаниям", systemImage: "keyboard",
                                       description: Text("Они появятся после завершения новых уроков. Старые результаты сохранены."))
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                    ForEach(entries[page.range].map { PairEntry(pair: $0.key, performance: $0.value) }) { entry in
                        pairCard(entry.pair, performance: entry.performance, metric: metric)
                    }
                }
            }
            pageControls(page, total: entries.count, noun: "Сочетания", selection: $pairsPage)
                .frame(maxHeight: .infinity, alignment: .bottom)
        }
    }
    private func pairValue(_ performance: CombinationPerformance, metric: PairMetric) -> Double? {
        switch metric {
        case .errors: return performance.attempts >= 5 ? performance.accuracy : nil
        case .speed: return performance.timingSamples >= 5 ? performance.averageSeconds : nil
        }
    }
    private func pairCard(_ pair: String, performance: CombinationPerformance, metric: PairMetric) -> some View {
        let value = pairValue(performance, metric: metric)
        let title = value.map { metric == .errors ? String(format: "%.0f%%", $0) : "\(Int(min(999999, $0 * 1000))) мс" } ?? "Мало данных"
        let intensity = value.map { metric == .errors ? (100 - $0) / 100 : min(1, $0 / 2) } ?? 0
        let count = metric == .errors ? "\(performance.errors) ош. из \(performance.attempts)" : "\(performance.timingSamples) изм."
        return HStack(spacing: 8) {
            Text(verbatim: pair).font(.title2.monospaced()).frame(minWidth: 38, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout.weight(.semibold)).monospacedDigit()
                Text(count).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }.padding(.horizontal, 8).frame(height: 53)
            .background(MacKeyTheme.panelAccent(colorScheme).opacity(value == nil ? 0.04 : 0.08 + 0.24 * intensity),
                        in: RoundedRectangle(cornerRadius: 10))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(pair), \(title), \(count)")
    }
    private var sessions: some View {
        let entries = Array(history.reversed())
        let page = PageWindow(itemCount: entries.count, pageSize: 8, requestedIndex: historyPage)
        return VStack(alignment: .leading, spacing: 0) {
            HStack { Text("История занятий").font(.headline); Spacer(); Text("Выберите строку для подробностей").font(.caption).foregroundStyle(.secondary) }.padding(.bottom, 12)
            ForEach(Array(entries[page.range])) { session in
                Button { selected = session } label: {
                    HStack(spacing: 12) {
                        Text(session.date.formatted(date: .abbreviated, time: .shortened)).frame(width: 185, alignment: .leading)
                        Text(session.mode == .custom ? "Свой текст" : session.focus != .adaptive ? session.focus.title : session.mode == .expert ? "Эксперт" : "Урок \(session.level)").lineLimit(1).frame(width: 130, alignment: .leading)
                        Spacer(minLength: 0)
                        Text("\(Int(speed(session.cpm))) \(speedUnit)").frame(width: 105, alignment: .trailing)
                        Text("\(Int(session.accuracy))%").frame(width: 55, alignment: .trailing)
                        Text("\(session.errors) ош.").frame(width: 55, alignment: .trailing)
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                    }.font(.system(size: 13)).monospacedDigit().frame(height: 39).contentShape(Rectangle())
                }.buttonStyle(.plain)
                Divider().opacity(0.4)
            }
            Spacer(minLength: 12)
            pageControls(page, total: entries.count, noun: "Занятия", selection: $historyPage)
        }
    }
    private func pageControls(_ page: PageWindow, total: Int, noun: String, selection: Binding<Int>) -> some View {
        HStack {
            Text(total == 0 ? "\(noun): 0" : "\(noun): \(page.range.lowerBound + 1)–\(page.range.upperBound) из \(total)").foregroundStyle(.secondary)
            Spacer()
            Button { selection.wrappedValue = page.index - 1 } label: { Image(systemName: "chevron.left") }.disabled(!page.hasPrevious).accessibilityLabel("Предыдущая страница")
            Text("\(page.index + 1) / \(page.pageCount)").monospacedDigit().frame(minWidth: 60)
            Button { selection.wrappedValue = page.index + 1 } label: { Image(systemName: "chevron.right") }.disabled(!page.hasNext).accessibilityLabel("Следующая страница")
        }.font(.callout)
    }
    private func metric(_ symbol: String, _ value: String, _ label: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 23, weight: .light)).foregroundStyle(MacKeyTheme.panelAccent(colorScheme))
            VStack(alignment: .leading, spacing: 3) { Text(value).font(.system(size: 30, weight: .light)).monospacedDigit(); Text(label).font(.caption).foregroundStyle(.secondary) }
            Spacer(minLength: 0)
        }.padding(14).frame(maxWidth: .infinity).background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
    }
}

private struct KeyStatisticCard: View {
    @Environment(\.colorScheme) private var colorScheme
    let entry: KeyStatistic

    var body: some View {
        HStack(spacing: 8) {
            Text(verbatim: entry.symbol == " " ? "␣" : entry.symbol)
                .font(.title2.monospaced()).frame(width: 32, height: 32)
                .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.status).font(.callout.weight(.semibold))
                    .foregroundStyle(entry.hasEnoughData ? MacKeyTheme.panelAccent(colorScheme) : Color.secondary)
                ViewThatFits(in: .horizontal) {
                    Text(entry.counts)
                    Text("\(entry.totals.errors) ош. из \(entry.totals.attempts)")
                }.font(.caption).lineLimit(1)
            }
        }
        .padding(.horizontal, 8).frame(maxWidth: .infinity, alignment: .leading).frame(height: 45)
        .background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(entry.accessibilityLabel)
        .help(entry.accessibilityLabel)
    }
}
