import AppKit
import Security
import CryptoKit
import Compression

/// Physical keys shared by English QWERTY and Russian ЙЦУКЕН.
enum KeyboardLayout {
    private static let english = "qwertyuiop[]asdfghjkl;'zxcvbnm,."
    private static let russian = "йцукенгшщзхъфывапролджэячсмитьбю"
    private static let toEnglish = Dictionary(uniqueKeysWithValues: zip(russian, english))
    private static let toRussian = Dictionary(uniqueKeysWithValues: zip(english, russian))

    static func queries(_ input: String) -> [String] {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !text.isEmpty else { return [] }
        let letters = text.filter(\.isLetter)
        guard let first = letters.first else { return [text] }
        let map = toEnglish[first] != nil ? toEnglish : toRussian
        guard letters.allSatisfy({ map[$0] != nil }) else { return [text] }
        return [text, String(text.map { map[$0] ?? $0 })]
    }
}

/// Build spoken-name variants once per scan, never on a keystroke.
private enum RussianNames {
    private static let words: [String: String] = [
        "telegram": "телеграм", "photoshop": "фотошоп", "safari": "сафари",
        "adobe": "адоб", "illustrator": "иллюстратор", "lightroom": "лайтрум",
        "premiere": "премьер", "after": "афтер", "effects": "эффектс", "acrobat": "акробат",
        "figma": "фигма", "canva": "канва", "sketch": "скетч", "blender": "блендер",
        "chrome": "хром", "google": "гугл", "firefox": "фаерфокс", "vivaldi": "вивальди",
        "edge": "эдж", "brave": "брейв", "yandex": "яндекс", "browser": "браузер",
        "discord": "дискорд", "whatsapp": "ватсап", "slack": "слак", "zoom": "зум",
        "skype": "скайп", "teams": "тимс", "spotify": "спотифай", "steam": "стим",
        "notion": "ноушен", "obsidian": "обсидиан", "chatgpt": "чатгпт",
        "claude": "клод", "codex": "кодекс", "cursor": "курсор", "xcode": "икскод",
        "github": "гитхаб", "docker": "докер", "code": "код", "visual": "вижуал",
        "studio": "студио", "microsoft": "майкрософт", "word": "ворд", "excel": "эксель",
        "powerpoint": "пауэрпоинт", "outlook": "аутлук", "pages": "пейджес",
        "keynote": "кейноут", "numbers": "намберс", "lite": "лайт", "pro": "про",
        "anydesk": "энидеск", "capcut": "капкат", "launchpad": "лаунчпад"
    ]
    private static let alternatives = [
        "telegram": ["телеграмм"], "whatsapp": ["вотсап", "вацап"],
        "firefox": ["файрфокс"], "chatgpt": ["чат жпт", "чат джипити", "чат гпт"],
        "notion": ["ноушн"], "claude": ["клауд"], "adobe": ["адоби"]
    ]

    static func variants(_ name: String, _ original: String) -> [String] {
        var result = Set<String>()
        for title in Set([name.lowercased(), original.lowercased()]) {
            guard title.contains(where: { $0.isASCII && $0.isLetter }) else { continue }
            let tokens = title.split { !$0.isLetter && !$0.isNumber }.map(String.init)
            let spoken = tokens.map { token -> String in
                if let aliases = alternatives[token] { result.formUnion(aliases) }
                if let known = words[token] { return known }
                return token.applyingTransform(.latinToCyrillic, reverse: false) ?? token
            }
            result.insert(spoken.joined(separator: " "))
            result.insert(spoken.joined())
        }
        return result.filter { !$0.isEmpty }.sorted()
    }
}

/// An installed application found on disk.
struct AppInfo: Identifiable, Hashable {
    let id: String          // absolute path, stable across launches
    let name: String
    let url: URL
    let bundleID: String?
    let added: Date
    let spokenNames: [String]
    let isBuiltIn: Bool
    let originalName: String
    let iconRevision: String

    func matches(_ queries: [String]) -> Bool {
        queries.isEmpty || queries.contains { name.localizedCaseInsensitiveContains($0) || originalName.localizedCaseInsensitiveContains($0) || matchesSpokenName($0) }
    }

    func matchesTypo(_ queries: [String], aliases: [String] = []) -> Bool {
        queries.contains { q in
            guard q.count >= 4 else { return false }
            return ([name, originalName] + spokenNames + aliases).contains { TypoSearch.matches(q, $0) }
        }
    }

    func matchesSpokenName(_ query: String) -> Bool {
        query.count >= 3 && spokenNames.contains { $0.contains(query) }
    }
}

struct Installation: Codable, Equatable {
    let bundleID: String?
    var discovered: Date?
}

struct Folder: Codable, Hashable {
    var id: UUID
    var name: String
    var apps: [String]      // app paths
}

