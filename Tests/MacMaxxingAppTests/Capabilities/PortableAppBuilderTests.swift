import AppKit
import Foundation
@testable import MacMaxxingApp
import XCTest

/// Fake apps for the portable-app tests: an Info.plist and a bash executable, no signature.
enum PortableFixtures {
    static func uniqueBundleID() -> String { "io.appnor.portabletest.\(UUID().uuidString.lowercased())" }

    @discardableResult
    static func makeApp(
        in directory: URL, name: String, bundleID: String, version: String = "1.0",
        executable: String = "fakeexe", script: String? = nil, icon: Bool = false
    ) throws -> URL {
        let app = directory.appendingPathComponent("\(name).app", isDirectory: true)
        let macOS = app.appendingPathComponent("Contents/MacOS", isDirectory: true)
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
        var plist: [String: Any] = [
            "CFBundleName": name, "CFBundleIdentifier": bundleID, "CFBundleExecutable": executable,
            "CFBundleShortVersionString": version, "CFBundlePackageType": "APPL"
        ]
        if icon {
            let resources = app.appendingPathComponent("Contents/Resources", isDirectory: true)
            try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
            try Data("icns".utf8).write(to: resources.appendingPathComponent("App.icns"))
            plist["CFBundleIconFile"] = "App"
        }
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: app.appendingPathComponent("Contents/Info.plist"))
        let file = macOS.appendingPathComponent(executable)
        try (script ?? "#!/bin/bash\nexit 0\n").write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        return app
    }

    @discardableResult
    static func run(_ tool: String, _ arguments: [String], in directory: URL? = nil, environment: [String: String] = [:]) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.currentDirectoryURL = directory
        process.environment = ProcessInfo.processInfo.environment.merging(environment) { _, new in new }
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }
}

/// Base class: a temporary root and the preferences clean-up every test owes the real Mac.
class PortableTestCase: XCTestCase {
    var root: URL!
    var work: URL!
    var destination: URL!
    var bundleIDs: [String] = []

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("macmaxxing-portable-tests-\(UUID().uuidString)", isDirectory: true)
        work = root.appendingPathComponent("work", isDirectory: true)
        destination = root.appendingPathComponent("dest", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        for id in bundleIDs {
            try PortableFixtures.run("/usr/bin/defaults", ["delete", id])
            let plist = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Preferences/\(id).plist")
            XCTAssertFalse(FileManager.default.fileExists(atPath: plist.path), "no stray preferences for \(id)")
        }
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: destination.path)
        try? FileManager.default.removeItem(at: root)
    }

    func newBundleID() -> String {
        let id = PortableFixtures.uniqueBundleID()
        bundleIDs.append(id)
        return id
    }

    let builder = PortableAppBuilder(sandboxDetector: { _ in false })

    func names(in folder: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
    }
}

