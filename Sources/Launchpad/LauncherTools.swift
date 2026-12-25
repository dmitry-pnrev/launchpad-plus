import SwiftUI

// A single insertion, deletion, substitution or adjacent transposition.
// Short queries remain exact to avoid filling the grid with unrelated results.
enum TypoSearch {
    static func matches(_ query: String, _ text: String) -> Bool {
        guard query.count >= 4, query.count <= 64 else { return false }
        let q = Array(query)
        let name = text.lowercased()
        func near(_ token: Substring) -> Bool {
            abs(token.count - q.count) <= 1 && close(q, Array(token))
        }
        return near(name[...]) || name.split { !$0.isLetter && !$0.isNumber }.contains(where: near)
    }

    static func close(_ q: [Character], _ t: [Character]) -> Bool {
        guard abs(t.count - q.count) <= 1 else { return false }
        var i = 0
        while i < min(q.count, t.count), q[i] == t[i] { i += 1 }
        if q.count > t.count { return q.dropFirst(i + 1).elementsEqual(t.dropFirst(i)) }
        if t.count > q.count { return t.dropFirst(i + 1).elementsEqual(q.dropFirst(i)) }
        if q.dropFirst(i + 1).elementsEqual(t.dropFirst(i + 1)) { return true }
        return i + 1 < q.count && q[i] == t[i + 1] && q[i + 1] == t[i]
            && q.dropFirst(i + 2).elementsEqual(t.dropFirst(i + 2))
    }
}

struct SearchFieldIndex {
    let priority: Int
    let spoken: Bool
    private let name: String
    private let words: [Substring]
    private let initials: String
    private let tokens: [[Character]]

    init(_ text: String, priority: Int, spoken: Bool = false) {
        self.priority = priority
        self.spoken = spoken
        name = text.lowercased()
        words = name.split { $0 == " " || $0 == "-" || $0 == "." }
        initials = String(words.compactMap(\.first))
        let full = Array(name)
        let parts = name.split { !$0.isLetter && !$0.isNumber }
        tokens = [full] + parts.filter { $0.count != full.count }.map { Array($0) }
    }

    func score(_ q: String) -> Int? {
        if spoken && (q.count < 3 || !name.contains(q)) { return nil }
        if name == q { return 0 }
        if name.hasPrefix(q) { return 1 }
        if words.contains(where: { $0.hasPrefix(q) }) { return 2 }
        if initials.hasPrefix(q) { return 3 }
        return name.contains(q) ? 4 : nil
    }

    func near(_ q: [Character]) -> Bool {
        tokens.contains { TypoSearch.close(q, $0) }
    }
}

struct LauncherExtras: Codable, Equatable {
    var aliases: [String: String] = [:]
    var locked = false
}

extension LaunchpadStore {
    var locked: Bool { extras.locked }

    func setLocked(_ value: Bool) {
        if value {
            cancelDrag()
            cancelSelection()
            closeFolder()
            clearUndo()
            isEditing = false
            showingOrganizer = false
            tabDraft = nil
        }
        extras.locked = value
    }

    func aliases(for app: AppInfo) -> [String] {
        var result = (extras.aliases[app.id] ?? "").lowercased().split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let name = app.originalName.lowercased()
        if name == "telegram" { result.append("тг") }
        if name.contains("photoshop") { result.append("фш") }
        return result
    }

    func matches(_ app: AppInfo, queries: [String]) -> Bool {
        app.matches(queries) || queries.contains { q in aliases(for: app).contains { $0.contains(q) } } || app.matchesTypo(queries, aliases: aliases(for: app))
    }

    private func dialog(_ title: String, _ message: String, _ action: String) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: action)
        alert.addButton(withTitle: ui("Cancel", "Отмена"))
        alert.window.level = .popUpMenu
        return alert
    }

    func editAliases(_ app: AppInfo) {
        let alert = dialog(ui("Search aliases for “\(app.name)”", "Псевдонимы для «\(app.name)»"), ui("Separate aliases with commas. Clear the field to remove your custom aliases.", "Введите варианты через запятую. Очистите поле, чтобы удалить свои варианты."), ui("Save", "Сохранить"))
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 310, height: 24))
        field.stringValue = extras.aliases[app.id] ?? ""
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        if alert.runModal() == .alertFirstButtonReturn {
            let value = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            extras.aliases[app.id] = value.isEmpty ? nil : value
        }
    }

    func refreshRunning() {
        let paths = Set(NSWorkspace.shared.runningApplications.compactMap { app -> String? in
            guard !app.isTerminated else { return nil }
            return app.bundleURL?.resolvingSymlinksInPath().path
        })
        if paths != running { running = paths }
    }

    func scenario(_ tab: LauncherTab) -> [AppInfo] {
        tab.entries.flatMap { $0.folder?.apps ?? [$0.id] }.compactMap { apps[$0] }
    }

    func startScenario(_ tab: LauncherTab) {
        refreshRunning()
        let pending = scenario(tab).filter { !running.contains($0.id) }
        guard !pending.isEmpty else { return }
        for app in pending {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = false
            NSWorkspace.shared.openApplication(at: app.url, configuration: config) { _, error in
                if let error { NSLog("Launch failed: \(error.localizedDescription)") }
            }
        }
        dismiss?()
    }

    func quitApps(_ ids: Set<String>, restart: Bool = false) {
        let targets = NSWorkspace.shared.runningApplications.filter { app in
            guard app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
                  let path = app.bundleURL?.resolvingSymlinksInPath().path else { return false }
            return ids.contains(path) && apps[path] != nil && !app.isTerminated
        }
        guard !targets.isEmpty else { return }
        let names = targets.compactMap(\.localizedName).sorted().joined(separator: ", ")
        let alert = dialog(restart ? ui("Restart app?", "Перезапустить приложение?") : ui("Quit apps?", "Завершить приложения?"), names,
                           restart ? ui("Restart", "Перезапустить") : ui("Quit", "Завершить"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        if selecting { cancelSelection() }
        for target in targets {
            guard target.terminate(), restart else { continue }
            guard let url = target.bundleURL else { continue }
            Task { @MainActor in
                for _ in 0..<150 {
                    if target.isTerminated {
                        do { _ = try await NSWorkspace.shared.openApplication(at: url, configuration: .init()) }
                        catch { NSLog("Restart failed: \(error.localizedDescription)") }
                        return
                    }
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }
        }
    }
}
