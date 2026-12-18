import CryptoKit
import Foundation

struct ImportHistoryEntry: Codable, Identifiable {
    enum Origin: String, Codable { case file, paste }

    let id: UUID
    let origin: Origin
    let path: String?
    let preview: String
    let date: Date
    let format: InputFormat
    let byteCount: Int
    let digest: Data

    var title: String { path.map { URL(fileURLWithPath: $0).lastPathComponent } ?? preview }

    func matches(_ query: String) -> Bool {
        [title, path ?? "", preview, origin == .file ? "文件" : "粘贴"].contains { $0.localizedStandardContains(query) }
    }

    static func makePreview(_ text: String) -> String {
        // Bound the scan and keep the preview on one display line.
        let units = text.utf16.prefix(513)
        let prefix = String(decoding: units.prefix(512), as: UTF16.self)
        let words = prefix.split(whereSeparator: { $0.isWhitespace || ($0.asciiValue.map { $0 < 32 } ?? false) })
        let preview = words.joined(separator: " ")
        guard !preview.isEmpty else { return "空白文本" }
        return preview.count > 108 || units.count > 512 ? String(preview.prefix(108)) + "…" : preview
    }
}

// Used by the serial history queue. The index is committed after its payload;
// readers see either the old list or the new list, with complete snapshots.
final class ImportHistoryStore {
    static let entryLimit = 100
    static let byteLimit = 100 * 1024 * 1024
    static let itemLimit = 20 * 1024 * 1024

    private let directory: URL
    private var indexURL: URL { directory.appendingPathComponent("index.plist") }
    private let entryLimit: Int
    private let byteLimit: Int
    private(set) var entries: [ImportHistoryEntry]

    init(directory: URL, entryLimit: Int = ImportHistoryStore.entryLimit, byteLimit: Int = ImportHistoryStore.byteLimit) {
        self.directory = directory
        self.entryLimit = entryLimit
        self.byteLimit = byteLimit
        let index = directory.appendingPathComponent("index.plist")
        let stored = try? PrivateStorage.decode([ImportHistoryEntry].self, from: index, maxBytes: 2 * 1024 * 1024)
        entries = stored ?? []
        if stored != nil { prunePayloads() }
    }

    func record(_ text: String, origin: ImportHistoryEntry.Origin, path: String? = nil, format: InputFormat, date: Date = Date()) throws {
        let byteCount = text.utf8.count
        guard (1...min(Self.itemLimit, byteLimit)).contains(byteCount) || (origin == .file && byteCount == 0) else { return }
        let data = Data(text.utf8)
        let digest = Data(SHA256.hash(data: data))
        let existing = entries.first { $0.origin == origin && $0.path == path && $0.digest == digest && $0.format == format }
        let entry = ImportHistoryEntry(id: existing?.id ?? UUID(), origin: origin, path: path,
                                       preview: existing?.preview ?? ImportHistoryEntry.makePreview(text), date: date,
                                       format: format, byteCount: byteCount, digest: digest)
        try PrivateStorage.prepare(directory)
        let payload = payloadURL(entry.id)
        if existing == nil || !FileManager.default.fileExists(atPath: payload.path) {
            try PrivateStorage.write(data, to: payload)
        }
        var next = [entry]
        var bytes = byteCount
        for candidate in entries where candidate.id != entry.id {
            guard next.count < entryLimit, bytes + candidate.byteCount <= byteLimit else { break }
            next.append(candidate)
            bytes += candidate.byteCount
        }
        do { try commit(next) }
        catch {
            if existing == nil { try? FileManager.default.removeItem(at: payload) }
            throw error
        }
    }

    func text(for id: UUID) throws -> String {
        guard entries.contains(where: { $0.id == id }) else { throw LocalFile.failure("这条记录已被移除。") }
        return try LocalFile.read(payloadURL(id), maxBytes: Self.itemLimit)
    }

    func remove(_ id: UUID) throws { try commit(entries.filter { $0.id != id }) }
    func clear() throws { try commit([]) }

    private func commit(_ next: [ImportHistoryEntry]) throws {
        try PrivateStorage.prepare(directory)
        try PrivateStorage.encode(next, to: indexURL)
        entries = next
        prunePayloads()
    }

    private func prunePayloads() {
        let keep = Set(entries.map { $0.id.uuidString + ".txt" })
        for url in (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? [] {
            if url.pathExtension == "txt", UUID(uuidString: url.deletingPathExtension().lastPathComponent) != nil,
               !keep.contains(url.lastPathComponent) { try? FileManager.default.removeItem(at: url) }
        }
    }

    private func payloadURL(_ id: UUID) -> URL { directory.appendingPathComponent(id.uuidString + ".txt") }
}