final class PortableAppBuilderTests: PortableTestCase {
    func testCreateFromAppBuildsTheExactLayout() throws {
        let id = newBundleID()
        let app = try PortableFixtures.makeApp(in: work, name: "Demo", bundleID: id, version: "2.3", icon: true)
        let folder = try builder.create(from: app, in: destination)

        XCTAssertEqual(folder.url.lastPathComponent, "Demo Portable")
        XCTAssertEqual(folder.name, "Demo")
        XCTAssertEqual(folder.version, "2.3")
        XCTAssertEqual(folder.state, .ready)
        XCTAssertEqual(names(in: folder.url), [".portable", "App", "Data", "Demo Portable.app", "Oku Beni.txt"])
        XCTAssertEqual(names(in: folder.url.appendingPathComponent("Data")), ["Home", "Preferences", "Sync"])
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: folder.url.appendingPathComponent("App/Demo.app/Contents/MacOS/fakeexe").path))

        let launcher = folder.url.appendingPathComponent("Demo Portable.app/Contents/MacOS/launcher")
        XCTAssertEqual(try String(contentsOf: launcher, encoding: .utf8), PortableAppLauncherScript.source)
        let mode = try FileManager.default.attributesOfItem(atPath: launcher.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o755)

        let info = try XCTUnwrap(NSDictionary(contentsOf: folder.url.appendingPathComponent("Demo Portable.app/Contents/Info.plist")) as? [String: Any])
        XCTAssertEqual(info["CFBundleIdentifier"] as? String, "io.appnor.portable.\(id)")
        XCTAssertEqual(info["CFBundleExecutable"] as? String, "launcher")
        XCTAssertEqual(info["CFBundleName"] as? String, "Demo Portable")
        XCTAssertEqual(info["CFBundlePackageType"] as? String, "APPL")
        XCTAssertEqual(info["LSUIElement"] as? Bool, true)
        XCTAssertEqual(info["CFBundleIconFile"] as? String, "App.icns")
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.url.appendingPathComponent("Demo Portable.app/Contents/Resources/App.icns").path))

        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: folder.url.appendingPathComponent(".portable/portable.json"))) as? [String: Any])
        XCTAssertEqual(json["schema"] as? Int, 1)
        XCTAssertEqual(json["bundleID"] as? String, id)
        XCTAssertEqual(json["appPath"] as? String, "App/Demo.app")
        XCTAssertNotNil(ISO8601DateFormatter().date(from: json["createdAt"] as? String ?? ""))
        let readme = try String(contentsOf: folder.url.appendingPathComponent("Oku Beni.txt"), encoding: .utf8)
        XCTAssertTrue(readme.contains("Keychain") && readme.contains("Anahtar Zinciri"))
    }

    func testAppWithoutIcnsGetsARenderedIcon() throws {
        let app = try PortableFixtures.makeApp(in: work, name: "NoIcon", bundleID: newBundleID())
        let folder = try builder.create(from: app, in: destination)
        let contents = folder.url.appendingPathComponent("NoIcon Portable.app/Contents")
        let info = try XCTUnwrap(NSDictionary(contentsOf: contents.appendingPathComponent("Info.plist")) as? [String: Any])
        XCTAssertEqual(info["CFBundleIconFile"] as? String, "AppIcon.icns")
        let icon = try XCTUnwrap(NSImage(contentsOf: contents.appendingPathComponent("Resources/AppIcon.icns")))
        XCTAssertGreaterThanOrEqual(icon.representations.count, 1)
    }

    func testUpdateRefreshesAnOlderLauncher() throws {
        let id = newBundleID()
        let folder = try builder.create(from: try PortableFixtures.makeApp(in: work, name: "Old", bundleID: id), in: destination)
        let launcher = folder.url.appendingPathComponent("Old Portable.app/Contents/MacOS/launcher")
        try "#!/bin/bash\n# old launcher\n".write(to: launcher, atomically: true, encoding: .utf8)
        let newer = work.appendingPathComponent("v2", isDirectory: true)
        try FileManager.default.createDirectory(at: newer, withIntermediateDirectories: true)
        _ = try builder.update(folder.url, from: try PortableFixtures.makeApp(in: newer, name: "Old", bundleID: id, version: "2.0"))
        XCTAssertEqual(try String(contentsOf: launcher, encoding: .utf8), PortableAppLauncherScript.source)
    }

    /// Opt-in: `MACMAXXING_PORTABLE_REAL_APP=/Applications/Some.app swift test --filter testRealSignedApp`.
    /// Copies a real, signed app and checks that the copy still verifies and the launcher is complete.
    func testRealSignedApp() throws {
        guard let path = ProcessInfo.processInfo.environment["MACMAXXING_PORTABLE_REAL_APP"] else {
            throw XCTSkip("set MACMAXXING_PORTABLE_REAL_APP to run")
        }
        let folder = try PortableAppBuilder().create(from: URL(fileURLWithPath: path), in: destination)
        let copy = folder.url.appendingPathComponent(folder.appPath)
        XCTAssertEqual(try PortableFixtures.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", copy.path]), 0)
        let launcher = try XCTUnwrap(try FileManager.default.contentsOfDirectory(atPath: folder.url.path).first { $0.hasSuffix(" Portable.app") })
        let info = try XCTUnwrap(NSDictionary(contentsOf: folder.url.appendingPathComponent("\(launcher)/Contents/Info.plist")) as? [String: Any])
        XCTAssertNotNil(info["CFBundleIconFile"])
        if let keep = ProcessInfo.processInfo.environment["MACMAXXING_PORTABLE_KEEP"] {
            _ = try PortableFixtures.run("/usr/bin/ditto", [folder.url.path, URL(fileURLWithPath: keep).appendingPathComponent(folder.url.lastPathComponent).path])
        }
    }

    func testConfigurationQuotesApostrophesAndCanBeSourced() throws {
        let id = newBundleID()
        let app = try PortableFixtures.makeApp(in: work, name: "O'Neil's $(Tool)", bundleID: id)
        let folder = try builder.create(from: app, in: destination)
        let conf = folder.url.appendingPathComponent(".portable/portable.conf").path
        let text = try String(contentsOfFile: conf, encoding: .utf8)
        XCTAssertTrue(text.contains("APP_NAME='O'\\''Neil'\\''s $(Tool)'"), text)

        let script = ". \"$1\"; printf '%s|%s|%s|%s|%s' \"$APP_NAME\" \"$BUNDLE_ID\" \"$APP_PATH\" \"$EXECUTABLE\" \"$MSG_ALREADY_RUNNING\""
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = ["-c", script, "bash", conf]
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let parts = String(decoding: data, as: UTF8.self).components(separatedBy: "|")
        XCTAssertEqual(parts[0], "O'Neil's $(Tool)")
        XCTAssertEqual(parts[1], id)
        XCTAssertEqual(parts[2], "App/O'Neil's $(Tool).app")
        XCTAssertEqual(parts[3], "fakeexe")
        XCTAssertTrue(parts[4].hasPrefix("O'Neil's $(Tool)"), "the message names the app")
        XCTAssertEqual(builder.read(folder.url)?.name, "O'Neil's $(Tool)")
    }

    func testSecondFolderGetsANumberedName() throws {
        let app = try PortableFixtures.makeApp(in: work, name: "Demo", bundleID: newBundleID())
        _ = try builder.create(from: app, in: destination)
        let second = try builder.create(from: app, in: destination)
        XCTAssertEqual(second.url.lastPathComponent, "Demo Portable 2")
    }

    func testCreateFromZip() throws {
        let app = try PortableFixtures.makeApp(in: work, name: "Zipped", bundleID: newBundleID())
        let zip = root.appendingPathComponent("Zipped.zip")
        try PortableFixtures.run("/usr/bin/ditto", ["-c", "-k", "--keepParent", app.path, zip.path])
        let folder = try builder.create(from: zip, in: destination)
        XCTAssertEqual(folder.url.lastPathComponent, "Zipped Portable")
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.url.appendingPathComponent("App/Zipped.app/Contents/Info.plist").path))
    }

    func testCreateFromDiskImageAndDetaches() throws {
        let id = newBundleID()
        let staging = root.appendingPathComponent("image-src", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        try PortableFixtures.makeApp(in: staging, name: "Imaged", bundleID: id)
        let image = root.appendingPathComponent("Imaged.dmg")
        let volume = "PortableTest\(UUID().uuidString.prefix(6))"
        XCTAssertEqual(try PortableFixtures.run("/usr/bin/hdiutil", ["create", "-srcfolder", staging.path, "-volname", volume, "-format", "UDZO", "-quiet", image.path]), 0)
        let folder = try builder.create(from: image, in: destination)
        XCTAssertEqual(folder.name, "Imaged")
        XCTAssertFalse(FileManager.default.fileExists(atPath: "/Volumes/\(volume)"), "the image is detached again")
    }

    func testCreateFromPkgPayload() throws {
        let id = newBundleID()
        let pkgRoot = root.appendingPathComponent("pkgroot/Applications", isDirectory: true)
        try FileManager.default.createDirectory(at: pkgRoot, withIntermediateDirectories: true)
        try PortableFixtures.makeApp(in: pkgRoot, name: "Packed", bundleID: id)
        let pkg = root.appendingPathComponent("Packed.pkg")
        let status = try PortableFixtures.run("/usr/bin/pkgbuild", [
            "--root", root.appendingPathComponent("pkgroot").path, "--identifier", id, "--install-location", "/", pkg.path
        ])
        try XCTSkipIf(status != 0, "pkgbuild is not available")
        let folder = try builder.create(from: pkg, in: destination)
        XCTAssertEqual(folder.name, "Packed")
    }

    func testRefusals() throws {
        let sandboxed = PortableAppBuilder(sandboxDetector: { _ in true })
        let app = try PortableFixtures.makeApp(in: work, name: "Boxed", bundleID: newBundleID())
        XCTAssertThrowsError(try sandboxed.create(from: app, in: destination)) { XCTAssertEqual($0 as? PortableAppError, .sandboxed) }
        XCTAssertEqual(names(in: destination), [], "nothing is left behind")

        let broken = work.appendingPathComponent("Broken.app/Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: broken, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleName": "Broken"], format: .xml, options: 0)
            .write(to: broken.appendingPathComponent("Info.plist"))
        XCTAssertThrowsError(try builder.create(from: broken.deletingLastPathComponent(), in: destination)) { XCTAssertEqual($0 as? PortableAppError, .unsupported) }

        let empty = work.appendingPathComponent("empty", isDirectory: true)
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        let zip = root.appendingPathComponent("empty.zip")
        try PortableFixtures.run("/usr/bin/ditto", ["-c", "-k", "--keepParent", empty.path, zip.path])
        XCTAssertThrowsError(try builder.create(from: zip, in: destination)) { XCTAssertEqual($0 as? PortableAppError, .noApp) }
        XCTAssertThrowsError(try builder.create(from: root.appendingPathComponent("x.txt"), in: destination)) { XCTAssertEqual($0 as? PortableAppError, .noApp) }

        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: destination.path)
        XCTAssertThrowsError(try builder.create(from: app, in: destination)) { XCTAssertEqual($0 as? PortableAppError, .readOnly) }
    }

    func testInspectFlags() throws {
        let app = try PortableFixtures.makeApp(in: work, name: "Flags", bundleID: newBundleID())
        try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents/Library/SystemExtensions/x.systemextension"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents/Frameworks/Electron Framework.framework"), withIntermediateDirectories: true)
        let info = builder.inspect(app)
        XCTAssertTrue(info.hasSystemExtension)
        XCTAssertFalse(info.hasHelperTool)
        XCTAssertTrue(info.electron)
        XCTAssertEqual(info.warning, "systemExtension")
        XCTAssertEqual(info.executable, "fakeexe")
        XCTAssertFalse(PortableAppBuilder.codesignSandboxDetector(app), "an unsigned app is not sandboxed")
    }

    func testUpdateKeepsDataAndRefusesAnotherApp() throws {
        let id = newBundleID()
        let app = try PortableFixtures.makeApp(in: work, name: "Demo", bundleID: id, version: "1.0")
        let folder = try builder.create(from: app, in: destination)
        let keep = folder.url.appendingPathComponent("Data/Home/keep.txt")
        try "mine".write(to: keep, atomically: true, encoding: .utf8)

        let other = try PortableFixtures.makeApp(in: root.appendingPathComponent("other", isDirectory: true), name: "Demo", bundleID: newBundleID())
        XCTAssertThrowsError(try builder.update(folder.url, from: other)) { XCTAssertEqual($0 as? PortableAppError, .differentApp) }

        let newer = try PortableFixtures.makeApp(in: root.appendingPathComponent("newer", isDirectory: true), name: "Demo", bundleID: id, version: "2.0", script: "#!/bin/bash\n# v2\n")
        let updated = try builder.update(folder.url, from: newer)
        XCTAssertEqual(updated.version, "2.0")
        XCTAssertEqual(try String(contentsOf: keep, encoding: .utf8), "mine")
        XCTAssertTrue(try String(contentsOf: folder.url.appendingPathComponent("App/Demo.app/Contents/MacOS/fakeexe"), encoding: .utf8).contains("# v2"))
        XCTAssertEqual(names(in: folder.url.appendingPathComponent("App")), ["Demo.app"], "no staging left")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: folder.url.appendingPathComponent(".portable/portable.json"))) as? [String: Any])
        XCTAssertEqual(json["version"] as? String, "2.0")
    }

    func testUpdateRefusesWhileRunning() throws {
        let id = newBundleID()
        let app = try PortableFixtures.makeApp(in: work, name: "Demo", bundleID: id)
        let folder = try builder.create(from: app, in: destination)
        let lock = folder.url.appendingPathComponent(".portable/running.lock", isDirectory: true)
        try FileManager.default.createDirectory(at: lock, withIntermediateDirectories: true)
        try "\(getpid())".write(to: lock.appendingPathComponent("pid"), atomically: true, encoding: .utf8)
        XCTAssertEqual(builder.read(folder.url)?.state, .running)
        XCTAssertThrowsError(try builder.update(folder.url, from: app)) { XCTAssertEqual($0 as? PortableAppError, .running) }
        try "999999".write(to: lock.appendingPathComponent("pid"), atomically: true, encoding: .utf8)
        XCTAssertEqual(builder.read(folder.url)?.state, .ready, "a dead pid is not running")
    }

    func testScanAndReadStates() throws {
        let app = try PortableFixtures.makeApp(in: work, name: "Demo", bundleID: newBundleID())
        let nested = destination.appendingPathComponent("nested", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        let first = try builder.create(from: app, in: destination)
        let second = try builder.create(from: app, in: nested)
        try FileManager.default.createDirectory(at: destination.appendingPathComponent("plain"), withIntermediateDirectories: true)

        let found = builder.scan([destination])
        XCTAssertEqual(Set(found.map(\.url.lastPathComponent)), ["Demo Portable"])
        XCTAssertEqual(found.count, 2)
        try FileManager.default.removeItem(at: second.url.appendingPathComponent("App/Demo.app"))
        XCTAssertEqual(builder.read(second.url)?.state, .missing)
        XCTAssertEqual(builder.read(first.url)?.state, .ready)
        XCTAssertNil(builder.read(destination.appendingPathComponent("plain")))
    }

    /// Runs the generated launcher against a fake home: app data lands in Data/, this "Mac" stays clean.
    func testLauncherKeepsDataInTheFolderAndTheMacClean() throws {
        let id = newBundleID()
        let fakeHome = root.appendingPathComponent("home", isDirectory: true)
        let realLibrary = fakeHome.appendingPathComponent("Library", isDirectory: true)
        try FileManager.default.createDirectory(at: realLibrary.appendingPathComponent("Application Support"), withIntermediateDirectories: true)
        let script = """
        #!/bin/bash
        mkdir -p "$HOME/Library/Application Support/X"
        echo inside > "$HOME/Library/Application Support/X/a.txt"
        mkdir -p "$FAKE_REAL_LIB/Application Support/\(id)"
        echo stray > "$FAKE_REAL_LIB/Application Support/\(id)/b.txt"
        exit 0
        """
        let app = try PortableFixtures.makeApp(in: work, name: "Demo", bundleID: id, script: script)
        let folder = try builder.create(from: app, in: destination)
        let before = names(in: realLibrary.appendingPathComponent("Application Support"))

        let status = try PortableFixtures.run(
            folder.url.appendingPathComponent("Demo Portable.app/Contents/MacOS/launcher").path, [],
            environment: ["HOME": fakeHome.path, "FAKE_REAL_LIB": realLibrary.path])
        XCTAssertEqual(status, 0)

        XCTAssertEqual(try String(contentsOf: folder.url.appendingPathComponent("Data/Home/Library/Application Support/X/a.txt"), encoding: .utf8), "inside\n")
        XCTAssertEqual(try String(contentsOf: folder.url.appendingPathComponent("Data/Sync/Application Support/\(id)/b.txt"), encoding: .utf8), "stray\n",
                       "what the app wrote into the real library was brought back into the folder")
        XCTAssertEqual(names(in: realLibrary.appendingPathComponent("Application Support")), before, "the Mac's library is as it was")
        XCTAssertFalse(FileManager.default.fileExists(atPath: realLibrary.appendingPathComponent("Application Support/X").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.url.appendingPathComponent(".portable/running.lock").path))
        XCTAssertTrue(try String(contentsOf: folder.url.appendingPathComponent(".portable/sync.list"), encoding: .utf8).contains("Application Support/\(id)"))
        XCTAssertEqual(names(in: realLibrary.appendingPathComponent("Caches")).filter { $0 != "io.appnor.portable" }, [])
    }
}
