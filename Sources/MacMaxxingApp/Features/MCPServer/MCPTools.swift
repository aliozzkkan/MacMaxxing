// l10n:machine-file — protocol messages and tool descriptions are read by AI clients and stay in English.
import AppKit
import Foundation
import IOKit.ps
import MacMaxxingCore

// MARK: - Permission groups

/// Every group is off until the user switches it on in Settings.
enum MCPPermissionGroup: String, CaseIterable, Sendable {
    case systemHealth, shelfRead, shelfWrite, clipboardRead, clipboardWrite

    var title: String {
        switch self {
        case .systemHealth: return L10n.tr("Sistem Sağlığı")
        case .shelfRead: return L10n.tr("Raf — okuma")
        case .shelfWrite: return L10n.tr("Raf — yazma")
        case .clipboardRead: return L10n.tr("Pano — okuma")
        case .clipboardWrite: return L10n.tr("Pano — yazma")
        }
    }

    var detail: String {
        switch self {
        case .systemHealth: return L10n.tr("CPU, bellek, disk, ısı durumu, pil ve çalışma süresi")
        case .shelfRead: return L10n.tr("Raftaki öğelerin adı, türü ve yolu")
        case .shelfWrite: return L10n.tr("Rafa metin veya dosya ekleme")
        case .clipboardRead: return L10n.tr("Son pano öğeleri (gizli öğeler hiçbir zaman verilmez)")
        case .clipboardWrite: return L10n.tr("Panoya metin kopyalama")
        }
    }

    var defaultsKey: String { "permission.\(rawValue)" }
}

struct MCPPermissions: Equatable, Sendable {
    var enabled: Set<MCPPermissionGroup> = []
    func allows(_ group: MCPPermissionGroup) -> Bool { enabled.contains(group) }
}

// MARK: - Backend

struct MCPBatteryReading: Equatable, Sendable {
    var percent: Int
    var isCharging: Bool
    var onExternalPower: Bool
}

struct MCPSystemHealthReading: Equatable, Sendable {
    var cpuPercent: Int?
    var cpuDetail: String?
    var memoryPercent: Int?
    var memoryDetail: String?
    var diskPercent: Int?
    var diskDetail: String?
    var thermalState: String
    var uptimeSeconds: Double
    var battery: MCPBatteryReading?
}

struct MCPShelfEntry: Equatable, Sendable {
    var name: String
    var kind: String
    var path: String
}

struct MCPClipboardEntry: Equatable, Sendable {
    var kind: String
    var title: String
    var detail: String?
    var text: String?
    var copiedAt: Date
    var isConcealed = false
}

/// Everything the tools may touch. The live implementation hops to the main actor; tests inject fakes.
protocol MCPToolBackend: Sendable {
    func systemHealth() async -> MCPSystemHealthReading
    func shelfEntries() async -> [MCPShelfEntry]
    func addTextToShelf(_ text: String) async
    func addFileToShelf(_ url: URL) async
    func recentClipboard(limit: Int) async -> [MCPClipboardEntry]
    func copyToClipboard(_ text: String) async
}

// MARK: - Tool catalog

struct MCPToolSpec: Sendable {
    var name: String
    var title: String
    var description: String
    var group: MCPPermissionGroup
    var inputSchema: JSONValue
    var outputSchema: JSONValue
    var readOnly: Bool

    /// `includeOutputSchema` is false for the early protocol revisions that predate structured output.
    func definition(includeOutputSchema: Bool) -> JSONValue {
        var object: [String: JSONValue] = [
            "name": .string(name),
            "title": .string(title),
            "description": .string(description),
            "inputSchema": inputSchema,
            "annotations": .object([
                "title": .string(title),
                "readOnlyHint": .bool(readOnly),
                "destructiveHint": .bool(false),
                "idempotentHint": .bool(readOnly),
                "openWorldHint": .bool(false),
            ]),
        ]
        if includeOutputSchema { object["outputSchema"] = outputSchema }
        return .object(object)
    }
}

enum MCPToolCatalog {
    static let clipboardTextLimit = 4_000
    static let clipboardMaxItems = 20
    static let textInputLimit = 100_000

    private static func schema(_ properties: [String: JSONValue] = [:], required: [String] = []) -> JSONValue {
        var object: [String: JSONValue] = ["type": .string("object"), "properties": .object(properties)]
        if properties.isEmpty { object["additionalProperties"] = .bool(false) }
        if !required.isEmpty { object["required"] = .array(required.map { .string($0) }) }
        return .object(object)
    }

    private static func string(_ description: String, maxLength: Int? = nil) -> JSONValue {
        var object: [String: JSONValue] = ["type": .string("string"), "description": .string(description)]
        if let maxLength { object["maxLength"] = .number(Double(maxLength)) }
        return .object(object)
    }

