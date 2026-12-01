import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import MacMaxxingWidgetRuntime
import XCTest

@MainActor
private final class FakeDevToolsPasteboard: DevToolsPasteboard {
    var text: String?
    var concealedFlags: [Bool] = []
    private(set) var changeCount = 0
    func string() -> String? { text }
    @discardableResult
    func setString(_ string: String, concealed: Bool) -> Int {
        text = string
        concealedFlags.append(concealed)
        changeCount += 1
        return changeCount
    }
    func clear() { text = nil; changeCount += 1 }
    /// Simulates another app copying something.
    func externalCopy(_ string: String) { text = string; changeCount += 1 }
}

@MainActor
final class DevToolsCapabilityTests: XCTestCase {
    func testBase64RoundTripAndUrlSafe() throws {
        XCTAssertEqual(DevTools.base64Encode("Merhaba dünya", urlSafe: false), "TWVyaGFiYSBkw7xueWE=")
        XCTAssertEqual(try DevTools.base64Decode("TWVyaGFiYSBkw7xueWE="), "Merhaba dünya")
        XCTAssertEqual(DevTools.base64Encode("??>>", urlSafe: true), "Pz8-Pg")
        XCTAssertEqual(try DevTools.base64Decode("Pz8-Pg"), "??>>")
        XCTAssertThrowsError(try DevTools.base64Decode("***"))
    }

    func testJsonFormatKeepsOrderAndReportsPosition() throws {
        XCTAssertEqual(try DevTools.jsonFormat("{\"b\":1,\"a\":[1,2.50],\"c\":{}}", minify: false),
                       "{\n  \"b\": 1,\n  \"a\": [\n    1,\n    2.50\n  ],\n  \"c\": {}\n}")
        XCTAssertEqual(try DevTools.jsonFormat("{ \"a\" : [ 1 , 2 ] }", minify: true), "{\"a\":[1,2]}")
        do {
            _ = try DevTools.jsonFormat("{\n  \"a\": 1,\n  \"b\": }", minify: false)
            XCTFail("expected a syntax error")
        } catch let failure as DevTools.Failure {
            XCTAssertEqual(failure.code, "invalidJSON")
            XCTAssertEqual(failure.line, 3)
            XCTAssertEqual(failure.column, 8)
        }
        XCTAssertThrowsError(try DevTools.jsonFormat("[1,]", minify: false))
        XCTAssertThrowsError(try DevTools.jsonFormat("{} x", minify: false))
    }

