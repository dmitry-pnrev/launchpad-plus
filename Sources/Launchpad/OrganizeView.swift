import SwiftUI

struct OrganizeOverlay: View {
    let store: LaunchpadStore
    @State private var keepExisting = true
    @State private var draft = OrganizationDraft()
    @State private var selected: UUID?
    @State private var error: String?
    @State private var target = ""

    private var current: Folder? { draft.folders.first { $0.id == selected } }

    var body: some View {
        ZStack {
            Color.black.opacity(0.25).onTapGesture { close() }
            VStack(alignment: .leading, spacing: 15) {
                Text(ui("Organize into Folders", "Разложить по папкам")).font(.title.bold())
                Toggle(ui("Keep existing folders", "Сохранить существующие папки"), isOn: $keepExisting)
                    .toggleStyle(.switch).onChange(of: keepExisting) { _, _ in rebuild() }
                Text(ui("Drag apps between folders. Changing modes will recalculate suggestions.", "Перетащите приложения между папками. При смене режима предложения будут рассчитаны заново."))
                    .foregroundStyle(.secondary)
                HStack(spacing: 16) {
                    VStack {
                        destination(nil, ui("No Folder", "Без папки"), draft.loose.count)
                        ScrollView {
                            VStack(spacing: 3) {
                                ForEach(draft.folders, id: \.id) { folder in
                                    destination(folder.id, folder.name, folder.apps.count)
                                }
                            }
                        }
                        Button(ui("＋ New Folder", "＋ Новая папка")) {
                            let folder = Folder(id: UUID(), name: ui("New Folder", "Новая папка"), apps: [])
                            draft.folders.append(folder)
                            selected = folder.id
                        }
                    }.frame(width: 235)
                    Divider()
                    VStack(alignment: .leading) {
                        if let folder = current {
                            TextField(ui("Folder name", "Название папки"), text: Binding(get: {
                                draft.folders.first { $0.id == folder.id }?.name ?? ""
                            }, set: { value in
                                if let i = draft.folders.firstIndex(where: { $0.id == folder.id }) {
                                    draft.folders[i].name = value
                                }
                            })).font(.headline)
                            HStack {
                                Menu(ui("Merge with…", "Объединить с…")) {
                                    ForEach(draft.folders.filter { $0.id != folder.id }, id: \.id) { other in
                                        Button(other.name) { merge(folder, into: other.id) }
                                    }
                                }.disabled(draft.folders.count < 2)
                                Button(ui("Exclude Folder", "Исключить папку")) { merge(folder, into: nil) }
                            }
                        } else {
                            Text(ui("Apps without a folder", "Останутся без папки")).font(.headline)
                        }
                        ScrollView {
                            LazyVStack {
                                ForEach(current?.apps ?? draft.loose, id: \.self) { path in
                                    appRow(path)
                                }
                            }
                        }
                    }.frame(maxWidth: .infinity)
                }.frame(maxHeight: 390)
                if let error { Text(error).foregroundStyle(.orange) }
                HStack {
                    Text(ui("No folder — \(draft.loose.count)", "Без папки — \(draft.loose.count)")).foregroundStyle(.secondary)
                    Spacer()
                    Button(ui("Cancel", "Отмена")) { close() }.keyboardShortcut(.cancelAction)
                    Button(ui("Organize", "Разложить")) {
                        if store.applyOrganization(draft, keepExistingFolders: keepExisting) { close() }
                        else { error = store.backupError ?? ui("Could not apply sorting", "Не удалось применить сортировку") }
                    }.keyboardShortcut(.defaultAction).buttonStyle(.glassProminent)
                        .disabled((draft.folders.allSatisfy { $0.apps.isEmpty } && draft.edits.isEmpty)
                            || draft.folders.contains { !$0.apps.isEmpty && $0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
                }
            }
            .padding(26).frame(maxWidth: 810)
            .launchpadGlass(.regular, in: .rect(cornerRadius: 30))
            .environment(\.colorScheme, .dark).padding(20)
        }.onAppear(perform: rebuild)
    }

    private func destination(_ id: UUID?, _ name: String, _ count: Int) -> some View {
        let key = id?.uuidString ?? "loose"
        return Button { selected = id } label: {
            HStack {
                Image(systemName: id == nil ? "square.grid.2x2" : "folder")
                Text(name).lineLimit(1)
                Spacer()
                Text(String(count)).foregroundStyle(.secondary)
            }.padding(8).background(.white.opacity(target == key ? 0.32 : selected == id ? 0.16 : 0),
                                    in: RoundedRectangle(cornerRadius: 9)).contentShape(Rectangle())
        }.buttonStyle(.plain)
        .dropDestination(for: String.self) { paths, _ in
            draft.move(paths, to: id)
            return true
        } isTargeted: { over in
            if over { target = key } else if target == key { target = "" }
        }
    }

    private func appRow(_ path: String) -> some View {
        HStack {
            Image(decorative: IconCache.shared.icon(for: path), scale: 2).resizable().frame(width: 32, height: 32).appleBadge(store.apps[path], size: 32)
            Text(store.apps[path]?.name ?? path).lineLimit(1)
            Spacer()
            if selected == nil && draft.uncertain.contains(path) {
                Text(ui("Review", "Проверить")).font(.caption).foregroundStyle(.secondary)
            }
            Menu {
                if selected != nil { Button(ui("No Folder", "Без папки")) { draft.move([path], to: nil) } }
                ForEach(draft.folders.filter { $0.id != selected }, id: \.id) { folder in
                    Button(folder.name) { draft.move([path], to: folder.id) }
                }
            } label: { Image(systemName: "arrow.right") }.fixedSize().help(ui("Move", "Переместить"))
        }.padding(.horizontal, 4).contentShape(Rectangle()).draggable(path)
    }

    private func merge(_ folder: Folder, into id: UUID?) {
        draft.move(folder.apps, to: id)
        draft.folders.removeAll { $0.id == folder.id }
        selected = id
    }

    private func rebuild() {
        draft = store.organizationDraft(keep: keepExisting)
        selected = draft.folders.first?.id
        error = nil
    }

    private func close() { withAnimation(.spring(duration: 0.3)) { store.showingOrganizer = false } }
}

/// Lets you pick apps to put into a folder.
struct AddAppsPicker: View {
    let store: LaunchpadStore
    let folderID: UUID
    let done: () -> Void
    @State private var filter = ""

    var body: some View {
        let inFolder = Set(store.openFolder?.apps ?? [])
        let excluded = store.activeTab.map { store.unavailablePaths(for: $0.id) } ?? []
        let queries = KeyboardLayout.queries(filter)
        let candidates = store.apps.values
            .filter { !inFolder.contains($0.id) && !excluded.contains($0.id) }
            .filter { store.matches($0, queries: queries) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }

        VStack(spacing: 12) {
            HStack {
                TextField(ui("Search apps", "Поиск приложений"), text: $filter)
                    .textFieldStyle(.roundedBorder)
                Button(ui("Done", "Готово"), action: done)
                    .buttonStyle(.glassProminent)
            }
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(84), spacing: 4), count: 6), spacing: 4) {
                    ForEach(candidates) { app in
                        Button {
                            withAnimation(.spring(duration: 0.3)) { store.addToFolder(folderID, app: app.id) }
                        } label: {
                            VStack(spacing: 4) {
                                Image(decorative: IconCache.shared.icon(for: app.id), scale: 2)
                                    .resizable()
                                    .frame(width: 44, height: 44).appleBadge(app, size: 44)
                                Text(app.name)
                                    .font(.system(size: 11))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            .frame(width: 84, height: 74)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(ui("Add “\(app.name)”", "Добавить «\(app.name)»"))
                    }
                }
            }
            .scrollIndicators(.never)
            .frame(height: 240)
        }
    }
}

/// Shown briefly after organizing, with an Undo button.
struct UndoToast: View {
    let store: LaunchpadStore

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            Text(store.undoMessage)
            Button(ui("Undo", "Отменить")) {
                withAnimation(.spring(duration: 0.4)) { store.undoOrganization() }
            }
            .buttonStyle(.glass)
        }
        .font(.system(size: 13, weight: .medium))
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .launchpadGlass(.regular, in: .capsule)
        .environment(\.colorScheme, .dark)
        .task {
            do { try await Task.sleep(for: .seconds(10)) } catch { return }
            withAnimation { store.clearUndo() }
        }
    }
}