    private static let percentObject: JSONValue = .object([
        "type": .string("object"),
        "properties": .object([
            "usagePercent": .object(["type": .array([.string("integer"), .string("null")])]),
            "detail": .object(["type": .array([.string("string"), .string("null")])]),
        ]),
    ])

    static let all: [MCPToolSpec] = [
        MCPToolSpec(
            name: "system_health", title: "System health",
            description: "Read-only snapshot of this Mac: CPU, memory and disk usage, thermal state, battery and uptime.",
            group: .systemHealth, inputSchema: schema(),
            outputSchema: schema([
                "cpu": percentObject, "memory": percentObject, "disk": percentObject,
                "thermalState": string("nominal, fair, serious or critical"),
                "uptimeSeconds": .object(["type": .string("number")]),
                "battery": .object(["type": .array([.string("object"), .string("null")])]),
            ], required: ["thermalState", "uptimeSeconds"]),
            readOnly: true),
        MCPToolSpec(
            name: "shelf_list", title: "List file shelf",
            description: "Lists the items currently on the MacMaxxing file shelf (name, kind and path).",
            group: .shelfRead, inputSchema: schema(),
            outputSchema: schema([
                "items": .object(["type": .string("array"), "items": schema([
                    "name": string("Display name"), "kind": string("file, text or link"), "path": string("Path or identifier"),
                ], required: ["name", "kind", "path"])]),
            ], required: ["items"]),
            readOnly: true),
        MCPToolSpec(
            name: "shelf_add_text", title: "Add text to file shelf",
            description: "Adds a piece of text to the MacMaxxing file shelf.",
            group: .shelfWrite,
            inputSchema: schema(["text": string("Text to add", maxLength: textInputLimit)], required: ["text"]),
            outputSchema: schema(["added": .object(["type": .string("boolean")])], required: ["added"]),
            readOnly: false),
        MCPToolSpec(
            name: "shelf_add_file", title: "Add file to file shelf",
            description: "Adds an existing file or folder to the MacMaxxing file shelf. The path must be absolute.",
            group: .shelfWrite,
            inputSchema: schema(["path": string("Absolute path of an existing file or folder")], required: ["path"]),
            outputSchema: schema(["added": .object(["type": .string("boolean")]), "path": .object(["type": .string("string")])],
                                 required: ["added"]),
            readOnly: false),
        MCPToolSpec(
            name: "clipboard_recent", title: "Recent clipboard items",
            description: "Returns the most recent clipboard history items (at most 20). Text is truncated to 4000 characters; images and files are metadata only. Concealed items are never returned.",
            group: .clipboardRead,
            inputSchema: schema(["limit": .object([
                "type": .string("integer"), "minimum": .number(1), "maximum": .number(20), "default": .number(10),
                "description": .string("How many items to return"),
            ])]),
            outputSchema: schema([
                "items": .object(["type": .string("array"), "items": schema([
                    "kind": string("text, file or image"), "title": string("Short title"),
                    "text": string("Text content (text items only)"),
                    "truncated": .object(["type": .string("boolean")]),
                    "copiedAt": string("ISO 8601 time"),
                ], required: ["kind", "title"])]),
            ], required: ["items"]),
            readOnly: true),
        MCPToolSpec(
            name: "clipboard_copy_text", title: "Copy text to clipboard",
            description: "Puts text on the general pasteboard, replacing its current content.",
            group: .clipboardWrite,
            inputSchema: schema(["text": string("Text to copy", maxLength: textInputLimit)], required: ["text"]),
            outputSchema: schema(["copied": .object(["type": .string("boolean")])], required: ["copied"]),
            readOnly: false),
    ]

    static func spec(named name: String) -> MCPToolSpec? { all.first { $0.name == name } }

    static func visibleTools(for permissions: MCPPermissions) -> [MCPToolSpec] {
        all.filter { permissions.allows($0.group) }
    }
}

// MARK: - Execution

struct MCPToolResult: Equatable, Sendable {
    var text: String
    var structured: JSONValue?
    var isError = false

    static func failure(_ message: String) -> MCPToolResult { MCPToolResult(text: message, structured: nil, isError: true) }
}

enum MCPToolOutcome: Equatable, Sendable {
    /// The tool exists and ran (or reported an execution error through `isError`).
    case result(MCPToolResult)
    /// The tool belongs to a group the user switched off.
    case denied(MCPToolResult)
    /// No such tool: a protocol error (invalid params).
    case unknownTool
    /// Arguments failed validation: reported as a tool execution error.
    case invalidArguments(String)
}

struct MCPToolExecutor: Sendable {
    let backend: any MCPToolBackend
    var now: @Sendable () -> Date = { Date() }

