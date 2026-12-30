import Foundation

struct DesktopFileChecks {
    func parse() throws {
        let timestamp = 1_798_476_453.25
        let item = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(#"""
        {
          "type": "FileChange",
          "id": "exec-00000000-0000-0000-0000-000000000001",
          "status": "completed",
          "changes": {
            "/fixture/edit.swift": {
              "type": "update",
              "unified_diff": "--- a/edit.swift\r\n+++ b/edit.swift\r\n@@ -8,2 +8,3 @@\r\n unchanged\r\n--- deleted text\r\n+++ added text\r\n+\r\n@@ -20,0 +21 @@\r\n+inserted\r\n@@ -31 +41,2 @@ fn\r\n-old\r\n\\ No newline at end of file\r\n+new\r\n+extra",
              "move_path": null
            },
            "/fixture/added.swift": {"type": "add", "content": "first\r\n\r\n"},
            "/fixture/deleted.swift": {"type": "delete", "content": "first\r\nsecond"},
            "/fixture/old.swift": {
              "type": "update",
              "unified_diff": "@@ -1 +1 @@\n-old\n+new\n",
              "move_path": "/fixture/renamed.swift"
            },
            "/fixture/move-from.swift": {
              "type": "update", "unified_diff": "", "move_path": "/fixture/move-to.swift"
            },
            "/fixture/empty.swift": {"type": "add", "content": ""},
            "/fixture/missing-diff.swift": {"type": "update"},
            "/fixture/missing-content.swift": {"type": "delete"},
            "/fixture/malformed-move.swift": {"type": "update", "unified_diff": "", "move_path": 123},
            "/fixture/unsupported.swift": {"type": "replace", "content": "ignored"},
            "/fixture/malformed.swift": "ignored"
          }
        }
        """#.utf8)) as? Rec)

        let result = DesktopFileChanges.read(item, at: timestamp).sorted { $0.path < $1.path }
        XCTAssertEqual(result, [
            FileChange(path: "/fixture/added.swift", added: 2, removed: 0, at: timestamp),
            FileChange(path: "/fixture/deleted.swift", added: 0, removed: 2, at: timestamp),
            FileChange(path: "/fixture/edit.swift", added: 5, removed: 2, at: timestamp),
            FileChange(path: "/fixture/empty.swift", added: 0, removed: 0, at: timestamp),
            FileChange(path: "/fixture/move-to.swift", added: 0, removed: 0, at: timestamp),
            FileChange(path: "/fixture/renamed.swift", added: 1, removed: 1, at: timestamp)
        ])

        for status in ["failed", "in_progress", "declined", "unknown"] {
            var unsuccessful = item
            unsuccessful["status"] = status
            XCTAssertEqual(DesktopFileChanges.read(unsuccessful, at: nil), [], status)
        }
        var wrongItem = item
        wrongItem["type"] = "file_change"
        XCTAssertEqual(DesktopFileChanges.read(wrongItem, at: nil), [])
        var missingStatus = item
        missingStatus.removeValue(forKey: "status")
        XCTAssertEqual(DesktopFileChanges.read(missingStatus, at: nil), [])
    }
}