/// One slot in the top-level grid: either an app or a folder of apps.
enum LayoutEntry: Codable, Hashable, Identifiable {
    case app(String)
    case folder(Folder)

    var id: String {
        switch self {
        case .app(let path): path
        case .folder(let folder): "folder:" + folder.id.uuidString
        }
    }

    var folder: Folder? {
        if case .folder(let folder) = self { return folder }
        return nil
    }
}

enum AppScanner {
    // System bundles can return under /Applications after reinstallation.
    // An identifier alone is insufficient for a bundle on a writable volume.
    private static let systemIDs: Set<String> = [
        "com.apple.AboutThisMacLauncher", "com.apple.ActivityMonitor", "com.apple.AddressBook",
        "com.apple.AppStore", "com.apple.Automator", "com.apple.BluetoothFileExchange",
        "com.apple.Chess", "com.apple.ColorSyncUtility", "com.apple.Console",
        "com.apple.DVDPlayer", "com.apple.DeskCam", "com.apple.Dictionary",
        "com.apple.DigitalColorMeter", "com.apple.DirectoryUtility", "com.apple.DiskUtility",
        "com.apple.ExpansionSlotUtility", "com.apple.FaceTime", "com.apple.FolderActionsSetup",
        "com.apple.FontBook", "com.apple.GenerativePlaygroundApp", "com.apple.Home",
        "com.apple.IPAInstaller", "com.apple.Image_Capture", "com.apple.Magnifier",
        "com.apple.Maps", "com.apple.MigrateAssistant", "com.apple.MobileSMS",
        "com.apple.Music", "com.apple.Notes", "com.apple.Passwords",
        "com.apple.PhotoBooth", "com.apple.Photos", "com.apple.Preview",
        "com.apple.QuickTimePlayerX", "com.apple.Safari", "com.apple.ScreenContinuity",
        "com.apple.ScreenSharing", "com.apple.ScriptEditor2", "com.apple.Stickies",
        "com.apple.SystemProfiler", "com.apple.TV", "com.apple.Terminal",
        "com.apple.TextEdit", "com.apple.Ticket-Viewer", "com.apple.VoiceMemos",
        "com.apple.VoiceOverUtility", "com.apple.airport.airportutility", "com.apple.appleseed.FeedbackAssistant",
        "com.apple.apps.launcher", "com.apple.archiveutility", "com.apple.audio.AudioMIDISetup",
        "com.apple.backup.launcher", "com.apple.calculator", "com.apple.campo",
        "com.apple.clock", "com.apple.exposelauncher", "com.apple.findmy",
        "com.apple.freeform", "com.apple.games", "com.apple.grapher",
        "com.apple.helpviewer", "com.apple.iBooksX", "com.apple.iCal",
        "com.apple.journal", "com.apple.keychainaccess", "com.apple.mail",
        "com.apple.mobilephone", "com.apple.news", "com.apple.podcasts",
        "com.apple.printcenter", "com.apple.reminders", "com.apple.screenshot.launcher",
        "com.apple.shortcuts", "com.apple.siri.launcher", "com.apple.stocks",
        "com.apple.systempreferences", "com.apple.weather", "com.apple.wifi.diagnostics",
    ]

    private static func builtIn(_ path: String, identifier: String?) -> Bool {
        guard let identifier, identifier.hasPrefix("com.apple.") else { return false }
        if path.hasPrefix("/System/Applications/") ||
            path.hasPrefix("/System/Library/CoreServices/") ||
            path.hasPrefix("/System/Volumes/Preboot/Cryptexes/App/System/Applications/") ||
            path.hasPrefix("/System/Cryptexes/App/System/Applications/") { return true }
        guard systemIDs.contains(identifier) else { return false }
        var code: SecStaticCode?
        var requirement: SecRequirement?
        let rule = "anchor apple and identifier \"\(identifier)\""
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess,
              let code, SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess,
              let requirement else { return false }
        return SecStaticCodeCheckValidity(code, [], requirement) == errSecSuccess
    }

    static let roots: [String] = [
        "/Applications",
        "/Applications/Utilities",
        "/System/Applications",
        "/System/Applications/Utilities",
        "/System/Library/CoreServices/Applications",
        NSHomeDirectory() + "/Applications",
    ]

    /// Apps that live in the scanned folders but aren't useful to launch.
    static let hidden: Set<String> = [
        "/System/Library/CoreServices/Applications/Archive Utility.app",
        "/System/Library/CoreServices/Applications/Ticket Viewer.app",
        "/System/Library/CoreServices/Applications/Expansion Slot Utility.app",
        "/System/Library/CoreServices/Applications/Wireless Diagnostics.app",
        "/System/Library/CoreServices/Applications/About This Mac.app",
    ]

