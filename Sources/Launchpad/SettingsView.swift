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
            Section {
                Picker(ui("Language", "Язык"), selection: Bindable(InterfaceLanguage.shared).code) {
                    Text("English").tag("en")
                    Text("Русский").tag("ru")
                }
            }

            Section(ui("Open Launchpad Plus", "Открытие Launchpad Plus")) {
                LabeledContent(ui("Keyboard shortcut", "Сочетание клавиш")) {
                    HotKeyRecorder(combo: $prefs.hotKey, hotKey: hotKey)
                }
                Picker(ui("Hot corner", "Активный угол"), selection: $prefs.hotCorner) {
                    ForEach(ScreenCorner.allCases) { Text($0.label).tag($0) }
                }
                Toggle(ui("Pinch on trackpad", "Сведение пальцев на трекпаде"), isOn: $prefs.pinchEnabled)
                if prefs.pinchEnabled {
                    Picker(ui("Gesture", "Жест"), selection: $prefs.pinchFingers) {
                        Text(ui("Thumb and three fingers", "Большой палец и ещё три")).tag(4)
                        Text(ui("Thumb and four fingers", "Большой палец и ещё четыре")).tag(5)
                    }
                    Text(ui("To avoid triggering the gesture twice, turn it off in System Settings → Trackpad → More Gestures. You can also open Launchpad Plus from the Dock.", "Чтобы жест не срабатывал дважды, отключите его в разделе «Системные настройки» → «Трекпад» → «Другие жесты». Launchpad Plus также можно открыть из Dock."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section(ui("Layout", "Расположение")) {
                Toggle(ui("Lock icon layout and prevent hiding apps", "Заблокировать расположение и скрытие значков"), isOn: Binding(
                    get: { store.locked }, set: { store.setLocked($0) }))
            }

            Section(ui("Grid", "Сетка")) {
                Toggle(ui("Fit grid to screen", "Подбирать сетку под размер экрана"), isOn: $prefs.autoGrid)
                if !prefs.autoGrid {
                    Stepper(ui("Columns: \(prefs.columns)", "Столбцы: \(prefs.columns)"), value: $prefs.columns, in: 4...12)
                    Stepper(ui("Rows: \(prefs.rows)", "Строки: \(prefs.rows)"), value: $prefs.rows, in: 3...8)
                }
                LabeledContent(ui("Icon size", "Размер значков")) {
                    Slider(value: $prefs.iconSize, in: 48...128, step: 4)
                        .frame(width: 200)
                }
            }

            Section(ui("Built-in macOS apps", "Встроенные приложения macOS")) {
                Toggle(ui("Show Apple logo on icons", "Показывать логотип Apple на значках"), isOn: $prefs.showAppleBadge)
                Toggle(ui("Hide all built-in macOS apps", "Скрывать все встроенные приложения macOS"), isOn: Bindable(store).hideBuiltIns).disabled(store.locked)
                Text(ui("Turn this off to restore apps to their folders and tabs. Manually hidden apps will stay hidden.", "Выключите фильтр, чтобы вернуть приложения в их папки и вкладки. Скрытые вручную останутся скрытыми."))
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section(ui("New apps", "Новые приложения")) {
                Toggle(ui("Show NEW badge", "Показывать пометку NEW"), isOn: $prefs.showNew)
                Picker(ui("Show for", "Срок отображения"), selection: $prefs.newDays) {
                    ForEach(Preferences.newDurations, id: \.self) { days in
                        Text(days == 1 ? ui("1 day", "1 день") : days == 3 ? ui("3 days", "3 дня") : ui("\(days) days", "\(days) дней")).tag(days)
                    }
                }.disabled(!prefs.showNew)
                Toggle(ui("Hide badge after first launch", "Скрывать после первого запуска"), isOn: $prefs.clearNewOnLaunch)
                    .disabled(!prefs.showNew)
                Text(ui("A green dot on a folder means it contains a new app.", "Зелёная точка на папке означает, что внутри есть новое приложение."))
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section(ui("Sorting", "Сортировка")) {
                Toggle(ui("Automatically sort new apps into folders", "Распределять новые приложения по папкам"), isOn: Bindable(store).sortNewApps).disabled(store.locked)
                Text(ui("Only applies to the All tab. Apps without a clear category stay on the grid.", "Только во вкладке «Все». Если категория неясна, значок останется на сетке."))
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section(ui("Backups", "Резервные копии")) {
                HStack {
                    if let error = store.backupError {
                        Text(error).font(.caption).foregroundStyle(.red)
                    } else if let last = store.backups.first {
                        Text(ui("Last backup — \(last.title)", "Последняя копия — \(last.title)")).font(.caption)
                    } else { Text(ui("No backups yet", "Копий пока нет")) }
                    Spacer()
                    Button(ui("Manage…", "Управление…")) { showBackups = true }
                }
            }

            Section(ui("General", "Основные")) {
                Toggle(ui("Open at login", "Открывать при входе в систему"), isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, enabled in setLaunchAtLogin(enabled) }
                if let loginError {
                    Text(loginError).font(.caption).foregroundStyle(.red)
                }
                HStack {
                    Button(ui("Refresh app list", "Обновить список")) { IconCache.shared.invalidate(); store.reload() }
                    Button(ui("Unhide apps (\(store.hiddenApps.count))", "Вернуть скрытые (\(store.hiddenApps.count))")) { store.unhideAll() }
                        .disabled(store.hiddenApps.isEmpty)
                    Spacer()
                    Button(ui("Reset grid…", "Сбросить сетку…"), role: .destructive) { confirmReset() }.disabled(store.locked)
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
        alert.messageText = ui("Reset the layout of the All tab?", "Сбросить раскладку на вкладке «Все»?")
        alert.informativeText = ui("Folders in All will be removed and apps sorted alphabetically. Other tabs will stay unchanged.", "Папки на вкладке «Все» будут удалены, а приложения расположатся по алфавиту. Остальные вкладки сохранятся.")
        alert.addButton(withTitle: ui("Reset", "Сбросить"))
        alert.addButton(withTitle: ui("Cancel", "Отмена"))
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
        Button(recording ? ui("Press keys…", "Нажмите клавиши…") : combo.displayString) {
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
