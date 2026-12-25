import SwiftUI
import CryptoKit

struct BackupSettings: Codable {
    let code: UInt32
    let modifiers: UInt
    let corner: String
    let pinch: Bool
    let fingers: Int
    let automatic: Bool
    let columns: Int
    let rows: Int
    let showNew: Bool?
    let clearNewOnLaunch: Bool?
    let newDays: Int?
    let showAppleBadge: Bool?
    let size: Double

    @MainActor init(_ prefs: Preferences) {
        code = prefs.hotKey.keyCode
        modifiers = prefs.hotKey.modifiers.rawValue
        corner = prefs.hotCorner.rawValue
        pinch = prefs.pinchEnabled
        fingers = prefs.pinchFingers
        automatic = prefs.autoGrid
        columns = prefs.columns
        rows = prefs.rows
        showNew = prefs.showNew
        clearNewOnLaunch = prefs.clearNewOnLaunch
        newDays = prefs.newDays
        showAppleBadge = prefs.showAppleBadge
        size = prefs.iconSize
    }

    @MainActor func apply(to prefs: Preferences) {
        prefs.hotKey = HotKeyCombo(keyCode: code, modifiers: .init(rawValue: modifiers))
        prefs.hotCorner = ScreenCorner(rawValue: corner) ?? .none
        prefs.pinchEnabled = pinch
        prefs.pinchFingers = fingers
        prefs.autoGrid = automatic
        prefs.columns = columns
        prefs.rows = rows
        prefs.showNew = showNew ?? true
        prefs.clearNewOnLaunch = clearNewOnLaunch ?? true
        let days = newDays ?? 7
        prefs.newDays = Preferences.newDurations.contains(days) ? days : 7
        prefs.showAppleBadge = showAppleBadge ?? true
        prefs.iconSize = size
    }
}

struct LauncherSnapshot: Codable {
    let version: Int
    let layout: [LayoutEntry]
    let tabs: [LauncherTab]
    let hidden: [String]
    let added: [String]
    let usage: [String: AppUsage]
    let settings: BackupSettings
    let choices: [String: String]?
    let automaticSorting: Bool?
    let hideBuiltIns: Bool?
    let installations: [String: Installation]?
    let extras: LauncherExtras?

    func validate() throws {
        guard version == 1, (4...12).contains(settings.columns), (3...8).contains(settings.rows),
              (48...128).contains(settings.size), [4, 5].contains(settings.fingers),
              ScreenCorner(rawValue: settings.corner) != nil, settings.code <= UInt16.max,
              Set(tabs.map(\.id)).count == tabs.count else { throw BackupError.invalid }
        for grid in [layout] + tabs.map(\.entries) {
            let paths = grid.flatMap { $0.folder?.apps ?? [$0.id] }
            guard Set(grid.map(\.id)).count == grid.count, Set(paths).count == paths.count,
                  paths.allSatisfy({ $0.hasPrefix("/") }) else { throw BackupError.invalid }
        }
    }
}

enum BackupError: LocalizedError {
    case invalid, rollback
    var errorDescription: String? {
        switch self {
        case .invalid: ui("The backup is damaged or incompatible with this version of Launchpad Plus.", "Копия повреждена или несовместима с этой версией Launchpad Plus.")
        case .rollback: ui("Could not save or roll back the layout. The previous version is in your backups.", "Не удалось записать раскладку и завершить откат. Предыдущая версия сохранена в резервных копиях.")
        }
    }
}

struct BackupFile: Identifiable {
    let url: URL
    let date: Date
    var id: URL { url }
    var title: String { date.formatted(date: .numeric, time: .standard) }
}

/// Small, self-contained files. The digest covers the exact payload, independent of JSON key order.
struct BackupArchive {
    let directory: URL
    private struct Envelope: Codable {
        let data: Data
        let checksum: Data
    }

    func files() throws -> [BackupFile] {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
        let urls = try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        return urls.compactMap { url -> BackupFile? in
            guard url.pathExtension == "lpbackup",
                  let stamp = Int64(url.deletingPathExtension().lastPathComponent),
                  let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                  values.isRegularFile == true, values.isSymbolicLink != true else { return nil }
            return BackupFile(url: url, date: Date(timeIntervalSince1970: Double(stamp) / 1000))
        }.sorted { $0.date > $1.date }
    }

