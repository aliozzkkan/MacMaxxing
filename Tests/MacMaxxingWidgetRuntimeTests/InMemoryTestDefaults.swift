import Foundation

/// Test suites share values only inside this process; no CFPreferences writes reach disk.
/// Keep the UserDefaults-shaped interface so stores exercise their normal read/write paths.
class InMemoryTestDefaults: UserDefaults, @unchecked Sendable {
    private final class Storage: @unchecked Sendable {
        let lock = NSLock()
        var domains: [String: [String: Any]] = [:]
    }

    private static let storage = Storage()
    private let domain: String
    private var registered: [String: Any] = [:]

    override init?(suiteName: String?) {
        domain = suiteName ?? UUID().uuidString
        // This superclass instance is never used to read or write persisted preferences.
        super.init(suiteName: nil)
    }

    required init?(coder: NSCoder) { fatalError("Test defaults cannot be decoded") }

    override func object(forKey key: String) -> Any? {
        Self.storage.lock.lock()
        defer { Self.storage.lock.unlock() }
        return Self.storage.domains[domain]?[key] ?? registered[key]
    }

    override func set(_ value: Any?, forKey key: String) {
        Self.storage.lock.lock()
        defer { Self.storage.lock.unlock() }
        Self.storage.domains[domain, default: [:]][key] = value
    }

    override func removeObject(forKey key: String) { set(nil, forKey: key) }
    override func set(_ value: Int, forKey key: String) { set(NSNumber(value: value), forKey: key) }
    override func set(_ value: Float, forKey key: String) { set(NSNumber(value: value), forKey: key) }
    override func set(_ value: Double, forKey key: String) { set(NSNumber(value: value), forKey: key) }
    override func set(_ value: Bool, forKey key: String) { set(NSNumber(value: value), forKey: key) }
    override func set(_ value: URL?, forKey key: String) { set(value?.absoluteString, forKey: key) }
    override func string(forKey key: String) -> String? { object(forKey: key) as? String }
    override func array(forKey key: String) -> [Any]? { object(forKey: key) as? [Any] }
    override func dictionary(forKey key: String) -> [String: Any]? { object(forKey: key) as? [String: Any] }
    override func data(forKey key: String) -> Data? { object(forKey: key) as? Data }
    override func stringArray(forKey key: String) -> [String]? { object(forKey: key) as? [String] }
    override func integer(forKey key: String) -> Int { number(forKey: key)?.intValue ?? 0 }
    override func float(forKey key: String) -> Float { number(forKey: key)?.floatValue ?? 0 }
    override func double(forKey key: String) -> Double { number(forKey: key)?.doubleValue ?? 0 }
    override func bool(forKey key: String) -> Bool { number(forKey: key)?.boolValue ?? false }
    override func url(forKey key: String) -> URL? { string(forKey: key).flatMap(URL.init(string:)) }

    private func number(forKey key: String) -> NSNumber? {
        if let number = object(forKey: key) as? NSNumber { return number }
        if let string = object(forKey: key) as? NSString { return NSNumber(value: string.doubleValue) }
        return nil
    }

    override func dictionaryRepresentation() -> [String: Any] {
        Self.storage.lock.lock()
        defer { Self.storage.lock.unlock() }
        return registered.merging(Self.storage.domains[domain] ?? [:]) { _, value in value }
    }

    override func register(defaults values: [String: Any]) {
        Self.storage.lock.lock()
        defer { Self.storage.lock.unlock() }
        registered.merge(values) { _, value in value }
    }

    override func persistentDomain(forName name: String) -> [String: Any]? {
        Self.storage.lock.lock()
        defer { Self.storage.lock.unlock() }
        return Self.storage.domains[name]
    }

    override func setPersistentDomain(_ values: [String: Any], forName name: String) {
        Self.storage.lock.lock()
        defer { Self.storage.lock.unlock() }
        Self.storage.domains[name] = values
    }

    override func removePersistentDomain(forName name: String) {
        Self.storage.lock.lock()
        defer { Self.storage.lock.unlock() }
        Self.storage.domains.removeValue(forKey: name)
    }

    override func synchronize() -> Bool { true }
}
