import Foundation

let fm = FileManager.default
let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
defer { try? fm.removeItem(at: base) }
let old = base.appendingPathComponent("Launchpad")
let new = base.appendingPathComponent("Launchpad Plus")
try fm.createDirectory(at: old.appendingPathComponent("Backups"), withIntermediateDirectories: true)
let files = ["layout.json", "tabs.json", "Backups/1234.lpbackup"]
for name in files { try Data("[{}]".utf8).write(to: old.appendingPathComponent(name)) }
try Data("private".utf8).write(to: old.appendingPathComponent("unrelated"))
try LegacyImport.importFiles(from: old, to: new)
for name in files {
    let data = try Data(contentsOf: new.appendingPathComponent(name))
    let original = try Data(contentsOf: old.appendingPathComponent(name))
    precondition(data == original)
}
precondition(!fm.fileExists(atPath: new.appendingPathComponent("unrelated").path))
func reject(_ location: URL) {
    do {
        try LegacyImport.importFiles(from: old, to: location)
        fatalError("Unexpected overwrite or unsafe copy")
    } catch {}
}
reject(new)
let bad = base.appendingPathComponent("Rejected")
try Data("invalid".utf8).write(to: old.appendingPathComponent("layout.json"))
reject(bad)
precondition(!fm.fileExists(atPath: bad.path))
try fm.removeItem(at: old.appendingPathComponent("layout.json"))
try fm.createSymbolicLink(at: old.appendingPathComponent("layout.json"), withDestinationURL: old.appendingPathComponent("tabs.json"))
reject(bad)
precondition(!fm.fileExists(atPath: bad.path))
precondition(!LegacyImport.keys.contains("NSWindow Frame"))
print("Import tests passed")

let suite = "LaunchpadPlusTests." + UUID().uuidString
let isolated = UserDefaults(suiteName: suite)!
defer { isolated.removePersistentDomain(forName: suite) }
let language = InterfaceLanguage(defaults: isolated)
precondition(language.code == "en")
precondition(!LegacyImport.keys.contains("interfaceLanguage"))
var changes = 0
language.onChange = { changes += 1 }
language.code = "ru"
language.code = "ru"
precondition(changes == 1 && InterfaceLanguage(defaults: isolated).code == "ru")
language.code = "en"
precondition(changes == 2 && InterfaceLanguage(defaults: isolated).code == "en")
isolated.set("unknown", forKey: "interfaceLanguage")
precondition(InterfaceLanguage(defaults: isolated).code == "en")
print("Language tests passed")
