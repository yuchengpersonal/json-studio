import Foundation

extension CoreTests {
    static func runWorkspaceTests(directory: URL, test: (String, () throws -> Bool) -> Void) {
        let base = directory.appendingPathComponent("workspace-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }

        func tab(_ text: String, title: String, format: InputFormat = .auto, path: String? = nil) -> WorkspaceTabRecord {
            let draft = WorkspaceDraft(text: text, filePath: path, savedText: "", format: format, modifiedAt: Date(timeIntervalSince1970: 10))
            return WorkspaceTabRecord(id: UUID(), name: title, draft: draft, reading: true)
        }

        test("tab recovery preserves order, active identity, exact Unicode, incomplete results and view state") {
            let store = SessionStore(directory: base.appendingPathComponent("workspace"))
            let first = tab("\u{FEFF}{\"note\":\"e\u{0301}😀\"}\r\n", title: "甲")
            var second = tab("{\n  \"draft\":", title: "乙", format: .jsonl, path: "/test/items.jsonl")
            second.draft.resultDraft = second.draft.text
            second.draft.resultFormat = .jsonl
            second.reading = false
            second.resultFocused = true
            second.source = WorkspaceEditorLocation(range: NSRange(location: 3, length: 2), x: 13, y: 34)
            second.collapsed = ["0/1"]
            second.collapsedStrings = ["s:1"]
            try store.saveWorkspace(WorkspaceSession(tabs: [first, second], active: second.id))
            let recovered = SessionStore(directory: store.directory).loadWorkspace()
            let copy = recovered?.tabs.last
            return recovered?.tabs.map(\.id) == [first.id, second.id] &&
                recovered?.active == second.id && recovered?.tabs.first?.draft.text.utf8.elementsEqual(first.draft.text.utf8) == true &&
                copy?.draft.resultDraft == second.draft.resultDraft && copy?.draft.resultFormat == .jsonl &&
                copy?.draft.filePath == "/test/items.jsonl" && copy?.reading == false && copy?.resultFocused == true &&
                copy?.source.range == second.source.range && copy?.source.y == 34 &&
                copy?.collapsed == ["0/1"] && copy?.collapsedStrings == ["s:1"]
        }

        test("saving a different tab never rewrites an unchanged draft and discarded tabs stay closed") {
            let store = SessionStore(directory: base.appendingPathComponent("incremental"))
            let first = tab("{}", title: "first")
            var second = tab("[]", title: "second")
            try store.saveWorkspace(WorkspaceSession(tabs: [first, second], active: first.id))
            let tabsURL = store.directory.appendingPathComponent("tabs")
            let firstURL = tabsURL.appendingPathComponent(first.id.uuidString + ".plist")
            let secondURL = tabsURL.appendingPathComponent(second.id.uuidString + ".plist")
            let originalInode = try FileManager.default.attributesOfItem(atPath: firstURL.path)[.systemFileNumber] as? NSNumber
            second.revision = UUID()
            second.draft = tab("[42]", title: "second").draft
            try store.saveWorkspace(WorkspaceSession(tabs: [first, second], active: second.id))
            let finalInode = try FileManager.default.attributesOfItem(atPath: firstURL.path)[.systemFileNumber] as? NSNumber
            try store.saveWorkspace(WorkspaceSession(tabs: [first], active: first.id))
            let persisted = SessionStore(directory: store.directory).loadWorkspace()?.tabs.map(\.id)
            if originalInode == nil || finalInode != originalInode { throw LocalFile.failure("Unchanged draft was rewritten.") }
            if FileManager.default.fileExists(atPath: secondURL.path) { throw LocalFile.failure("Discarded draft still had a payload.") }
            return persisted == [first.id]
        }

        test("an unrecognized or damaged tab record leaves other tabs restorable") {
            let store = SessionStore(directory: base.appendingPathComponent("partial"))
            let first = tab("true", title: "readable")
            let second = tab("false", title: "unreadable")
            try store.saveWorkspace(WorkspaceSession(tabs: [first, second], active: second.id))
            let path = store.directory.appendingPathComponent("tabs").appendingPathComponent(second.id.uuidString + ".plist")
            try Data([0]).write(to: path)
            return SessionStore(directory: store.directory).loadWorkspace()?.tabs.map(\.id) == [first.id]
        }

        test("file history keeps the original bytes, filters by title, preview and path, and survives restart") {
            let directory = base.appendingPathComponent("history")
            let original = "\u{FEFF}{\"account\": \"旧版本😀\"}\r\n"
            let input = base.appendingPathComponent("accounts.json")
            try LocalFile.write(original, to: input)
            let history = ImportHistoryStore(directory: directory)
            try history.record(try LocalFile.read(input), origin: .file, path: input.path, format: .auto)
            try LocalFile.write("null", to: input)
            let restored = ImportHistoryStore(directory: directory)
            guard let entry = restored.entries.first else { return false }
            let payload = try restored.text(for: entry.id)
            return entry.title == "accounts.json" && entry.matches("旧版本") && entry.matches(input.deletingLastPathComponent().path) &&
                payload.utf8.elementsEqual(original.utf8)
        }

        test("history deduplicates exact imports and keeps separate revisions and sources") {
            let history = ImportHistoryStore(directory: base.appendingPathComponent("dedup"))
            try history.record("\"é\"", origin: .paste, format: .auto)
            let original = history.entries.first?.id
            try history.record("\"e\u{0301}\"", origin: .paste, format: .auto)
            try history.record("\"é\"", origin: .file, path: "/a.json", format: .auto)
            try history.record("\"é\"", origin: .paste, format: .auto)
            return history.entries.count == 3 && history.entries.first?.id == original &&
                history.entries.map(\.origin) == [.paste, .file, .paste]
        }

        test("history enforces count and byte budgets, removes payloads, and persists clear") {
            let directory = base.appendingPathComponent("bounded")
            let history = ImportHistoryStore(directory: directory, entryLimit: 2, byteLimit: 12)
            for text in ["1", "2", "3", "12345678"] { try history.record(text, origin: .paste, format: .auto) }
            guard history.entries.count == 2, let oldest = history.entries.last else { return false }
            try history.record("12345678901", origin: .paste, format: .auto)
            guard history.entries.count == 1, !FileManager.default.fileExists(atPath: directory.appendingPathComponent(oldest.id.uuidString + ".txt").path),
                  let entry = history.entries.first else { return false }
            try history.remove(entry.id)
            guard history.entries.isEmpty, ImportHistoryStore(directory: directory).entries.isEmpty else { return false }
            try history.record("{", origin: .paste, format: .auto)
            try history.clear()
            let files = try FileManager.default.contentsOfDirectory(atPath: directory.path)
            return files == ["index.plist"] && ImportHistoryStore(directory: directory).entries.isEmpty
        }

        test("history payloads and tab recovery are private on disk") {
            let store = SessionStore(directory: base.appendingPathComponent("private"))
            let record = tab("true", title: "private")
            try store.saveWorkspace(WorkspaceSession(tabs: [record], active: record.id))
            let directory = store.directory.appendingPathComponent("history")
            let history = ImportHistoryStore(directory: directory)
            try history.record("true", origin: .paste, format: .json)
            guard let first = history.entries.first else { return false }
            let files = [directory.appendingPathComponent(first.id.uuidString + ".txt"),
                         store.directory.appendingPathComponent("tabs/index.plist"), directory.appendingPathComponent("index.plist")]
            return try files.allSatisfy { url in
                (try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber)?.intValue == 0o600
            }
        }
    }
}
