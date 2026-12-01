import Foundation

public enum NowPlayingState: Equatable, Sendable {
    case playing
    case paused
    case unknown
    case unavailable
}

public struct NowPlayingQueueItem: Equatable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public let artist: String?
    public let duration: TimeInterval?
    public let artworkData: Data?

    public init(
        id: String,
        title: String,
        artist: String? = nil,
        duration: TimeInterval? = nil,
        artworkData: Data? = nil
    ) {
        self.id = id
        self.title = title
        self.artist = artist
        self.duration = duration
        self.artworkData = artworkData
    }
}

public struct NowPlayingSnapshot: Equatable, Sendable {
    public let state: NowPlayingState
    public let title: String?
    public let artist: String?
    public let appName: String?
    public let albumTitle: String?
    public let artworkData: Data?
    public let elapsedTime: TimeInterval?
    public let duration: TimeInterval?
    public let sourceURL: URL?
    public let queueItems: [NowPlayingQueueItem]
    /// Çalan parçanın beğeni durumu (yalnızca Apple Music); `nil`: desteklenmiyor veya okunamadı.
    public let isFavorite: Bool?

    /// Bir anlık görüntünün taşıdığı en fazla sıradaki parça sayısı.
    public static let maxQueueItems = 12

    public init(
        state: NowPlayingState,
        title: String?,
        artist: String?,
        appName: String?,
        albumTitle: String? = nil,
        artworkData: Data? = nil,
        elapsedTime: TimeInterval? = nil,
        duration: TimeInterval? = nil,
        sourceURL: URL? = nil,
        queueItems: [NowPlayingQueueItem] = [],
        isFavorite: Bool? = nil
    ) {
        self.state = state
        self.title = title
        self.artist = artist
        self.appName = appName
        self.albumTitle = albumTitle
        self.artworkData = artworkData
        self.elapsedTime = elapsedTime
        self.duration = duration
        self.sourceURL = sourceURL
        self.queueItems = Array(queueItems.prefix(Self.maxQueueItems))
        self.isFavorite = isFavorite
    }
}

public enum PermissionBackedStatus: Equatable, Sendable {
    case available
    case needsPermission
    case unavailable
}

public struct CalendarEvent: Equatable, Sendable {
    public let title: String
    public let timeRange: String
    public let startDate: Date?
    public let endDate: Date?
    public let meetingURL: URL?
    /// Takvimin rengi ("RRGGBB"); okunamıyorsa `nil`.
    public let calendarColorHex: String?

    public init(
        title: String,
        timeRange: String,
        startDate: Date? = nil,
        endDate: Date? = nil,
        meetingURL: URL? = nil,
        calendarColorHex: String? = nil
    ) {
        self.title = title
        self.timeRange = timeRange
        self.startDate = startDate
        self.endDate = endDate
        self.meetingURL = meetingURL
        self.calendarColorHex = calendarColorHex
    }
}

public struct CalendarSnapshot: Equatable, Sendable {
    public let status: PermissionBackedStatus
    public let events: [CalendarEvent]
    public let meetingEvents: [CalendarEvent]

    public init(status: PermissionBackedStatus, events: [CalendarEvent], meetingEvents: [CalendarEvent]? = nil) {
        self.status = status
        self.events = events
        self.meetingEvents = meetingEvents ?? events
    }
}

public enum FileShelfItemKind: String, Codable, Equatable, Sendable { case file, text, link }

public struct FileShelfItem: Equatable, Sendable {
    public let name: String
    public let path: String
    public let kind: FileShelfItemKind

    public init(name: String, path: String, kind: FileShelfItemKind = .file) {
        self.name = name
        self.path = path
        self.kind = kind
    }
}

public struct FileShelfSnapshot: Equatable, Sendable {
    public static let maximumItemCount = 20

    public let items: [FileShelfItem]

    public init(items: [FileShelfItem]) {
        self.items = items
    }

    public func firstExistingItem(fileExists: (String) -> Bool) -> FileShelfItem? {
        items.first { $0.kind == .file && fileExists($0.path) }
    }

