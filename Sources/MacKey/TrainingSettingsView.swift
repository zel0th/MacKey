import SwiftUI
#if canImport(MacKeyCore)
import MacKeyCore
#endif

struct TrainingSettingsView: View {
    let store: TrainingStore
    private func binding<T>(_ key: WritableKeyPath<Preferences, T>, restart: Bool = true) -> Binding<T> {
        Binding(get: { store.preferences[keyPath: key] }, set: { value in store.update({ $0[keyPath: key] = value }, restartLesson: restart) })
    }
    var body: some View {
        VStack(spacing: 0) {
            PanelHeading(title: "Настройки тренировки", subtitle: "Ваш язык, ваш темп, ваша клавиатура") { store.panel = nil }
            Form {
                Section("Обучение") {
                    Picker("Режим", selection: binding(\.mode)) {
                        ForEach(TrainingMode.allCases.filter { $0 != .custom }, id: \.self) { Text($0.title).tag($0) }
                        if store.preferences.mode == .custom { Text("Свой текст").tag(TrainingMode.custom) }
                    }
                    if store.preferences.mode == .manual {
                        Picker("Урок", selection: binding(\.manualLevel)) {
                            ForEach([1,2,3,4,5,6], id: \.self) { level in Text("\(level) · \(store.preferences.language.letters(level: level))").tag(level) }
                        }
                    }
                    if store.preferences.mode == .automatic {
                        Text("Урок \(store.level) из 6. Два занятия с точностью от 96% и скоростью от 100 сим/мин открывают следующий уровень.").font(.caption).foregroundStyle(.secondary)
                    }
                    if store.preferences.mode != .custom {
                        Picker("Упражнение", selection: Binding(get: { store.preferences.focus },
                                                                set: { value in store.update { $0.practiceFocus = value } })) {
                            ForEach(PracticeFocus.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        if store.preferences.focus == .pairs {
                            Text("Чаще повторяются сочетания, в которых были ошибки или медленный переход.")
                                .font(.caption).foregroundStyle(.secondary)
                        } else if store.preferences.focus == .shift || store.preferences.focus == .option {
                            Text("Используются символы выбранной раскладки. Для Option нужна раскладка с доступным слоем Option.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if store.preferences.focus == .plan {
                            Text("Цели обновляются по подтверждённым ошибкам и задержкам в последних 30 занятиях. Сохранённый уровень не меняется.").font(.caption).foregroundStyle(.secondary)
                        } else if store.preferences.focus == .numeric {
                            Picker("Источник цифр", selection: Binding(get: { store.preferences.numberSource }, set: { value in store.update { $0.numericInput = value } })) {
                                ForEach(NumericInput.allCases, id: \.self) { Text($0.title).tag($0) }
                            }
                            Text("Если на клавиатуре нет цифрового блока, выберите верхний ряд. В режиме блока верхний ряд не засчитывается. Тренируются только цифры.").font(.caption).foregroundStyle(.secondary)
                        } else if store.preferences.focus == .code {
                            Text("Короткие примеры синтаксиса Swift, JavaScript и Python. Не выполняются. Требуется раскладка с подходящими латинскими символами; отступы сведены к одному пробелу.").font(.caption).foregroundStyle(.secondary)
                        } else if store.preferences.focus == .shortcuts {
                            Text("12 вопросов: выберите правильное сочетание на экране. Настоящие команды macOS не перехватываются и не выполняются приложением. Результат хранится отдельно от скорости печати.").font(.caption).foregroundStyle(.secondary)
                        }
                        if store.preferences.focus == .adaptive {
                            Toggle("Заглавные буквы", isOn: binding(\.capitals))
                            Toggle("Числа", isOn: binding(\.numbers))
                            Toggle("Пунктуация", isOn: binding(\.punctuation))
                        }
                        if store.preferences.focus != .shortcuts {
                        Picker("Продолжительность", selection: Binding(get: { store.preferences.exerciseDuration },
                                                                       set: { value in store.update { $0.practiceDuration = value } })) {
                            ForEach(PracticeDuration.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        if store.preferences.exerciseDuration == .words {
                            Picker("Длина урока", selection: binding(\.wordCount)) { ForEach([12,24,40,60], id: \.self) { Text(store.preferences.focus == .adaptive ? "\($0) слов" : store.preferences.focus == .numeric ? "\($0 * 4) цифр" : store.preferences.focus == .code ? "\(max(2, min(12, $0 / 4))) фрагментов" : store.preferences.focus == .plan ? "\($0) слов + цели" : "\($0) сочетаний").tag($0) } }
                        } else {
                            Text("Отсчёт начинается с первого нажатия. Паузы и время вне активного окна не учитываются.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        }
                    }
                }
                Section("Язык и клавиатура") {
                    Picker("Язык", selection: binding(\.language)) { ForEach(PracticeLanguage.allCases) { Text($0.title).tag($0) } }
                    Picker("Раскладка", selection: binding(\.layoutID)) { ForEach(store.availableLayouts) { Text($0.name).tag($0.id) } }
                    Picker("Форма клавиатуры", selection: binding(\.shape)) { ForEach(KeyboardShape.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
                    Text("Раскладка действует внутри MacKey. Системный язык ввода не меняется. F1–F12 отображаются всегда; мультимедийные функции остаются под управлением macOS.").font(.caption).foregroundStyle(.secondary)
                }
                Section("Во время набора") {
                    Picker("При ошибке", selection: binding(\.errorPolicy)) { ForEach(ErrorPolicy.allCases, id: \.self) { Text($0.title).tag($0) } }
                    Toggle("Подсказывать клавиши", isOn: binding(\.showKeyHint, restart: false))
                    Toggle("Подсказывать пальцы", isOn: binding(\.showFingerHint, restart: false))
                    Toggle("Показывать клавиатуру", isOn: binding(\.showKeyboard, restart: false))
                    Toggle("Звук ошибки", isOn: binding(\.sound, restart: false))
                    Toggle("Скорость в словах в минуту", isOn: binding(\.wordsPerMinute, restart: false))
                    Text("Одно условное слово = 5 символов. В режиме «Эксперт» подсказки отключены.").font(.caption).foregroundStyle(.secondary)
                }
                Section("Оформление") {
                    Picker("Тема", selection: binding(\.appearance, restart: false)) { ForEach(Appearance.allCases, id: \.self) { Text($0.title).tag($0) } }
                    Picker("Размер текста", selection: binding(\.fontSize, restart: false)) { ForEach([22,26,30,34,40,44,48], id: \.self) { Text("\($0) пт").tag($0) } }
                }
            }.formStyle(.grouped).scrollContentBackground(.hidden)
            HStack { Text("Параметры сохраняются автоматически").font(.caption).foregroundStyle(.secondary); Spacer(); Button("К тренировке") { store.panel = nil; store.resume() }.buttonStyle(.borderedProminent) }.padding(20).macKeyGlassChrome()
        }.frame(width: 620, height: 720)
    }
}