    func testHashes() throws {
        XCTAssertEqual(try DevTools.hash("abc", algorithm: "md5"), "900150983cd24fb0d6963f7d28e17f72")
        XCTAssertEqual(try DevTools.hash("abc", algorithm: "sha1"), "a9993e364706816aba3e25717850c26c9cd0d89d")
        XCTAssertEqual(try DevTools.hash("abc", algorithm: "SHA-256"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertEqual(try DevTools.hash("abc", algorithm: "sha512").prefix(16), "ddaf35a193617aba")
        XCTAssertThrowsError(try DevTools.hash("abc", algorithm: "crc"))
    }

    func testJwtDecodeDoesNotVerifyAndReadsTimes() throws {
        let header = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9"
        let payload = "eyJzdWIiOiIxMjMiLCJleHAiOjE3MDAwMDAwMDAsImlhdCI6MTY5OTk5OTAwMH0"
        let result = try DevTools.jwtDecode("\(header).\(payload).bogus-signature", now: Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertTrue(result.header.contains("\"alg\": \"HS256\""))
        XCTAssertTrue(result.payload.contains("\"sub\": \"123\""))
        XCTAssertEqual(result.times.map(\.name), ["exp", "iat"])
        XCTAssertEqual(result.times.first?.iso, "2023-11-14T22:13:20Z")
        XCTAssertEqual(result.expired, true)
        XCTAssertThrowsError(try DevTools.jwtDecode("nope"))
    }

    func testUrlUuidCaseAndTimestamp() throws {
        XCTAssertEqual(DevTools.urlEncode("a b&c=ü/?"), "a%20b%26c%3D%C3%BC%2F%3F")
        XCTAssertEqual(try DevTools.urlDecode("a%20b%26c"), "a b&c")
        XCTAssertThrowsError(try DevTools.urlDecode("%E0%A4%A"))
        let id = DevTools.uuid()
        XCTAssertNotNil(UUID(uuidString: id))
        XCTAssertEqual(id, id.lowercased())
        let upper = DevTools.uuid(uppercase: true)
        XCTAssertEqual(upper, upper.uppercased())
        let result = DevTools.caseConvert("parseHTTPResponse\nHello world-foo_bar")
        XCTAssertEqual(result.camel, "parseHttpResponse\nhelloWorldFooBar")
        XCTAssertEqual(result.snake, "parse_http_response\nhello_world_foo_bar")
        XCTAssertEqual(result.kebab, "parse-http-response\nhello-world-foo-bar")

        let zone = TimeZone(identifier: "Europe/Istanbul")!
        let date = try DevTools.timestamp("1700000000", timeZone: zone)
        XCTAssertTrue(date.fromEpoch)
        XCTAssertEqual(date.utc, "2023-11-14T22:13:20Z")
        XCTAssertEqual(date.local, "2023-11-15T01:13:20+03:00")
        XCTAssertEqual(try DevTools.timestamp("1700000000000", timeZone: zone).epochSeconds, 1_700_000_000)
        let epoch = try DevTools.timestamp("2023-11-14T22:13:20Z", timeZone: zone)
        XCTAssertFalse(epoch.fromEpoch)
        XCTAssertEqual(epoch.epochSeconds, 1_700_000_000)
        XCTAssertEqual(try DevTools.timestamp("2023-11-15 01:13:20", timeZone: zone).epochSeconds, 1_700_000_000)
        XCTAssertEqual(try DevTools.timestamp("", now: Date(timeIntervalSince1970: 42), timeZone: zone).epochSeconds, 42)
        XCTAssertThrowsError(try DevTools.timestamp("yarın", timeZone: zone))
    }

    func testQrProducesPngAndRejectsLongText() throws {
        let png = try DevTools.qrPNG("https://appnor.io")
        XCTAssertEqual(Array(png.prefix(4)), [0x89, 0x50, 0x4E, 0x47])
        XCTAssertNotNil(NSImage(data: png))
        XCTAssertThrowsError(try DevTools.qrPNG(String(repeating: "a", count: 2_000)))
        XCTAssertThrowsError(try DevTools.qrPNG(""))
    }

    private func makeCapability(_ board: FakeDevToolsPasteboard = FakeDevToolsPasteboard()) -> (DevToolsCapability, WidgetContentStore, FakeDevToolsPasteboard) {
        let content = WidgetContentStore()
        return (DevToolsCapability(content: content, pasteboard: { board }, clock: { Date(timeIntervalSince1970: 1_800_000_000) }), content, board)
    }

    func testCapabilityResultsAndLimits() async throws {
        let (capability, content, _) = makeCapability()
        XCTAssertNil(DevToolsCapability.permission)
        let hash = try await capability.invoke(method: "hash", arguments: .object(["input": .string("abc"), "algorithm": .string("md5")]))
        XCTAssertEqual(hash["output"]?.stringValue, "900150983cd24fb0d6963f7d28e17f72")
        let bad = try await capability.invoke(method: "jsonFormat", arguments: .object(["input": .string("{")]))
        XCTAssertEqual(bad["ok"], .bool(false))
        XCTAssertEqual(bad["error"]?.stringValue, "invalidJSON")
        let big = try await capability.invoke(method: "base64Encode", arguments: .object(["input": .string(String(repeating: "a", count: DevTools.maximumInputBytes + 1))]))
        XCTAssertEqual(big["error"]?.stringValue, "tooLarge")
        let uuids = try await capability.invoke(method: "uuid", arguments: .object(["count": .number(3)]))
        XCTAssertEqual(uuids["output"]?.stringValue?.split(separator: "\n").count, 3)
        let qr = try await capability.invoke(method: "qr", arguments: .object(["input": .string("hello")]))
        let handle = try XCTUnwrap(qr["handle"]?.stringValue)
        XCTAssertNotNil(content.image(for: handle))
        let again = try await capability.invoke(method: "qr", arguments: .object(["input": .string("hello")]))
        XCTAssertEqual(again["handle"]?.stringValue, handle)
        do {
            _ = try await capability.invoke(method: "nope", arguments: .object([:]))
            XCTFail("unknown method")
        } catch WidgetCapabilityError.unknownMethod {}
    }

    func testPasteboardIsGatedToOfficialUserActions() async throws {
        let board = FakeDevToolsPasteboard()
        board.text = "from clipboard"
        let (capability, _, _) = makeCapability(board)
        XCTAssertTrue(DevToolsCapability.userActionMethods.isSuperset(of: ["copy", "paste"]))
        let official = WidgetInstanceID(pageID: UUID(), widget: .package(WidgetPackageID(rawValue: "app.macmaxxing.dev-tools")))
        let pasted = try await capability.invoke(method: "paste", arguments: .object([:]), from: official)
        XCTAssertEqual(pasted["text"]?.stringValue, "from clipboard")
        _ = try await capability.invoke(method: "copy", arguments: .object(["text": .string("out")]), from: official)
        XCTAssertEqual(board.text, "out")
        XCTAssertEqual(board.concealedFlags, [false])
        let community = WidgetInstanceID(pageID: UUID(), widget: .package(WidgetPackageID(rawValue: "community.someone.tool")))
        do {
            _ = try await capability.invoke(method: "paste", arguments: .object([:]), from: community)
            XCTFail("community packages must not read the pasteboard")
        } catch WidgetCapabilityError.unavailable {}
        do {
            _ = try await capability.invoke(method: "paste", arguments: .object([:]))
            XCTFail("no instance, no pasteboard")
        } catch WidgetCapabilityError.unavailable {}
    }

    // MARK: Password generator

    func testPasswordLengthAndClassGuarantees() throws {
        for length in [4, 5, 20, 128] {
            for _ in 0..<40 {
                let text = try DevTools.password(.init(length: length))
                XCTAssertEqual(text.count, length)
                XCTAssertTrue(text.contains { DevTools.lowercaseLetters.contains($0) })
                XCTAssertTrue(text.contains { DevTools.uppercaseLetters.contains($0) })
                XCTAssertTrue(text.contains { DevTools.digitCharacters.contains($0) })
                XCTAssertTrue(text.contains { DevTools.symbolCharacters.contains($0) })
            }
        }
        let digitsOnly = try DevTools.password(.init(length: 30, upper: false, lower: false, digits: true, symbols: false))
        XCTAssertTrue(digitsOnly.allSatisfy { DevTools.digitCharacters.contains($0) })
    }

    func testPasswordExcludeAmbiguousAndNoCharset() throws {
        for _ in 0..<60 {
            let text = try DevTools.password(.init(length: 64, excludeAmbiguous: true))
            XCTAssertTrue(text.allSatisfy { !DevTools.ambiguousCharacters.contains($0) }, text)
        }
        XCTAssertThrowsError(try DevTools.password(.init(length: 12, upper: false, lower: false, digits: false, symbols: false))) {
            XCTAssertEqual(($0 as? DevTools.Failure)?.code, "noCharset")
        }
    }

    func testPasswordDistributionIsRoughlyUniform() throws {
        var counts = [Int](repeating: 0, count: 7)
        for _ in 0..<7_000 { counts[try DevTools.secureRandom(below: 7)] += 1 }
        for count in counts { XCTAssertTrue((800...1_200).contains(count), "\(counts)") }
        let sample = try DevTools.password(.init(length: 128, upper: false, lower: true, digits: false, symbols: false))
        XCTAssertGreaterThan(Set(sample).count, 15)
    }

    func testPasswordEntropyAndStrength() {
        XCTAssertEqual(DevTools.PasswordStrength(entropyBits: 30), .weak)
        XCTAssertEqual(DevTools.PasswordStrength(entropyBits: 50), .fair)
        XCTAssertEqual(DevTools.PasswordStrength(entropyBits: 80), .strong)
        XCTAssertEqual(DevTools.PasswordStrength(entropyBits: 120), .veryStrong)
        XCTAssertEqual(DevTools.passwordEntropyBits(.init(length: 10, upper: false, lower: false, digits: true, symbols: false)), 33.2)
    }

    func testPasswordCapabilityShapeCountAndErrors() async throws {
        let (capability, _, _) = makeCapability()
        let result = try await capability.invoke(method: "password", arguments: .object(["length": .number(16), "count": .number(3), "symbols": .bool(false)]))
        XCTAssertEqual(result["ok"], .bool(true))
        let lines = try XCTUnwrap(result["output"]?.stringValue).split(separator: "\n")
        XCTAssertEqual(lines.count, 3)
        XCTAssertTrue(lines.allSatisfy { $0.count == 16 })
        XCTAssertNotNil(result["entropyBits"])
        XCTAssertNotNil(result["strength"]?.stringValue)
        let clamped = try await capability.invoke(method: "password", arguments: .object(["length": .number(1_000), "count": .number(99)]))
        XCTAssertEqual(clamped["output"]?.stringValue?.split(separator: "\n").count, 10)
        XCTAssertEqual(clamped["output"]?.stringValue?.split(separator: "\n").first?.count, 128)
        let none = try await capability.invoke(method: "password", arguments: .object([
            "upper": .bool(false), "lower": .bool(false), "digits": .bool(false), "symbols": .bool(false)]))
        XCTAssertEqual(none["ok"], .bool(false))
        XCTAssertEqual(none["error"]?.stringValue, "noCharset")
    }

    func testPassphraseWordsSeparatorAndOptions() async throws {
        XCTAssertGreaterThanOrEqual(PasswordWordList.words.count, 1_000)
        XCTAssertEqual(Set(PasswordWordList.words).count, PasswordWordList.words.count)
        let (capability, _, _) = makeCapability()
        let plain = try await capability.invoke(method: "passphrase", arguments: .object(["words": .number(6), "separator": .string(".")]))
        let text = try XCTUnwrap(plain["output"]?.stringValue)
        XCTAssertEqual(text.split(separator: ".").count, 6)
        XCTAssertEqual(text, text.lowercased())
        XCTAssertGreaterThan(try XCTUnwrap(plain["entropyBits"]).doubleValue ?? 0, 60)
        let fancy = try await capability.invoke(method: "passphrase", arguments: .object([
            "words": .number(4), "capitalize": .bool(true), "includeNumber": .bool(true)]))
        let words = try XCTUnwrap(fancy["output"]?.stringValue).split(separator: "-")
        XCTAssertEqual(words.count, 4)
        XCTAssertTrue(words.allSatisfy { $0.first?.isUppercase == true })
        XCTAssertEqual(words.joined().filter(\.isNumber).count, 1)
    }

    func testConcealedCopyAndClearAfter() async throws {
        let board = FakeDevToolsPasteboard()
        let content = WidgetContentStore()
        let capability = DevToolsCapability(content: content, pasteboard: { board }, sleeper: { _ in })
        let official = WidgetInstanceID(pageID: UUID(), widget: .package(WidgetPackageID(rawValue: "app.macmaxxing.password-generator")))
        _ = try await capability.invoke(method: "copy", arguments: .object([
            "text": .string("s3cret"), "concealed": .bool(true), "clearAfter": .number(30)]), from: official)
        XCTAssertEqual(board.concealedFlags, [true])
        await capability.pendingClear?.value
        XCTAssertNil(board.text, "an untouched pasteboard is cleared")

        _ = try await capability.invoke(method: "copy", arguments: .object([
            "text": .string("s3cret"), "concealed": .bool(true), "clearAfter": .number(30)]), from: official)
        board.externalCopy("something else")
        await capability.pendingClear?.value
        XCTAssertEqual(board.text, "something else", "a pasteboard someone else changed is left alone")
    }
}