    private static func localizedName(_ bundle: Bundle, language: String) -> String? {
        if language == "ru" && !bundle.localizations.contains(where: { $0 == "ru" || $0.hasPrefix("ru-") || $0 == "Russian" }) { return nil }
        for key in ["CFBundleDisplayName", "CFBundleName"] {
            let value = bundle.localizedString(forKey: key, value: nil, table: "InfoPlist",
                                               localizations: [Locale.Language(identifier: language)])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty && value != key && !value.contains("$(") { return value }
        }
        return nil
    }

    /// The app bundle at `url`, wherever it lives on disk. Nil if it isn't an app.
    static func app(at url: URL) -> AppInfo? {
        let path = url.resolvingSymlinksInPath().path
        guard url.pathExtension == "app", FileManager.default.fileExists(atPath: path) else { return nil }
        let bundle = Bundle(url: url)
        let language = InterfaceLanguage.current
        var name = bundle.flatMap { localizedName($0, language: language) }
            ?? (language == "ru" ? FileManager.default.displayName(atPath: url.path) : url.deletingPathExtension().lastPathComponent)
        if name.hasSuffix(".app") { name = String(name.dropLast(4)) }
        let dates = try? url.resourceValues(forKeys: [.addedToDirectoryDateKey, .creationDateKey, .contentModificationDateKey])
        let version = bundle?.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        let revision = "\(version)-\(dates?.contentModificationDate?.timeIntervalSince1970 ?? 0)"
        return AppInfo(id: path, name: name, url: URL(fileURLWithPath: path),
                       bundleID: bundle?.bundleIdentifier,
                       added: dates?.addedToDirectoryDate ?? dates?.creationDate ?? .distantPast,
                       spokenNames: RussianNames.variants(name, url.deletingPathExtension().lastPathComponent),
                       isBuiltIn: builtIn(path, identifier: bundle?.bundleIdentifier),
                       originalName: URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent,
                       iconRevision: revision)
    }

