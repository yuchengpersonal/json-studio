import AppKit
import CoreServices

let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
func save(_ image: NSImage?, _ name: String) {
    guard let image, let data = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: data), let png = bitmap.representation(using: .png, properties: [:]) else { return }
    try? png.write(to: directory.appendingPathComponent(name + ".png"))
}
let identifier = "local.jsonstudio.mac"
var report: [String: Any] = [:]
report["systemSelectedBundleURL"] = NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier)?.path ?? "nil"
var records: [[String: Any]] = []
for app in NSWorkspace.shared.runningApplications where app.bundleIdentifier == identifier || app.localizedName == "JSON Studio" {
    let pid = app.processIdentifier
    var record: [String: Any] = ["pid": pid, "bundleIdentifier": app.bundleIdentifier ?? "nil", "bundleURL": app.bundleURL?.path ?? "nil", "executableURL": app.executableURL?.path ?? "nil", "finishedLaunching": app.isFinishedLaunching]
    if let launch = app.launchDate { record["launchDate"] = ISO8601DateFormatter().string(from: launch) }
    save(app.icon, "running-\(pid)")
    if let url = app.bundleURL {
        save(NSWorkspace.shared.icon(forFile: url.path), "workspace-\(pid)")
        if let bundle = Bundle(url: url) {
            record["version"] = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") ?? "nil"
            record["declaredIcon"] = bundle.object(forInfoDictionaryKey: "CFBundleIconFile") ?? "nil"
            save(bundle.url(forResource: "JSONStudioIcon", withExtension: "icns").flatMap { NSImage(contentsOf: $0) }, "bundled-\(pid)")
        }
    }
    records.append(record)
}
report["runningApplications"] = records
var error: Unmanaged<CFError>?
if let urls = LSCopyApplicationURLsForBundleIdentifier(identifier as CFString, &error)?.takeRetainedValue() as? [URL] {
    report["registeredBundles"] = urls.map { ["path": $0.path, "exists": FileManager.default.fileExists(atPath: $0.path)] }
}
let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
try data.write(to: directory.appendingPathComponent("report.json"))
print(String(decoding: data, as: UTF8.self))
