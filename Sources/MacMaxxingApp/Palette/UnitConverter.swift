import Foundation

/// Offline unit conversion for the command palette ("12 km mil", "72 f c", "2 saat dk").
/// Pure and locale-aware; currencies are intentionally unsupported because they need a network.
enum UnitConverter {
    struct Conversion: Equatable {
        let value: Double
        let fromSymbol: String
        let toSymbol: String
        /// "12 km = 7,45645 mi"
        let display: String
        /// "7,45645 mi" – what ↩ copies.
        let copyText: String
    }

    private enum Category { case length, mass, temperature, volume, area, speed, time, data }

    private struct Unit {
        let category: Category
        let symbol: String
        /// Base value = (value + offset) * scale.
        let scale: Double
        let offset: Double

        func toBase(_ value: Double) -> Double { (value + offset) * scale }
        func fromBase(_ base: Double) -> Double { base / scale - offset }
    }

    // MARK: Table

    private static let definitions: [(Category, String, Double, Double, String)] = [
        // Length (m)
        (.length, "mm", 0.001, 0, "mm milimetre millimeter millimeters millimetre millimetres"),
        (.length, "cm", 0.01, 0, "cm santim santimetre centimeter centimeters centimetre centimetres"),
        (.length, "m", 1, 0, "m metre meter meters metres"),
        (.length, "km", 1000, 0, "km kilometre kilometer kilometers kilometres"),
        (.length, "in", 0.0254, 0, "in inc inch inches"),
        (.length, "ft", 0.3048, 0, "ft fit foot feet ayak"),
        (.length, "yd", 0.9144, 0, "yd yarda yard yards"),
        (.length, "mi", 1609.344, 0, "mi mil mile miles"),
        (.length, "nmi", 1852, 0, "nmi"),
        // Mass (kg)
        (.mass, "mg", 0.000_001, 0, "mg miligram milligram milligrams"),
        (.mass, "g", 0.001, 0, "g gr gram grams"),
        (.mass, "kg", 1, 0, "kg kilo kilogram kilograms"),
        (.mass, "t", 1000, 0, "t ton tons tonne tonnes"),
        (.mass, "lb", 0.453_592_37, 0, "lb lbs libre pound pounds"),
        (.mass, "oz", 0.028_349_523_125, 0, "oz ons ounce ounces"),
        // Temperature (°C)
        (.temperature, "°C", 1, 0, "c celsius santigrat"),
        (.temperature, "°F", 5.0 / 9.0, -32, "f fahrenheit"),
        (.temperature, "K", 1, -273.15, "k kelvin"),
        // Volume (L)
        (.volume, "ml", 0.001, 0, "ml mililitre milliliter milliliters millilitre millilitres"),
        (.volume, "l", 1, 0, "l lt litre liter liters litres"),
        (.volume, "m³", 1000, 0, "m3 metrekup"),
        (.volume, "gal", 3.785_411_784, 0, "gal galon gallon gallons"),
        (.volume, "qt", 0.946_352_946, 0, "qt quart quarts"),
        (.volume, "pt", 0.473_176_473, 0, "pt pint pints"),
        (.volume, "fl oz", 0.029_573_529_562_5, 0, "floz"),
        (.volume, "tbsp", 0.014_786_764_781_25, 0, "tbsp"),
        (.volume, "tsp", 0.004_928_921_593_75, 0, "tsp"),
        (.volume, "cup", 0.236_588_236_5, 0, "cup cups"),
        // Area (m²)
        (.area, "cm²", 0.0001, 0, "cm2"),
        (.area, "m²", 1, 0, "m2 metrekare"),
        (.area, "km²", 1_000_000, 0, "km2 kilometrekare"),
        (.area, "ha", 10_000, 0, "ha hektar hectare hectares"),
        (.area, "dönüm", 1000, 0, "donum"),
        (.area, "acre", 4046.856_422_4, 0, "acre acres akre"),
        (.area, "ft²", 0.092_903_04, 0, "ft2 sqft"),
        (.area, "in²", 0.000_645_16, 0, "in2 sqin"),
        (.area, "mi²", 2_589_988.110_336, 0, "mi2 sqmi"),
        // Speed (m/s)
        (.speed, "m/s", 1, 0, "m/s mps"),
        (.speed, "km/h", 1.0 / 3.6, 0, "km/h kmh kph km/sa km/saat"),
        (.speed, "mph", 0.447_04, 0, "mph mi/h"),
        (.speed, "kn", 1852.0 / 3600.0, 0, "kn kt kts knot knots dugum"),
        // Time (s)
        (.time, "ms", 0.001, 0, "ms milisaniye millisecond milliseconds"),
        (.time, "s", 1, 0, "s sn saniye sec second seconds"),
        (.time, "dk", 60, 0, "min dk dak dakika minute minutes"),
        (.time, "sa", 3600, 0, "h sa saat hr hour hours"),
        (.time, "gün", 86_400, 0, "d gun day days"),
        (.time, "hf", 604_800, 0, "hafta week weeks wk"),
        (.time, "yıl", 31_536_000, 0, "yil year years yr"),
        // Data (byte)
        (.data, "bit", 0.125, 0, "bit bits"),
        (.data, "B", 1, 0, "b byte bytes bayt"),
        (.data, "KB", 1e3, 0, "kb kilobyte kilobytes kilobayt"),
        (.data, "MB", 1e6, 0, "mb megabyte megabytes megabayt"),
        (.data, "GB", 1e9, 0, "gb gigabyte gigabytes gigabayt"),
        (.data, "TB", 1e12, 0, "tb terabyte terabytes terabayt"),
        (.data, "PB", 1e15, 0, "pb petabyte petabytes petabayt"),
        (.data, "KiB", 1024, 0, "kib kibibyte"),
        (.data, "MiB", 1_048_576, 0, "mib mebibyte"),
        (.data, "GiB", 1_073_741_824, 0, "gib gibibyte"),
        (.data, "TiB", 1_099_511_627_776, 0, "tib tebibyte")
    ]

