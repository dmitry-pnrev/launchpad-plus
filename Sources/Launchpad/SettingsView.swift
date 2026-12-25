import SwiftUI
import ServiceManagement
import Carbon.HIToolbox

struct SettingsView: View {
    let store: LaunchpadStore
    let hotKey: HotKey
    @Bindable private var prefs = Preferences.shared
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?
    @State private var showBackups = false

    var body: some View {
        Form {
            Section("Открытие Launchpad") {
                LabeledContent("Сочетание клавиш") {
                    HotKeyRecorder(combo: $prefs.hotKey, hotKey: hotKey)
                }
                Picker("Активный угол", selection: $prefs.hotCorner) {
                    ForEach(ScreenCorner.allCases) { Text($0.label).tag($0) }
                }
                Toggle("Сведение пальцев на трекпаде", isOn: $prefs.pinchEnabled)
                if prefs.pinchEnabled {
                    Picker("Жест", selection: $prefs.pinchFingers) {
                        Text("Большой палец и ещё три").tag(4)
                        Text("Большой палец и ещё четыре").tag(5)
                    }
                    Text("Чтобы жест не срабатывал дважды, отключите его в разделе «Системные настройки» → «Трекпад» → «Другие жесты». Launchpad также можно открыть из Dock.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Избранное и расположение") {
                Toggle("Заблокировать расположение и скрытие значков", isOn: Binding(
                    get: { store.locked }, set: { store.setLocked($0) }))
                Toggle("Показывать панель избранного", isOn: Bindable(store).extras.showFavorites)
                LabeledContent("Размер избранных значков") {
                    Slider(value: Bindable(store).extras.favoriteSize, in: 32...64, step: 4).frame(width: 200)
                }
                Text("Добавляйте приложения в избранное правой кнопкой мыши. Перетаскивайте значки на панели, чтобы изменить порядок.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Сетка") {
                Toggle("Подбирать сетку под размер экрана", isOn: $prefs.autoGrid)
                if !prefs.autoGrid {
                    Stepper("Столбцы: \(prefs.columns)", value: $prefs.columns, in: 4...12)
                    Stepper("Строки: \(prefs.rows)", value: $prefs.rows, in: 3...8)
                }
                LabeledContent("Размер значков") {
                    Slider(value: $prefs.iconSize, in: 48...128, step: 4)
                        .frame(width: 200)
                }
            }

            Section("Встроенные приложения macOS") {
                Toggle("Показывать логотип Apple на значках", isOn: $prefs.showAppleBadge)
                Toggle("Скрывать все встроенные приложения macOS", isOn: Bindable(store).hideBuiltIns).disabled(store.locked)
                Text("Выключите фильтр, чтобы вернуть приложения в их папки и вкладки. Скрытые вручную останутся скрытыми.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Новые приложения") {
                Toggle("Показывать пометку NEW", isOn: $prefs.showNew)
                Picker("Срок отображения", selection: $prefs.newDays) {
                    ForEach(Preferences.newDurations, id: \.self) { days in
                        Text(days == 1 ? "1 день" : days == 3 ? "3 дня" : "\(days) дней").tag(days)
                    }
                }.disabled(!prefs.showNew)
                Toggle("Скрывать после первого запуска", isOn: $prefs.clearNewOnLaunch)
                    .disabled(!prefs.showNew)
                Text("Зелёная точка на папке означает, что внутри есть новое приложение.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Сортировка") {
                Toggle("Распределять новые приложения по папкам", isOn: Bindable(store).sortNewApps).disabled(store.locked)
                Text("Только во вкладке «Все». Если категория неясна, значок останется на сетке.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Резервные копии") {
                HStack {
                    if let error = store.backupError {
                        Text(error).font(.caption).foregroundStyle(.red)
                    } else if let last = store.backups.first {
                        Text("Последняя копия — \(last.title)").font(.caption)
                    } else { Text("Копий пока нет") }
                    Spacer()
                    Button("Управление…") { showBackups = true }
                }
            }

            Section("Основные") {
                Toggle("Открывать при входе в систему", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, enabled in setLaunchAtLogin(enabled) }
                if let loginError {
                    Text(loginError).font(.caption).foregroundStyle(.red)
                }
                HStack {
                    Button("Обновить список") { IconCache.shared.invalidate(); store.reload() }
                    Button("Вернуть скрытые (\(store.hiddenApps.count))") { store.unhideAll() }
                        .disabled(store.hiddenApps.isEmpty)
                    Spacer()
                    Button("Сбросить сетку…", role: .destructive) { confirmReset() }.disabled(store.locked)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 560, height: 610)
        .sheet(isPresented: $showBackups) { BackupPanel(store: store) }
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginError = nil
        } catch {
            loginError = error.localizedDescription
            launchAtLogin = SMAppService.mainApp.status == .enabled
        }
    }

    private func confirmReset() {
        let alert = NSAlert()
        alert.messageText = "Сбросить раскладку на вкладке «Все»?"
        alert.informativeText = "Папки на вкладке «Все» будут удалены, а приложения расположатся по алфавиту. Остальные вкладки сохранятся."
        alert.addButton(withTitle: "Сбросить")
        alert.addButton(withTitle: "Отмена")
        alert.buttons[0].hasDestructiveAction = true
        if alert.runModal() == .alertFirstButtonReturn { store.resetLayout() }
    }
}

struct HotKeyRecorder: View {
    @Binding var combo: HotKeyCombo
    let hotKey: HotKey
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        Button(recording ? "Нажмите клавиши…" : combo.displayString) {
            recording ? stop() : start()
        }
        .frame(minWidth: 120)
        .onDisappear { stop() }
    }

    private func start() {
        recording = true
        hotKey.unregister()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
            let code = Int(event.keyCode)
            if code == kVK_Escape && mods.isEmpty { stop(); return nil }
            let functionKeys = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
                                kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]
            guard !mods.isEmpty || functionKeys.contains(code) else { NSSound.beep(); return nil }
            combo = HotKeyCombo(keyCode: UInt32(code), modifiers: mods)
            stop()
            return nil
        }
    }

    private func stop() {
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        hotKey.register(combo)
    }
}
