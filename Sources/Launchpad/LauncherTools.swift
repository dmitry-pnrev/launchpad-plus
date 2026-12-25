import SwiftUI

// A single insertion, deletion, substitution or adjacent transposition.
// Short queries remain exact to avoid filling the grid with unrelated results.
enum TypoSearch {
    static func matches(_ query: String, _ text: String) -> Bool {
        guard query.count >= 4, query.count <= 64 else { return false }
        let q = Array(query)
        let name = text.lowercased()
        func near(_ token: Substring) -> Bool {
            guard abs(token.count - q.count) <= 1 else { return false }
            let t = Array(token)
            var i = 0
            while i < min(q.count, t.count), q[i] == t[i] { i += 1 }
            if q.count > t.count { return q.dropFirst(i + 1).elementsEqual(t.dropFirst(i)) }
            if t.count > q.count { return t.dropFirst(i + 1).elementsEqual(q.dropFirst(i)) }
            if q.dropFirst(i + 1).elementsEqual(t.dropFirst(i + 1)) { return true }
            return i + 1 < q.count && q[i] == t[i + 1] && q[i + 1] == t[i]
                && q.dropFirst(i + 2).elementsEqual(t.dropFirst(i + 2))
        }
        return near(name[...]) || name.split { !$0.isLetter && !$0.isNumber }.contains(where: near)
    }
}

struct LauncherExtras: Codable, Equatable {
    var favorites: [String] = []
    var aliases: [String: String] = [:]
    var locked = false
    var showFavorites = true
    var favoriteSize = 44.0
}

extension LaunchpadStore {
    var locked: Bool { extras.locked }
    var favorites: [AppInfo] { extras.favorites.compactMap { apps[$0] } }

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

    func toggleFavorite(_ id: String) {
        guard !locked, apps[id] != nil else { return }
        if extras.favorites.contains(id) { extras.favorites.removeAll { $0 == id } }
        else { extras.favorites.append(id) }
    }

    func reorderFavorite(_ id: String, over target: String) {
        guard !locked, id != target, let from = extras.favorites.firstIndex(of: id),
              let to = extras.favorites.firstIndex(of: target) else { return }
        var paths = extras.favorites
        paths.insert(paths.remove(at: from), at: to)
        extras.favorites = paths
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
        alert.addButton(withTitle: "Отмена")
        alert.window.level = .popUpMenu
        return alert
    }

    func editAliases(_ app: AppInfo) {
        let alert = dialog("Псевдонимы для «\(app.name)»", "Введите варианты через запятую. Очистите поле, чтобы удалить свои варианты.", "Сохранить")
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
        let alert = dialog(restart ? "Перезапустить приложение?" : "Завершить приложения?", names,
                           restart ? "Перезапустить" : "Завершить")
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

struct FavoritesBar: View {
    let store: LaunchpadStore
    let width: CGFloat
    var body: some View {
        let size = CGFloat(store.extras.favoriteSize)
        let items = store.favorites
        HStack(spacing: 0) {
            if store.locked {
                Label("Избранное", systemImage: "star.fill")
                    .help("Чтобы добавлять приложения, отключите блокировку расположения в настройках.")
            } else {
                Menu {
                    Section("Добавить в избранное") {
                        ForEach(store.apps.values.filter { !store.extras.favorites.contains($0.id) }
                            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) { app in
                            Button(app.name) { store.toggleFavorite(app.id) }
                        }
                    }
                } label: {
                    HStack(spacing: 7) {
                        Label("Избранное", systemImage: "star.fill")
                        Image(systemName: "plus.circle")
                    }
                    .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Добавить приложение в избранное")
            }
            if !items.isEmpty {
                Divider().frame(height: size * 0.65).padding(.leading, 12)
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(items) { app in
                            Button { store.launch(app) } label: {
                                Image(nsImage: IconCache.shared.icon(for: app.id)).resizable()
                                    .frame(width: size, height: size)
                                    .overlay(alignment: .bottom) {
                                        if store.running.contains(app.id) {
                                            Circle().fill(.white).frame(width: 4, height: 4).offset(y: 3)
                                        }
                                    }
                            }.buttonStyle(.plain).help(app.name)
                            .contextMenu { AppMenu(store: store, app: app, folderID: nil) }
                            .modifier(FavoriteDrag(store: store, id: app.id))
                        }
                    }.padding(.horizontal, 10).padding(.vertical, 7)
                }
                .scrollIndicators(.hidden)
                .frame(width: min(max(0, width - 150), CGFloat(items.count) * (size + 8) + 12), height: size + 14)
            }
        }
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(.white)
        .padding(.leading, 14)
        .padding(.trailing, items.isEmpty ? 14 : 0)
        .frame(height: items.isEmpty ? 36 : size + 14)
        .launchpadGlass(.regular, in: .rect(cornerRadius: 22))
        .onHover { store.overFavorites = $0 }
        .onDisappear { store.overFavorites = false }
    }
}

private struct FavoriteDrag: ViewModifier {
    let store: LaunchpadStore
    let id: String
    @ViewBuilder func body(content: Content) -> some View {
        if store.locked { content }
        else {
            content.draggable(id).dropDestination(for: String.self) { paths, _ in
                guard let first = paths.first, store.extras.favorites.contains(first) else { return false }
                store.reorderFavorite(first, over: id)
                return true
            }
        }
    }
}
