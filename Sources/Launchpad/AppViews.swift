import SwiftUI

enum AppOrder: String, CaseIterable {
    case manual, newest, frequent, recent, running

    var label: String {
        switch self {
        case .manual: ui("My Order", "Мой порядок")
        case .newest: ui("Newest", "Новые")
        case .frequent: ui("Frequent", "Частые")
        case .recent: ui("Recent", "Недавние")
        case .running: ui("Running", "Запущенные")
        }
    }
}

struct AppUsage: Codable, Equatable {
    var count = 0
    var last = Date.distantPast
}

struct OrderBar: View {
    let store: LaunchpadStore

    var body: some View {
        if store.showHidden {
            HStack(spacing: 12) {
                Label(ui("Hidden apps", "Скрытые приложения"), systemImage: "eye.slash")
                if !store.hiddenItems.isEmpty {
                    Button(ui("Unhide All", "Вернуть все")) { store.unhideAll() }.buttonStyle(.glass)
                }
                Button(ui("Done", "Готово")) { store.toggleHidden() }.buttonStyle(.glass)
            }.foregroundStyle(.white)
        } else {
            HStack(spacing: 2) {
                ForEach(AppOrder.allCases, id: \.self) { order in
                    Button { store.setOrder(order) } label: {
                        Text(order.label).font(.system(size: 12, weight: .medium))
                            .padding(.horizontal, 12).frame(height: 26)
                            .background(.white.opacity(order == store.order ? 0.24 : 0), in: Capsule())
                            .contentShape(Capsule())
                    }.buttonStyle(.plain)
                }
            }
            .padding(3).foregroundStyle(.white)
            .launchpadGlass(.regular, in: .capsule)
        }
    }
}

enum TerminalAction {
    // Terminal receives one shell argument, even for paths containing quotes or metacharacters.
    static func command(for url: URL) -> String? {
        let path = url.path
        guard url.isFileURL, path.hasPrefix("/"), url.pathExtension == "app",
              path.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        return "sudo /usr/bin/xattr -r -d com.apple.quarantine '" +
            path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func script(for command: String) -> String {
        let literal = command.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return """
        tell application id "com.apple.Terminal"
            activate
            do script "\(literal)"
        end tell
        """
    }

    @MainActor static func confirm(_ app: AppInfo) {
        let url = app.url
        guard url.resolvingSymlinksInPath().path == app.id,
              Bundle(url: url)?.executableURL != nil, let command = command(for: url) else {
            showError(ui("Could not verify the app path.", "Не удалось проверить путь к приложению."))
            return
        }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = ui("Unblock “\(app.name)”?", "Разблокировать «\(app.name)»?")
        alert.informativeText = "\(url.path)\n\n" + ui(
            "Terminal will remove the quarantine attribute from the app and its contents. This bypasses Gatekeeper for this download. Continue only if you trust the source. Enter your administrator password only in Terminal.",
            "Терминал удалит метку карантина у приложения и его содержимого. Это обходит проверку Gatekeeper для этой загрузки. Продолжайте только если доверяете источнику. Пароль администратора вводится только в Терминале.")
        alert.addButton(withTitle: ui("Cancel", "Отмена"))
        alert.addButton(withTitle: ui("Open Terminal", "Открыть Терминал")).hasDestructiveAction = true
        alert.window.level = .popUpMenu
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        guard url.resolvingSymlinksInPath().path == app.id,
              let action = NSAppleScript(source: script(for: command)) else {
            showError(ui("Could not prepare the command.", "Не удалось подготовить команду."))
            return
        }
        var error: NSDictionary?
        action.executeAndReturnError(&error)
        if let error { showError(error[NSAppleScript.errorMessage] as? String ?? ui("Could not open Terminal.", "Не удалось открыть Терминал.")) }
    }

    @MainActor private static func showError(_ message: String) {
        let alert = NSAlert()
        alert.messageText = message
        alert.window.level = .popUpMenu
        alert.runModal()
    }
}