    private static let index: [String: Unit] = {
        var result: [String: Unit] = [:]
        for (category, symbol, scale, offset, aliases) in definitions {
            let unit = Unit(category: category, symbol: symbol, scale: scale, offset: offset)
            for alias in aliases.split(separator: " ") { result[normalize(String(alias))] = unit }
        }
        return result
    }()

    private static let connectors: Set<String> = ["to", "in", "as", "into"]

    private static func normalize(_ token: String) -> String {
        var text = token
        for (from, to) in [("°", ""), ("º", ""), ("²", "2"), ("³", "3"), ("³", "3")] {
            text = text.replacingOccurrences(of: from, with: to)
        }
        while text.hasSuffix(".") { text.removeLast() }
        return PaletteTextFolding.fold(text)
    }

    // MARK: Parsing

    /// Accepts "12", "12,5", "12.5", "1.234,5", "1,234.5" and a leading sign.
    static func parseNumber(_ text: String) -> Double? {
        var body = text
        var sign = 1.0
        if body.hasPrefix("-") { sign = -1; body.removeFirst() } else if body.hasPrefix("+") { body.removeFirst() }
        guard !body.isEmpty, body.first?.isNumber == true || body.first == "." || body.first == "," else { return nil }
        let lastDot = body.lastIndex(of: "."), lastComma = body.lastIndex(of: ",")
        switch (lastDot, lastComma) {
        case (nil, nil): break
        case (let dot?, let comma?):
            let decimalIsDot = dot > comma
            body = body.replacingOccurrences(of: decimalIsDot ? "," : ".", with: "")
            if !decimalIsDot { body = body.replacingOccurrences(of: ",", with: ".") }
        case (_?, nil):
            if body.filter({ $0 == "." }).count > 1 { body = body.replacingOccurrences(of: ".", with: "") }
        case (nil, _?):
            if body.filter({ $0 == "," }).count > 1 { body = body.replacingOccurrences(of: ",", with: "") }
            else { body = body.replacingOccurrences(of: ",", with: ".") }
        }
        guard let value = Double(body), value.isFinite else { return nil }
        return sign * value
    }

    static func convert(_ input: String, locale: Locale = .current) -> Conversion? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 60 else { return nil }
        for arrow in ["->", "→", "="] { text = text.replacingOccurrences(of: arrow, with: " to ") }
        guard let match = text.firstMatch(of: /^([+-]?[0-9][0-9.,]*|[+-]?[.,][0-9]+)\s*(.*)$/) else { return nil }
        guard let value = parseNumber(String(match.1)) else { return nil }
        var tokens = match.2.split(whereSeparator: \.isWhitespace).map(String.init)
        if tokens.count == 3, connectors.contains(normalize(tokens[1])) { tokens.remove(at: 1) }
        guard tokens.count == 2,
              let from = index[normalize(tokens[0])], let target = index[normalize(tokens[1])],
              from.category == target.category, from.symbol != target.symbol else { return nil }
        let converted = target.fromBase(from.toBase(value))
        guard converted.isFinite else { return nil }
        let result = "\(format(converted, locale: locale)) \(target.symbol)"
        return Conversion(value: converted, fromSymbol: from.symbol, toSymbol: target.symbol,
                          display: "\(format(value, locale: locale)) \(from.symbol) = \(result)", copyText: result)
    }

    static func format(_ value: Double, locale: Locale) -> String {
        let clean = value == 0 ? 0 : value
        return clean.formatted(.number.locale(locale).grouping(.never).precision(.significantDigits(1...6)))
    }
}
