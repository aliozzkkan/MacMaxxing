import Foundation

/// Counts the existing JSON schema without creating its image base64 strings
/// or the complete document. The writer uses withoutEscapingSlashes as well.
enum HistoryEncodingBudget {
    static func entryEncodedSize(_ entry: PersistedClipboardEntry) throws -> Int {
        try encodedSize(of: .init(clipboardEntries: [entry], screenshots: [])) - encodedSize(of: .empty)
    }

    static func encodedSize(of data: PersistedHistoryData, maximumBytes: Int = Int.max - 1,
                            dateEncoder: JSONEncoder? = nil) throws -> Int {
        let encoder = dateEncoder ?? JSONEncoder()
        if dateEncoder == nil { encoder.dateEncodingStrategy = .iso8601 }
        var budget = Counter(maximum: maximumBytes)
        try budget.literal(#"{"clipboardEntries":["#)
        for (index, entry) in data.clipboardEntries.enumerated() {
            if index > 0 { try budget.add(1) }
            let item = entry.item
            try budget.literal(#"{"item":{"id":"#); try budget.string(item.id)
            try budget.literal(#","kind":"#); try budget.string(item.kind.rawValue)
            try budget.literal(#","title":"#); try budget.string(item.title)
            if let value = item.detail { try budget.literal(#","detail":"#); try budget.string(value) }
            if let value = item.searchText { try budget.literal(#","searchText":"#); try budget.string(value) }
            try budget.literal(#","copiedAt":"#); try budget.add(try encoder.encode(item.copiedAt).count)
            try budget.literal(#","deduplicationKey":"#); try budget.string(item.deduplicationKey)
            try budget.literal(#"},"payload":{"kind":"#); try budget.string(entry.payload.kind.rawValue)
            if let value = entry.payload.text { try budget.literal(#","text":"#); try budget.string(value) }
            if let values = entry.payload.filePaths {
                try budget.literal(#","filePaths":["#)
                for (index, path) in values.enumerated() {
                    if index > 0 { try budget.add(1) }
                    try budget.string(path)
                }
                try budget.add(1)
            }
            if let value = entry.payload.imageData {
                try budget.literal(#","imageData":"#)
                // Check division first, avoiding overflow and any data traversal.
                guard value.count <= (maximumBytes / 4) * 3 else { throw CocoaError(.fileWriteOutOfSpace) }
                try budget.add(((value.count + 2) / 3) * 4 + 2)
            }
            try budget.literal("}}")
        }
        try budget.literal(#"],"screenshots":["#)
        for (index, item) in data.screenshots.enumerated() {
            if index > 0 { try budget.add(1) }
            try budget.literal(#"{"id":"#); try budget.string(item.id)
            try budget.literal(#","name":"#); try budget.string(item.name)
            try budget.literal(#","path":"#); try budget.string(item.path)
            try budget.literal(#","modifiedAt":"#); try budget.add(try encoder.encode(item.modifiedAt).count)
            try budget.add(1)
        }
        try budget.literal("]}")
        return budget.count
    }

    private struct Counter {
        let maximum: Int
        private(set) var count = 0
        mutating func add(_ bytes: Int) throws {
            guard maximum >= 0, bytes >= 0, count <= maximum, bytes <= maximum - count else {
                throw CocoaError(.fileWriteOutOfSpace)
            }
            count += bytes
        }
        mutating func literal(_ value: String) throws { try add(value.utf8.count) }
        mutating func string(_ value: String) throws {
            try add(2)
            // JSONEncoder writes UTF-8, escaping only quotes, backslashes and
            // ASCII controls with this output option. No new string is built.
            for byte in value.utf8 {
                switch byte {
                case 8, 9, 10, 12, 13, 34, 92: try add(2)
                case 0...31: try add(6)
                default: try add(1)
                }
            }
        }
    }
}
