import AppKit
import SwiftUI
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let store = LaunchpadStore()
    private(set) lazy var launcher = LauncherController(store: store)
    private lazy var hotKey = HotKey { [weak self] in self?.launcher.toggle() }
    private lazy var hotCorner = HotCorner { [weak self] in
        guard let self, !self.launcher.isVisible else { return }
        self.launcher.show()
    }
    private var settingsWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(activated(_:)),
            name: NSWorkspace.didActivateApplicationNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(launched(_:)),
            name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(terminated(_:)),
            name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        NSApp.mainMenu = makeMenu()
        InterfaceLanguage.shared.onChange = { [weak self] in
            guard let self else { return }
            NSApp.mainMenu = self.makeMenu()
            self.settingsWindow?.title = ui("Launchpad Plus Settings", "Настройки Launchpad Plus")
            self.store.changeLanguage()
        }
        store.openSettings = { [weak self] in self?.showSettings() }
        applyPreferences()
        observePreferences()

        // Stay out of the way when started at login; otherwise open right away.
        let event = NSAppleEventManager.shared().currentAppleEvent
        let atLogin = event?.eventID == kAEOpenApplication
            && event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        if !atLogin { launcher.show() }
    }

    @objc private func terminated(_ notification: Notification) {
        store.refreshRunning()
    }

    @objc private func launched(_ notification: Notification) {
        store.refreshRunning()
        if let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
           let url = app.bundleURL { store.didLaunch(url) }
    }

    @objc private func activated(_ notification: Notification) {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              app.activationPolicy == .regular, let url = app.bundleURL else { return }
        store.recordActivation(url)
    }

    /// An app dropped on our Dock icon, or opened with Launchpad from Finder: add it and show where it landed.
    func application(_ application: NSApplication, open urls: [URL]) {
        guard !store.addApps(urls).isEmpty else { return }
        if !launcher.isVisible { launcher.show() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // Clicking the Dock icon toggles the launcher.
        launcher.toggle()
        return false
    }

    func applicationDidResignActive(_ notification: Notification) {
        launcher.hide()
    }

    func applicationWillTerminate(_ notification: Notification) { store.backupNow() }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    // MARK: Preferences

    func applyPreferences() {
        let prefs = Preferences.shared
        hotKey.register(prefs.hotKey)
        hotCorner.update(prefs.hotCorner)
        if prefs.pinchEnabled {
            let devices = PinchDetector.start(fingers: prefs.pinchFingers) { [weak self] in
                guard let self, !self.launcher.isVisible else { return }
                self.launcher.show()
            }
            if devices <= 0 { NSLog("Pinch gesture unavailable (devices: \(devices))") }
        } else {
            PinchDetector.stop()
        }
    }

    private func observePreferences() {
        withObservationTracking {
            let prefs = Preferences.shared
            _ = (prefs.hotKey, prefs.hotCorner, prefs.pinchEnabled, prefs.pinchFingers)
        } onChange: { [weak self] in
            DispatchQueue.main.async { [weak self] in
                self?.applyPreferences()
                self?.observePreferences()
            }
        }
    }

    // MARK: Windows & menu

    @objc func showSettings() {
        if settingsWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 610),
                                  styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.delegate = self
            window.title = ui("Launchpad Plus Settings", "Настройки Launchpad Plus")
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: SettingsView(store: store, hotKey: hotKey))
            window.center()
            settingsWindow = window
        }
        if let settingsWindow { launcher.presentSettings(settingsWindow) }
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === settingsWindow else { return }
        launcher.detachSettings()
    }

    @objc func showLauncher() { launcher.show() }

    private func makeMenu() -> NSMenu {
        let main = NSMenu()
        let appItem = NSMenuItem()
        main.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: ui("About Launchpad Plus", "О программе Launchpad Plus"), action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: ui("Settings…", "Настройки…"), action: #selector(showSettings), keyEquivalent: ",")
        appMenu.addItem(withTitle: ui("Show Launchpad Plus", "Показать Launchpad Plus"), action: #selector(showLauncher), keyEquivalent: "l")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: ui("Hide Launchpad Plus", "Скрыть Launchpad Plus"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: ui("Quit Launchpad Plus", "Завершить Launchpad Plus"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        let editItem = NSMenuItem()
        main.addItem(editItem)
        let editMenu = NSMenu(title: ui("Edit", "Правка"))
        editMenu.addItem(withTitle: ui("Cut", "Вырезать"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: ui("Copy", "Скопировать"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: ui("Paste", "Вставить"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: ui("Select All", "Выбрать всё"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu

        let windowItem = NSMenuItem()
        main.addItem(windowItem)
        let windowMenu = NSMenu(title: ui("Window", "Окно"))
        windowMenu.addItem(withTitle: ui("Close", "Закрыть"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowItem.submenu = windowMenu
        return main
    }
}

if let i = CommandLine.arguments.firstIndex(of: "--render-screenshots"), i + 1 < CommandLine.arguments.count {
    let folder = URL(fileURLWithPath: CommandLine.arguments[i + 1])
    MainActor.assumeIsolated { Screenshots.render(to: folder) }
    exit(0)
}

let app = NSApplication.shared
guard MainActor.assumeIsolated({ LegacyImport.prepare() }) else { exit(0) }
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