    func call(name: String, arguments: JSONValue?, permissions: MCPPermissions) async -> MCPToolOutcome {
        guard let spec = MCPToolCatalog.spec(named: name) else { return .unknownTool }
        guard permissions.allows(spec.group) else {
            return .denied(.failure("The tool \"\(name)\" is turned off. The user can enable the \"\(spec.group.title)\" permission in MacMaxxing > Settings > Tools > MCP server."))
        }
        let args = arguments?.objectValue ?? [:]
        switch name {
        case "system_health": return .result(await systemHealth())
        case "shelf_list": return .result(await shelfList())
        case "shelf_add_text":
            guard let text = args["text"]?.stringValue, !text.isEmpty else { return .invalidArguments("\"text\" must be a non-empty string.") }
            guard text.count <= MCPToolCatalog.textInputLimit else { return .invalidArguments("\"text\" is longer than \(MCPToolCatalog.textInputLimit) characters.") }
            await backend.addTextToShelf(text)
            return .result(MCPToolResult(text: "Added the text to the file shelf.", structured: .object(["added": .bool(true)])))
        case "shelf_add_file": return await shelfAddFile(args)
        case "clipboard_recent": return .result(await clipboardRecent(args))
        case "clipboard_copy_text":
            guard let text = args["text"]?.stringValue, !text.isEmpty else { return .invalidArguments("\"text\" must be a non-empty string.") }
            guard text.count <= MCPToolCatalog.textInputLimit else { return .invalidArguments("\"text\" is longer than \(MCPToolCatalog.textInputLimit) characters.") }
            await backend.copyToClipboard(text)
            return .result(MCPToolResult(text: "Copied \(text.count) characters to the clipboard.", structured: .object(["copied": .bool(true)])))
        default: return .unknownTool
        }
    }

    private func systemHealth() async -> MCPToolResult {
        let reading = await backend.systemHealth()
        func metric(_ percent: Int?, _ detail: String?) -> JSONValue {
            .object(["usagePercent": percent.map { .number(Double($0)) } ?? .null, "detail": detail.map { .string($0) } ?? .null])
        }
        var object: [String: JSONValue] = [
            "cpu": metric(reading.cpuPercent, reading.cpuDetail),
            "memory": metric(reading.memoryPercent, reading.memoryDetail),
            "disk": metric(reading.diskPercent, reading.diskDetail),
            "thermalState": .string(reading.thermalState),
            "uptimeSeconds": .number(reading.uptimeSeconds.rounded()),
            "battery": .null,
        ]
        func pct(_ value: Int?) -> String { value.map { "\($0)%" } ?? "n/a" }
        var summary = "CPU \(pct(reading.cpuPercent)), memory \(pct(reading.memoryPercent)), disk \(pct(reading.diskPercent)) used; thermal state \(reading.thermalState); up \(Int(reading.uptimeSeconds / 3600)) h."
        if let battery = reading.battery {
            object["battery"] = .object([
                "percent": .number(Double(battery.percent)),
                "isCharging": .bool(battery.isCharging),
                "onExternalPower": .bool(battery.onExternalPower),
            ])
            summary += " Battery \(battery.percent)%\(battery.isCharging ? " (charging)" : "")."
        } else {
            summary += " No battery."
        }
        return MCPToolResult(text: summary, structured: .object(object))
    }

    private func shelfList() async -> MCPToolResult {
        let entries = await backend.shelfEntries()
        let items: [JSONValue] = entries.map {
            .object(["name": .string($0.name), "kind": .string($0.kind), "path": .string($0.path)])
        }
        let text = entries.isEmpty ? "The file shelf is empty."
            : entries.map { "- \($0.name) (\($0.kind)): \($0.path)" }.joined(separator: "\n")
        return MCPToolResult(text: text, structured: .object(["items": .array(items)]))
    }

