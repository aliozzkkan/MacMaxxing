import Foundation
import IOKit

public enum SystemPowerMetricsReader {
    public static func read() -> PowerMetrics? {
        // Süreç başlatmadan IOKit ile oku; sonuç yoksa eski ioreg yoluna dön.
        if let properties = readSmartBatteryProperties(),
           let metrics = PowerMetricsParser.parse(parserText(from: properties)) {
            return metrics
        }

        guard let output = runIOReg() else {
            return nil
        }

        return PowerMetricsParser.parse(output)
    }

    /// Ayrıştırıcının tükettiği anahtarlar.
    static let integerKeys = [
        "Watts", "SystemPowerIn", "CurrentCapacity", "Voltage", "InstantAmperage", "Amperage",
        "BatteryPower", "SystemLoad", "AvgTimeToFull", "AvgTimeToEmpty", "TimeRemaining"
    ]
    static let booleanKeys = ["IsCharging", "ExternalConnected"]

    /// `ioreg` çıktısındaki gibi `"Anahtar" = değer` satırları üretir; böylece ayrıştırıcı tek kaynak kalır.
    /// Önce üst düzey, yoksa iç içe sözlüklerde ilk eşleşme alınır (metin ayrıştırıcıyla aynı).
    /// Tamsayılar işaretli yazılır (ioreg işaretsiz 64-bit basar, ayrıştırıcı ikisini de kabul eder);
    /// boolean olmayan `IsCharging` gibi değerler ioreg metnindeki gibi atlanır.
    static func parserText(from properties: [String: Any]) -> String {
        var lines: [String] = []
        for key in integerKeys {
            if let value = firstValue(for: key, in: properties, where: { integer(from: $0) != nil }),
               let number = integer(from: value) {
                lines.append("\"\(key)\" = \(number)")
            }
        }
        for key in booleanKeys {
            if let value = firstValue(for: key, in: properties, where: { boolean(from: $0) != nil }),
               let flag = boolean(from: value) {
                lines.append("\"\(key)\" = \(flag ? "Yes" : "No")")
            }
        }
        return lines.joined(separator: "\n")
    }

    private static func firstValue(for key: String, in dictionary: [String: Any],
                                   where accepts: (Any) -> Bool) -> Any? {
        if let value = dictionary[key], accepts(value) {
            return value
        }
        for nested in dictionary.keys.sorted() {
            if let child = dictionary[nested] as? [String: Any],
               let found = firstValue(for: key, in: child, where: accepts) {
                return found
            }
        }
        return nil
    }

    private static func integer(from value: Any) -> Int64? {
        guard let number = value as? NSNumber,
              CFGetTypeID(number) == CFNumberGetTypeID(),
              !CFNumberIsFloatType(number as CFNumber) else {
            return nil
        }
        return number.int64Value
    }

    private static func boolean(from value: Any) -> Bool? {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else {
            return nil
        }
        return number.boolValue
    }

    private static func readSmartBatteryProperties() -> [String: Any]? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }

        var unmanaged: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &unmanaged, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let dictionary = unmanaged?.takeRetainedValue() as? [String: Any] else {
            return nil
        }
        return dictionary
    }

    private static func runIOReg() -> String? {
        ProcessCommandRunner.run(
            executablePath: "/usr/sbin/ioreg",
            arguments: ["-r", "-c", "AppleSmartBattery"],
            timeoutSeconds: 2
        )
    }
}