    public func existingItems(fileExists: (String) -> Bool) -> [FileShelfItem] {
        items.filter { $0.kind == .file && fileExists($0.path) }
    }
}

public enum ClipboardHistoryItemKind: String, Codable, Equatable, Sendable {
    case text
    case file
    case image
}

public struct ClipboardHistoryItem: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let kind: ClipboardHistoryItemKind
    public let title: String
    public let detail: String?
    public let searchText: String?
    public let copiedAt: Date
    public let deduplicationKey: String

    public init(
        id: String,
        kind: ClipboardHistoryItemKind,
        title: String,
        detail: String?,
        searchText: String? = nil,
        copiedAt: Date,
        deduplicationKey: String
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.detail = detail
        self.searchText = searchText
        self.copiedAt = copiedAt
        self.deduplicationKey = deduplicationKey
    }
}

public struct ClipboardHistorySnapshot: Equatable, Sendable {
    public let items: [ClipboardHistoryItem]

    public init(items: [ClipboardHistoryItem]) {
        self.items = items
    }
}

public struct ClipboardHistoryState: Equatable, Sendable {
    public private(set) var items: [ClipboardHistoryItem]

    public init(items: [ClipboardHistoryItem] = []) {
        // Pick the newest payload for duplicate identities, while preserving the
        // order of otherwise valid saved history (including pinned entries).
        var ids = Set<String>()
        var keys = Set<String>()
        let winners = items.enumerated().sorted {
            if $0.element.copiedAt == $1.element.copiedAt { return $0.offset < $1.offset }
            return $0.element.copiedAt > $1.element.copiedAt
        }.filter {
            guard !ids.contains($0.element.id), !keys.contains($0.element.deduplicationKey) else { return false }
            ids.insert($0.element.id)
            keys.insert($0.element.deduplicationKey)
            return true
        }.sorted { $0.offset < $1.offset }
        self.items = Array(winners.prefix(100).map(\.element))
    }

    @discardableResult
    public mutating func record(
        kind: ClipboardHistoryItemKind,
        title: String,
        detail: String?,
        searchText: String? = nil,
        deduplicationKey: String,
        copiedAt: Date,
        capacity: Int = 100,
        preservingKeys: Set<String> = [],
        orderedByCopyTime: Bool = false,
        idProvider: () -> String = { UUID().uuidString }
    ) -> ClipboardHistoryItem {
        if orderedByCopyTime, let existing = items.first(where: { $0.deduplicationKey == deduplicationKey }),
           existing.copiedAt > copiedAt { return existing }
        let existingID = items.first { $0.deduplicationKey == deduplicationKey }?.id
        let item = ClipboardHistoryItem(
            id: existingID ?? idProvider(),
            kind: kind,
            title: title,
            detail: detail,
            searchText: searchText,
            copiedAt: copiedAt,
            deduplicationKey: deduplicationKey
        )
        items.removeAll { $0.deduplicationKey == deduplicationKey }
        items.insert(item, at: 0)
        if orderedByCopyTime {
            items = items.enumerated().sorted {
                if $0.element.copiedAt == $1.element.copiedAt { return $0.offset < $1.offset }
                return $0.element.copiedAt > $1.element.copiedAt
            }.map(\.element)
        }
        let retained = items.filter { preservingKeys.contains($0.deduplicationKey) }
        let ordinary = items.filter { !preservingKeys.contains($0.deduplicationKey) }
        items = Array((retained + ordinary).prefix(min(100, max(max(1, capacity), retained.count))))
        return item
    }

    public mutating func delete(id: String) {
        items.removeAll { $0.id == id }
    }

    public mutating func clear() {
        items.removeAll()
    }

    public func snapshot() -> ClipboardHistorySnapshot {
        ClipboardHistorySnapshot(items: items)
    }
}

public struct ScreenshotHistoryItem: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let path: String
    public let modifiedAt: Date

    public init(id: String, name: String, path: String, modifiedAt: Date) {
        self.id = id
        self.name = name
        self.path = path
        self.modifiedAt = modifiedAt
    }
}

public enum ScreenshotFolderFailure: Equatable, Sendable {
    case permissionDenied
    case missing
    case readFailed
}

