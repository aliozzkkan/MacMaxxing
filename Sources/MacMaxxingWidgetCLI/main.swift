// l10n:machine-file — developer CLI; its English usage and error messages are not app UI.
import AppKit
import CryptoKit
import Foundation
import MacMaxxingCore
import MacMaxxingWidgetTooling

// mxwidget: argument parsing only; all logic lives in MacMaxxingWidgetTooling.
// Exit codes: 0 success, 1 findings or failure, 2 usage error.

struct UsageError: Error { let message: String }

struct Arguments {
    var positional: [String] = []
    var flags: [String: String] = [:]
    var switches: Set<String> = []

    init(_ raw: [String], valueFlags: Set<String>, switchFlags: Set<String>) throws {
        var iterator = raw.makeIterator()
        while let item = iterator.next() {
            if item.hasPrefix("--") {
                if switchFlags.contains(item) {
                    switches.insert(item)
                } else if valueFlags.contains(item) {
                    guard let value = iterator.next() else { throw UsageError(message: "\(item) needs a value") }
                    flags[item] = value
                } else {
                    throw UsageError(message: "unknown flag \(item)")
                }
            } else {
                positional.append(item)
            }
        }
    }

    func required(_ flag: String) throws -> String {
        guard let value = flags[flag] else { throw UsageError(message: "missing \(flag)") }
        return value
    }
}

func printErr(_ text: String) {
    FileHandle.standardError.write(Data((text + "\n").utf8))
}

let usage = """
usage:
  mxwidget validate <dir> [--registry <file>] [--submitter <login>] [--published <index.json>] [--screenshots <dir>] [--json]
  mxwidget pack <dir> [-o <file-or-dir>]   (default: ./<id>-<version>.mxwidget; --out is the long form)
  mxwidget site --packages <dir> --registry <file> [--previous <dir>] --base-url <url> --key-env CATALOG_SIGNING_KEY --out <dir>
  mxwidget revocations --source <file> --key-env CATALOG_SIGNING_KEY --out <dir>
  mxwidget keygen --out <dir>
  mxwidget verify <index.json> <index.json.sig>
"""

func loadRegistry(_ path: String) throws -> [String: WidgetRegistryEntry] {
    guard let data = FileManager.default.contents(atPath: path),
          let registry = try? JSONDecoder().decode([String: WidgetRegistryEntry].self, from: data) else {
        throw UsageError(message: "cannot read registry \(path)")
    }
    return registry
}

func signingKey(envName: String) throws -> Curve25519.Signing.PrivateKey {
    guard let value = ProcessInfo.processInfo.environment[envName], !value.isEmpty else {
        throw UsageError(message: "environment variable \(envName) is empty")
    }
    do { return try KeyTool.privateKey(base64: value) } catch { throw UsageError(message: "\(envName) is not a valid key") }
}

func decodeIndex(_ data: Data) -> WidgetCatalogIndex? {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    return try? decoder.decode(WidgetCatalogIndex.self, from: data)
}

func runValidate(_ rest: [String]) async throws -> Int32 {
    let args = try Arguments(
        rest,
        valueFlags: ["--registry", "--submitter", "--published", "--screenshots"],
        switchFlags: ["--json"]
    )
    guard args.positional.count == 1 else { throw UsageError(message: "validate needs one <dir>") }
    let directory = URL(fileURLWithPath: args.positional[0])

    var options = ValidationOptions()
    options.submitter = args.flags["--submitter"]
    if let registryPath = args.flags["--registry"] { options.registry = try loadRegistry(registryPath) }
    if let screenshots = args.flags["--screenshots"] { options.screenshotsDirectory = URL(fileURLWithPath: screenshots) }
    if let publishedPath = args.flags["--published"] {
        guard let data = FileManager.default.contents(atPath: publishedPath), let index = decodeIndex(data) else {
            throw UsageError(message: "cannot read published index \(publishedPath)")
        }
        if let source = try? WidgetPackageDirectoryReader.read(directory: directory),
           let entry = index.packages.first(where: { $0.id == source.envelope.manifest.id }) {
            options.published = (entry.version, entry.sha256)
        }
    }

    let report = await WidgetValidationPipeline.run(
        directory: directory,
        options: options,
        systemImageExists: { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil }
    )
    if args.switches.contains("--json") {
        print(WidgetValidationPipeline.jsonOutput(report))
    } else if report.passed {
        print("OK")
    } else {
        for finding in report.findings {
            print("\(finding.code)\(finding.path.map { " [\($0)]" } ?? ""): \(finding.message)")
        }
    }
    return report.passed ? 0 : 1
}