    private func payload(_ file: BackupFile) throws -> Data {
        guard file.url.deletingLastPathComponent().standardizedFileURL.path == directory.standardizedFileURL.path,
              try file.url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else { throw BackupError.invalid }
        let raw = try Data(contentsOf: file.url)
        guard let envelope = try? JSONDecoder().decode(Envelope.self, from: raw),
              Data(SHA256.hash(data: envelope.data)) == envelope.checksum else { throw BackupError.invalid }
        return envelope.data
    }

    func read(_ file: BackupFile) throws -> LauncherSnapshot {
        let data = try payload(file)
        guard let snapshot = try? JSONDecoder().decode(LauncherSnapshot.self, from: data) else { throw BackupError.invalid }
        try snapshot.validate()
        return snapshot
    }

    func write(_ snapshot: LauncherSnapshot, force: Bool = false, now: Date = Date()) throws -> [BackupFile] {
        try snapshot.validate()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(snapshot)
        let history = try files()
        if !force, let latest = history.first, (try? payload(latest)) == data { return history }
        let envelope = Envelope(data: data, checksum: Data(SHA256.hash(data: data)))
        var stamp = Int64(now.timeIntervalSince1970 * 1000)
        while FileManager.default.fileExists(atPath: directory.appendingPathComponent("\(stamp).lpbackup").path) { stamp += 1 }
        let url = directory.appendingPathComponent("\(stamp).lpbackup")
        try encoder.encode(envelope).write(to: url, options: .atomic)
        let file = BackupFile(url: url, date: now)
        _ = try read(file)

        // Only prune our own timestamped snapshots, after confirming the new file is readable.
        let calendar = Calendar.current
        let cutoff = calendar.date(byAdding: .day, value: -29, to: calendar.startOfDay(for: now)) ?? now
        var days = Set<Date>()
        for (index, item) in ([file] + history).enumerated() {
            let firstOfDay = days.insert(calendar.startOfDay(for: item.date)).inserted
            if index >= 20 && !(firstOfDay && item.date >= cutoff) {
                try FileManager.default.removeItem(at: item.url)
            }
        }
        return try files()
    }
}

struct BackupPanel: View {
    let store: LaunchpadStore
    @Environment(\.dismiss) private var dismiss
    @State private var selected: BackupFile?
    @State private var restored = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(ui("Backups", "Резервные копии")).font(.title2.bold())
            Text(ui("Launchpad Plus automatically saves your layout, tabs, hidden apps, settings and usage history on this Mac. It keeps the latest 20 backups and one per day with changes for the last 30 days.", "Launchpad Plus автоматически сохраняет раскладку, вкладки, скрытые приложения, настройки и статистику на этом Mac. Хранятся 20 последних копий и по одной за дни с изменениями за последние 30 дней."))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button(ui("Back Up Now", "Создать копию")) { restored = false; store.backupNow(force: true) }
                Button(ui("Show in Finder", "Показать в Finder")) { store.showBackupDirectory() }
            }
            List(store.backups) { file in
                HStack {
                    Text(file.title).monospacedDigit()
                    Spacer()
                    Button(ui("Restore…", "Восстановить…")) { selected = file }.buttonStyle(.bordered)
                }
            }.frame(height: 240)
            HStack {
                if let error = store.backupError {
                    Text(error).foregroundStyle(.red).font(.caption)
                } else if restored {
                    Text(ui("Restored", "Восстановлено")).foregroundStyle(.green)
                }
                Spacer()
                Button(ui("Done", "Готово")) { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(22).frame(width: 510)
        .alert(ui("Restore backup?", "Восстановить копию?"), isPresented: Binding(
            get: { selected != nil }, set: { if !$0 { selected = nil } }
        ), presenting: selected) { file in
            Button(ui("Restore", "Восстановить"), role: .destructive) {
                store.restoreBackup(file)
                restored = store.backupError == nil
            }
            Button(ui("Cancel", "Отмена"), role: .cancel) {}
        } message: { file in
            Text(ui("Launchpad Plus will save the current state before restoring data from \(file.title). Removed apps will not be reinstalled.", "Будут применены данные за \(file.title). Сначала Launchpad Plus сохранит текущее состояние. Удалённые приложения не переустанавливаются."))
        }
    }
}