public enum ScreenshotScanStatus: Equatable, Sendable {
    case loading
    case ready
    case unavailable(directoryPath: String, reason: ScreenshotFolderFailure)

    public var isReady: Bool { self == .ready }
    public var needsFolderPermission: Bool {
        if case .unavailable(_, .permissionDenied) = self { return true }
        return false
    }
    public var title: String {
        switch self {
        case .loading: L10n.tr("Yükleniyor")
        case .ready: L10n.tr("Hazır")
        case .unavailable(_, .permissionDenied): L10n.tr("İzin gerekiyor")
        case .unavailable: L10n.tr("Klasör okunamadı")
        }
    }
    public var explanation: String? {
        switch self {
        case .loading: L10n.tr("Ekran görüntüsü klasörü taranıyor.")
        case .ready: nil
        case .unavailable(_, .permissionDenied): L10n.tr("Ekran görüntüsü klasörüne erişim gerekiyor. Önceki kayıtlar korunuyor.")
        case .unavailable(_, .missing): L10n.tr("Ekran görüntüsü klasörü bulunamadı. Disk bağlantısını ve klasör konumunu kontrol edin. Önceki kayıtlar korunuyor.")
        case .unavailable: L10n.tr("Ekran görüntüsü klasörü şu anda okunamıyor. Önceki kayıtlar korunuyor; yeniden deneyebilirsiniz.")
        }
    }
}

public struct ScreenshotHistorySnapshot: Equatable, Sendable {
    public let items: [ScreenshotHistoryItem]
    public let scanStatus: ScreenshotScanStatus
    public let scanStartedAtUptime: TimeInterval?

    public init(items: [ScreenshotHistoryItem], scanStatus: ScreenshotScanStatus = .ready,
                scanStartedAtUptime: TimeInterval? = nil) {
        self.scanStatus = scanStatus
        self.scanStartedAtUptime = scanStartedAtUptime
        var ids = Set<String>()
        var paths = Set<String>()
        self.items = Array(items.filter {
            guard !ids.contains($0.id), !paths.contains($0.path) else { return false }
            ids.insert($0.id)
            paths.insert($0.path)
            return true
        }.prefix(20))
    }

    public func firstExistingItem(fileExists: (String) -> Bool) -> ScreenshotHistoryItem? {
        items.first { fileExists($0.path) }
    }

    public func existingItems(fileExists: (String) -> Bool) -> [ScreenshotHistoryItem] {
        items.filter { fileExists($0.path) }
    }

    // Scan ordering is not visible content and must not trigger redraws by itself.
    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.items == rhs.items && lhs.scanStatus == rhs.scanStatus
    }
}

public enum HistoryFileAvailability: Equatable, Sendable {
    case present
    case missing
    case unavailable
}

public struct ScreenshotHistoryState: Equatable, Sendable {
    public private(set) var items: [ScreenshotHistoryItem]
    public private(set) var scanStatus: ScreenshotScanStatus
    public private(set) var scanStartedAtUptime: TimeInterval?

    public init(items: [ScreenshotHistoryItem] = [], scanStatus: ScreenshotScanStatus = .ready,
                scanStartedAtUptime: TimeInterval? = nil) {
        self.items = Self.sortedLimited(items)
        self.scanStatus = scanStatus
        self.scanStartedAtUptime = scanStartedAtUptime
    }

    @discardableResult
    public mutating func merge(_ snapshot: ScreenshotHistorySnapshot, capacity: Int = 100) -> Bool {
        if let incoming = snapshot.scanStartedAtUptime {
            guard incoming.isFinite, incoming >= 0,
                  incoming >= (scanStartedAtUptime ?? 0) else { return false }
            scanStartedAtUptime = incoming
        }
        scanStatus = snapshot.scanStatus
        if snapshot.scanStatus.isReady {
            items = Self.sortedLimited(snapshot.items + items, capacity: capacity)
        }
        return true
    }

    public mutating func discardScansStarted(before uptime: TimeInterval) {
        guard uptime.isFinite, uptime >= 0 else { return }
        scanStartedAtUptime = max(scanStartedAtUptime ?? 0, uptime)
    }

