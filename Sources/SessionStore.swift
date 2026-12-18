import Foundation

struct WorkspaceDraft: Codable {
    let text: String
    let filePath: String?
    let savedText: String
    let format: InputFormat
    let modifiedAt: Date
    var resultDraft: String? = nil
    var resultFormat: InputFormat? = nil
}

struct WorkspaceEditorLocation: Codable {
    var range = NSRange(location: 0, length: 0)
    var x = 0.0
    var y = 0.0
}

struct WorkspaceTabRecord: Codable {
    let id: UUID
    var revision = UUID()
    var name: String
    var draft: WorkspaceDraft
    var reading: Bool
    var source = WorkspaceEditorLocation()
    var result = WorkspaceEditorLocation()
    var resultFocused = false
    var collapsed: Set<String> = []
    var collapsedStrings: Set<String> = []

    var hasEdits: Bool { draft.text != draft.savedText }
}

struct WorkspaceSession {
    let tabs: [WorkspaceTabRecord]
    let active: UUID?
}

private struct WorkspaceIndex: Codable, Equatable {
    let tabs: [UUID]
    let active: UUID?
}

final class SessionStore {
    let url: URL
    let directory: URL
    private var workspaceDirectory: URL { directory.appendingPathComponent("tabs", isDirectory: true) }
    private var indexURL: URL { workspaceDirectory.appendingPathComponent("index.plist") }
    private var revisions: [UUID: UUID] = [:]
    private var savedIndex: WorkspaceIndex?

    init(directory: URL? = nil) {
        let base = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("JSON Studio", isDirectory: true)
        self.directory = base
        url = base.appendingPathComponent("workspace.json")
    }

    // workspace.json remains readable for users upgrading from the single-tab version.
    func loadLegacyDraft() -> WorkspaceDraft? {
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 256 * 1024 * 1024,
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(WorkspaceDraft.self, from: data)
    }

    var hasWorkspace: Bool { FileManager.default.fileExists(atPath: indexURL.path) }

    func loadWorkspace() -> WorkspaceSession? {
        guard let index = try? PrivateStorage.decode(WorkspaceIndex.self, from: indexURL, maxBytes: 4 * 1024 * 1024) else { return nil }
        let tabs = index.tabs.compactMap { id -> WorkspaceTabRecord? in
            guard let tab = try? PrivateStorage.decode(WorkspaceTabRecord.self, from: tabURL(id), maxBytes: 160 * 1024 * 1024),
                  tab.id == id else { return nil }
            revisions[id] = tab.revision
            return tab
        }
        savedIndex = index
        return WorkspaceSession(tabs: tabs, active: index.active)
    }

    func saveWorkspace(_ workspace: WorkspaceSession) throws {
        try PrivateStorage.prepare(workspaceDirectory)
        for tab in workspace.tabs where revisions[tab.id] != tab.revision {
            try PrivateStorage.encode(tab, to: tabURL(tab.id))
            revisions[tab.id] = tab.revision
        }
        let index = WorkspaceIndex(tabs: workspace.tabs.map(\.id), active: workspace.active)
        guard index != savedIndex else { return }
        try PrivateStorage.encode(index, to: indexURL)
        let keep = Set(index.tabs.map { $0.uuidString + ".plist" })
        for url in (try? FileManager.default.contentsOfDirectory(at: workspaceDirectory, includingPropertiesForKeys: nil)) ?? [] {
            let name = url.deletingPathExtension().lastPathComponent
            if url.pathExtension == "plist", UUID(uuidString: name) != nil, !keep.contains(url.lastPathComponent) {
                try? FileManager.default.removeItem(at: url)
            }
        }
        revisions = revisions.filter { keep.contains($0.key.uuidString + ".plist") }
        savedIndex = index
    }

    private func tabURL(_ id: UUID) -> URL { workspaceDirectory.appendingPathComponent(id.uuidString + ".plist") }
}

enum PrivateStorage {
    static func prepare(_ directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    static func write(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    static func encode<T: Encodable>(_ value: T, to url: URL) throws {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try write(encoder.encode(value), to: url)
    }

    static func decode<T: Decodable>(_ type: T.Type, from url: URL, maxBytes: Int) throws -> T {
        let length = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize
        guard let length, length <= maxBytes else { throw LocalFile.failure("本地记录过大") }
        return try PropertyListDecoder().decode(type, from: Data(contentsOf: url))
    }
}

enum LocalFile {
    static func read(_ url: URL, maxBytes: Int = 20 * 1024 * 1024) throws -> String {
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= maxBytes else { throw failure("文件超过 20 MB，请拆分后打开。") }
        let data = try Data(contentsOf: url)
        guard data.count <= maxBytes else { throw failure("文件超过 20 MB，请拆分后打开。") }
        guard let string = String(data: data, encoding: .utf8) else { throw failure("不是有效的 UTF-8 文本，请转换编码后打开。") }
        return string
    }
    static func write(_ text: String, to url: URL) throws {
        try text.write(to: url, atomically: true, encoding: .utf8)
    }
    static func failure(_ message: String) -> NSError { NSError(domain: "JSONStudio", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
}