    static func scan() -> [AppInfo] {
        let fm = FileManager.default
        var seen = Set<String>()
        var result: [AppInfo] = []

        func add(_ url: URL) {
            let path = url.resolvingSymlinksInPath().path
            guard !hidden.contains(path), seen.insert(path).inserted else { return }
            if let info = Bundle(url: url)?.infoDictionary,
               (info["LSUIElement"] as? Bool == true || info["LSUIElement"] as? String == "1"),
               !path.hasPrefix("/Applications") {
                return // background-only system agents
            }
            if let app = app(at: url) { result.append(app) }
        }

        // Finder may flag the Safari link as hidden. Deduplicate by its resolved path.
        add(URL(fileURLWithPath: "/Applications/Safari.app"))
        for root in roots {
            guard let items = try? fm.contentsOfDirectory(at: URL(fileURLWithPath: root), includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { continue }
            for item in items {
                if item.pathExtension == "app" {
                    add(item)
                } else if (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
                          !roots.contains(item.path) {
                    // One level of app folders, e.g. /Applications/Adobe Photoshop/Photoshop.app
                    let nested = (try? fm.contentsOfDirectory(at: item, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
                    nested.filter { $0.pathExtension == "app" }.forEach(add)
                }
            }
        }
        // Our own app shouldn't appear in its own grid.
        let me = Bundle.main.bundleURL.resolvingSymlinksInPath().path
        return result.filter { $0.id != me }
    }
}

@MainActor
final class IconCache {
    static let shared = IconCache()
    private let cache = NSCache<NSString, CGImage>()
    // A displayed image may outlive eviction from NSCache. Reuse it instead
    // of allocating a second bitmap underneath a live SwiftUI cell.
    private let liveImages = NSMapTable<NSString, CGImage>.strongToWeakObjects()
    private var queued = Set<String>()
    private var revisions = [String: String]()
    private var generation = 0
    // Include the cache directory identity in the key. Writes that finish
    // after a manual reset cannot be mistaken for freshly rendered icons.
    private var epoch = ""
    private let renderQueue = DispatchQueue(label: "Launchpad.icons", qos: .utility)
    private let workers: OperationQueue = {
        let queue = OperationQueue()
        queue.qualityOfService = .utility
        queue.maxConcurrentOperationCount = 3
        return queue
    }()
    private let directory = URL.cachesDirectory.appending(path: "io.github.dmitry-pnrev.LaunchpadPlus/icons-v1")
    private nonisolated static let bytes = 512 * 512 * 4

    private init() {
        cache.totalCostLimit = 224 * Self.bytes
        prepareDirectory()
    }

    private func prepareDirectory() {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let attributes = try? FileManager.default.attributesOfItem(atPath: directory.path)
        epoch = (attributes?[.systemFileNumber] as? NSNumber)?.stringValue ?? UUID().uuidString
    }

    func updateInventory(_ apps: [AppInfo]) {
        let next = Dictionary(apps.map { ($0.id, $0.iconRevision) }, uniquingKeysWith: { a, _ in a })
        guard revisions != next else { return }
        for (path, revision) in revisions where next[path] != revision {
            cache.removeObject(forKey: path as NSString)
            liveImages.removeObject(forKey: path as NSString)
        }
        revisions = next
        renderQueue.async { [directory, epoch] in
            let live = Set(next.map { Self.filename($0.key, revision: epoch + "-" + $0.value) })
            let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
            for url in files where url.pathExtension == "icon" && !live.contains(url.lastPathComponent) {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    private func file(for path: String) -> URL {
        directory.appending(path: Self.filename(path, revision: epoch + "-" + (revisions[path] ?? "")))
    }

    nonisolated private static func filename(_ path: String, revision: String) -> String {
        let key = path + "\0" + revision
        let digest = SHA256.hash(data: Data(key.utf8))
        return digest.map { String(format: "%02x", $0) }.joined() + ".icon"
    }

    func icon(for path: String) -> CGImage {
        if let image = liveImages.object(forKey: path as NSString) { return image }
        let url = file(for: path)
        let image = autoreleasepool { Self.load(path, url: url, writer: renderQueue) }
        liveImages.setObject(image, forKey: path as NSString)
        cache.setObject(image, forKey: path as NSString, cost: Self.bytes)
        return image
    }

    func prewarm(_ paths: [String], completion: (@MainActor () -> Void)? = nil) {
        let token = generation
        for path in paths where liveImages.object(forKey: path as NSString) == nil && queued.insert(path).inserted {
            let url = file(for: path)
            let revision = revisions[path]
            workers.addOperation {
                let image = autoreleasepool { Self.load(path, url: url, writer: nil) }
                DispatchQueue.main.async {
                    guard token == self.generation else { return }
                    self.queued.remove(path)
                    guard self.revisions[path] == revision, self.liveImages.object(forKey: path as NSString) == nil else { return }
                    self.liveImages.setObject(image, forKey: path as NSString)
                    self.cache.setObject(image, forKey: path as NSString, cost: Self.bytes)
                }
            }
        }
        if let completion {
            workers.addBarrierBlock {
                DispatchQueue.main.async {
                    if self.generation == token { completion() }
                }
            }
        }
    }

    // Preserve the exact premultiplied device-RGB pixels, including alpha and shadow.
    nonisolated private static func load(_ path: String, url: URL, writer: DispatchQueue?) -> CGImage {
        let points: CGFloat = 256
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 512, pixelsHigh: 512,
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 2048, bitsPerPixel: 32)!
        rep.size = NSSize(width: points, height: points)
        if let data = try? Data(contentsOf: url, options: .mappedIfSafe), data.count > 32,
           data.prefix(32).elementsEqual(SHA256.hash(data: data.dropFirst(32))),
           data.withUnsafeBytes({ raw in
               compression_decode_buffer(rep.bitmapData!, bytes, raw.baseAddress!.advanced(by: 32)
                    .assumingMemoryBound(to: UInt8.self), data.count - 32, nil, COMPRESSION_LZFSE)
           }) == bytes { return rep.cgImage! }

        // A damaged or missing file is a cache miss. Always clear partial decoded pixels.
        memset(rep.bitmapData!, 0, bytes)
        let source = NSWorkspace.shared.icon(forFile: path)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        // The shadow fits inside the icon's built-in margin (macOS icons use 824 of 1024 points).
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
        shadow.shadowBlurRadius = points * 0.04
        shadow.shadowOffset = NSSize(width: 0, height: -points * 0.018)
        shadow.set()
        source.draw(in: NSRect(x: 0, y: 0, width: points, height: points))
        NSGraphicsContext.restoreGraphicsState()
        let pixels = Data(bytes: rep.bitmapData!, count: bytes)
        let save: @Sendable () -> Void = {
            guard let packed = try? (pixels as NSData).compressed(using: .lzfse) as Data else { return }
            let data = Data(SHA256.hash(data: packed)) + packed
            try? data.write(to: url, options: .atomic)
        }
        if let writer { writer.async(execute: save) } else { save() }
        return rep.cgImage!
    }

    func invalidate() {
        generation += 1
        workers.cancelAllOperations()
        cache.removeAllObjects()
        liveImages.removeAllObjects()
        queued.removeAll()
        let retired = directory.deletingLastPathComponent().appending(path: UUID().uuidString)
        try? FileManager.default.moveItem(at: directory, to: retired)
        prepareDirectory()
        renderQueue.async { try? FileManager.default.removeItem(at: retired) }
    }
}