    public mutating func delete(id: String) {
        items.removeAll { $0.id == id }
    }

    public mutating func removeMissingFiles(fileExists: (String) -> Bool) {
        items.removeAll { !fileExists($0.path) }
    }

    public mutating func removeMissingFiles(availability: (String) -> HistoryFileAvailability) {
        items.removeAll { availability($0.path) == .missing }
    }

    public mutating func clear() {
        items.removeAll()
    }

    public func snapshot() -> ScreenshotHistorySnapshot {
        ScreenshotHistorySnapshot(items: items, scanStatus: scanStatus, scanStartedAtUptime: scanStartedAtUptime)
    }

    private static func sortedLimited(
        _ items: [ScreenshotHistoryItem],
        capacity: Int = 100
    ) -> [ScreenshotHistoryItem] {
        var ids = Set<String>()
        var paths = Set<String>()
        return Array(items.enumerated().sorted {
            if $0.element.modifiedAt == $1.element.modifiedAt { return $0.offset < $1.offset }
            return $0.element.modifiedAt > $1.element.modifiedAt
        }.map(\.element).filter {
            guard !ids.contains($0.id), !paths.contains($0.path) else { return false }
            ids.insert($0.id)
            paths.insert($0.path)
            return true
        }.prefix(min(100, max(1, capacity))))
    }
}

public enum MirrorStatus: Equatable, Sendable {
    case ready
    case needsPermission
    case unavailable
}

public struct MirrorSnapshot: Equatable, Sendable {
    public let status: MirrorStatus

    public init(status: MirrorStatus) {
        self.status = status
    }
}

public struct ReminderItem: Equatable, Sendable {
    public let title: String
    public let dueText: String?

    public init(title: String, dueText: String?) {
        self.title = title
        self.dueText = dueText
    }
}

public struct ReminderSnapshot: Equatable, Sendable {
    public let status: PermissionBackedStatus
    public let items: [ReminderItem]

    public init(status: PermissionBackedStatus, items: [ReminderItem]) {
        self.status = status
        self.items = items
    }
}

public struct SystemControlSnapshot: Equatable, Sendable {
    public let volumePercent: Int?
    public let isMuted: Bool

    public init(volumePercent: Int?, isMuted: Bool) {
        self.volumePercent = volumePercent
        self.isMuted = isMuted
    }
}

public enum AwakeMode: String, Equatable, Sendable {
    case off
    case timed
    case indefinite
}

public enum AwakeDurationOption: Equatable, Hashable, Sendable {
    case fifteenMinutes
    case thirtyMinutes
    case oneHour
    case indefinite
    case custom(minutes: Int)
    case until(Date)
    case add(minutes: Int)

    public static let presetOptions: [AwakeDurationOption] = [
        .fifteenMinutes,
        .thirtyMinutes,
        .oneHour,
        .indefinite
    ]

    public var title: String {
        switch self {
        case .fifteenMinutes:
            return L10n.tr("15 dk")
        case .thirtyMinutes:
            return L10n.tr("30 dk")
        case .oneHour:
            return L10n.tr("1 saat")
        case .indefinite:
            return L10n.tr("Süresiz")
        case .custom(let minutes):
            return L10n.tr("\(minutes) dk")
        case .until(let date):
            let components = Calendar.current.dateComponents([.hour, .minute], from: date)
            return L10n.tr("\(components.hour ?? 0, specifier: "%02d"):\(components.minute ?? 0, specifier: "%02d")'a kadar")
        case .add(let minutes):
            return L10n.tr("+\(minutes) dk")
        }
    }

    public var seconds: Int? {
        seconds(from: Date())
    }

    public func seconds(from now: Date) -> Int? {
        switch self {
        case .fifteenMinutes:
            return 15 * 60
        case .thirtyMinutes:
            return 30 * 60
        case .oneHour:
            return 60 * 60
        case .indefinite:
            return nil
        case .custom(let minutes):
            return max(1, minutes) * 60
        case .until(let date):
            return max(1, Int(ceil(date.timeIntervalSince(now))))
        case .add(let minutes):
            return max(1, minutes) * 60
        }
    }

}