func runPack(_ rest: [String]) async throws -> Int32 {
    let args = try Arguments(rest.map { $0 == "-o" ? "--out" : $0 }, valueFlags: ["--out"], switchFlags: [])
    guard args.positional.count == 1 else { throw UsageError(message: "pack needs one <dir>") }
    let result = try await WidgetPackaging.pack(
        directory: URL(fileURLWithPath: args.positional[0]),
        output: args.flags["--out"].map { URL(fileURLWithPath: $0) },
        systemImageExists: { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil }
    )
    guard let file = result.file else {
        for finding in result.report.findings {
            print("\(finding.code)\(finding.path.map { " [\($0)]" } ?? ""): \(finding.message)")
        }
        return 1
    }
    print(file.path)
    return 0
}

func runSite(_ rest: [String]) throws -> Int32 {
    let args = try Arguments(
        rest,
        valueFlags: ["--packages", "--registry", "--previous", "--base-url", "--key-env", "--out"],
        switchFlags: []
    )
    guard let baseURL = URL(string: try args.required("--base-url")) else { throw UsageError(message: "bad --base-url") }
    let key = try signingKey(envName: try args.required("--key-env"))
    let out = URL(fileURLWithPath: try args.required("--out"))
    let site = try CatalogSiteBuilder.build(
        packagesDirectory: URL(fileURLWithPath: try args.required("--packages")),
        registry: try loadRegistry(try args.required("--registry")),
        previousSite: args.flags["--previous"].map { URL(fileURLWithPath: $0) },
        baseURL: baseURL,
        signingKey: key,
        now: Date(),
        outputDirectory: out
    )
    print("site written to \(site.path)")
    return 0
}

func runRevocations(_ rest: [String]) throws -> Int32 {
    let args = try Arguments(rest, valueFlags: ["--source", "--key-env", "--out"], switchFlags: [])
    let key = try signingKey(envName: try args.required("--key-env"))
    let out = try CatalogSiteBuilder.buildRevocations(
        source: URL(fileURLWithPath: try args.required("--source")),
        signingKey: key,
        now: Date(),
        outputDirectory: URL(fileURLWithPath: try args.required("--out"))
    )
    print("revocations written to \(out.path)")
    return 0
}

func runKeygen(_ rest: [String]) throws -> Int32 {
    let args = try Arguments(rest, valueFlags: ["--out"], switchFlags: [])
    let result = try KeyTool.generate(into: URL(fileURLWithPath: try args.required("--out")))
    print("keyID: \(result.keyID)")
    print("publicKey: \(result.publicKeyBase64)")
    return 0
}

func runVerify(_ rest: [String]) throws -> Int32 {
    let args = try Arguments(rest, valueFlags: [], switchFlags: [])
    guard args.positional.count == 2,
          let index = FileManager.default.contents(atPath: args.positional[0]),
          let signature = FileManager.default.contents(atPath: args.positional[1]) else {
        throw UsageError(message: "verify needs <index.json> <sig>")
    }
    let verifier = CatalogVerifier(trusted: CatalogTrust.publicKeys, lastSequence: 0)
    do {
        let verified = try verifier.verifiedIndex(data: index, signatureBase64: signature)
        print("OK sequence \(verified.sequence), \(verified.packages.count) packages")
        return 0
    } catch {
        printErr("verification failed: \(error)")
        return 1
    }
}

func main() async -> Int32 {
    var arguments = Array(CommandLine.arguments.dropFirst())
    guard let command = arguments.first else {
        printErr(usage)
        return 2
    }
    arguments.removeFirst()
    do {
        switch command {
        case "validate": return try await runValidate(arguments)
        case "pack": return try await runPack(arguments)
        case "site": return try runSite(arguments)
        case "revocations": return try runRevocations(arguments)
        case "keygen": return try runKeygen(arguments)
        case "verify": return try runVerify(arguments)
        default:
            printErr("unknown command \(command)\n" + usage)
            return 2
        }
    } catch let error as UsageError {
        printErr("error: \(error.message)\n" + usage)
        return 2
    } catch {
        printErr("error: \(error.localizedDescription)")
        return 1
    }
}

exit(await main())