    private func shelfAddFile(_ args: [String: JSONValue]) async -> MCPToolOutcome {
        guard let path = args["path"]?.stringValue, path.hasPrefix("/"), !path.contains("\0") else {
            return .invalidArguments("\"path\" must be an absolute path.")
        }
        let url = URL(fileURLWithPath: path).standardizedFileURL
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            return .result(.failure("No file or folder exists at \(url.path)."))
        }
        if !isDirectory.boolValue {
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey])
            guard values?.isRegularFile == true else { return .result(.failure("\(url.path) is not a regular file or folder.")) }
        }
        guard FileManager.default.isReadableFile(atPath: url.path) else {
            return .result(.failure("MacMaxxing cannot read \(url.path)."))
        }
        await backend.addFileToShelf(url)
        return .result(MCPToolResult(text: "Added \(url.lastPathComponent) to the file shelf.",
                                     structured: .object(["added": .bool(true), "path": .string(url.path)])))
    }

    private func clipboardRecent(_ args: [String: JSONValue]) async -> MCPToolResult {
        let requested = args["limit"]?.intValue ?? 10
        let limit = min(max(requested, 1), MCPToolCatalog.clipboardMaxItems)
        // Over-fetch so concealed entries cannot shrink the answer below the requested size.
        let fetched = await backend.recentClipboard(limit: MCPToolCatalog.clipboardMaxItems * 2)
        let visible = fetched.filter { !$0.isConcealed }.prefix(limit)
        let formatter = ISO8601DateFormatter()
        var textParts: [String] = []
        let items: [JSONValue] = visible.map { entry in
            var object: [String: JSONValue] = [
                "kind": .string(entry.kind), "title": .string(entry.title),
                "copiedAt": .string(formatter.string(from: entry.copiedAt)),
            ]
            if let detail = entry.detail { object["detail"] = .string(detail) }
            if entry.kind == "text", let text = entry.text {
                let truncated = text.count > MCPToolCatalog.clipboardTextLimit
                object["text"] = .string(truncated ? String(text.prefix(MCPToolCatalog.clipboardTextLimit)) : text)
                object["truncated"] = .bool(truncated)
                textParts.append("[text] " + (truncated ? String(text.prefix(MCPToolCatalog.clipboardTextLimit)) + "…" : text))
            } else {
                textParts.append("[\(entry.kind)] \(entry.title)")
            }
            return .object(object)
        }
        let text = items.isEmpty ? "The clipboard history is empty." : textParts.joined(separator: "\n---\n")
        return MCPToolResult(text: text, structured: .object(["items": .array(items)]))
    }
}

// MARK: - Live backend

/// Bridges the tools to the app's real services through `FeatureContext` closures.
@MainActor
final class MCPLiveBackend: MCPToolBackend {
    private let context: FeatureContext
    private let writeClipboard: @MainActor (String) -> Void

    init(context: FeatureContext,
         writeClipboard: @escaping @MainActor (String) -> Void = { text in
             NSPasteboard.general.clearContents()
             NSPasteboard.general.setString(text, forType: .string)
         }) {
        self.context = context
        self.writeClipboard = writeClipboard
    }

    func systemHealth() async -> MCPSystemHealthReading {
        let snapshot = await context.systemHealthSnapshot()
        func row(_ id: String) -> OfficialWidgetRow? { snapshot.rows.first { $0.id == id } }
        let thermal: String
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: thermal = "nominal"
        case .fair: thermal = "fair"
        case .serious: thermal = "serious"
        case .critical: thermal = "critical"
        @unknown default: thermal = "unknown"
        }
        return MCPSystemHealthReading(
            cpuPercent: row("cpu")?.utilizationPercent, cpuDetail: row("cpu")?.detail,
            memoryPercent: row("memory")?.utilizationPercent, memoryDetail: row("memory")?.detail,
            diskPercent: row("disk")?.utilizationPercent, diskDetail: row("disk")?.detail,
            thermalState: thermal,
            uptimeSeconds: ProcessInfo.processInfo.systemUptime,
            battery: Self.readBattery())
    }

    func shelfEntries() async -> [MCPShelfEntry] {
        context.shelfItems().map { MCPShelfEntry(name: $0.name, kind: $0.kind.rawValue, path: $0.path) }
    }

    func addTextToShelf(_ text: String) async { context.addTextToShelf(text) }
    func addFileToShelf(_ url: URL) async { context.addFilesToShelf([url]) }

    func recentClipboard(limit: Int) async -> [MCPClipboardEntry] {
        // Items the history captured from a concealed/transient pasteboard (possible when the user
        // turned "ignore concealed" off) are flagged so the tool layer drops them; their text is
        // never even read here.
        context.clipboardHistory().items.prefix(limit).map { item in
            let concealed = ClipboardConcealment.shared.isConcealed(item.deduplicationKey)
            return MCPClipboardEntry(kind: item.kind.rawValue, title: item.title, detail: item.detail,
                                     text: item.kind == .text && !concealed ? context.clipboardText(item.id) : nil,
                                     copiedAt: item.copiedAt, isConcealed: concealed)
        }
    }

    func copyToClipboard(_ text: String) async { writeClipboard(text) }

    private static func readBattery() -> MCPBatteryReading? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in list {
            guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  (description[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType,
                  let current = description[kIOPSCurrentCapacityKey] as? Int,
                  let maximum = description[kIOPSMaxCapacityKey] as? Int, maximum > 0 else { continue }
            let state = description[kIOPSPowerSourceStateKey] as? String
            return MCPBatteryReading(percent: min(100, max(0, current * 100 / maximum)),
                                     isCharging: (description[kIOPSIsChargingKey] as? Bool) ?? false,
                                     onExternalPower: state == kIOPSACPowerValue)
        }
        return nil
    }
}
