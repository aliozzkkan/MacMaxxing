import Foundation

/// Compile this alongside Sources/MobileRecordingSafety.swift. No camera, Photos, or user files are touched.
@main
struct MobileRecordingSafetyTests {
    struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("MacMaxxing-Mobile-Safety-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let files = MobileRecordingFiles(directory: root.appendingPathComponent("Recordings", isDirectory: true))
        var checks = 0
        func check(_ condition: Bool, _ description: String) throws {
            guard condition else { throw Failure(description: description) }
            checks += 1
        }
        let video = Data("fixture: the sole recording copy".utf8)
        let first = try files.newRecordingURL()
        try check(!FileManager.default.fileExists(atPath: first.path), "URL reservation must not create a file that prevents AVCapture from recording")
        try video.write(to: first)
        let identity = try files.recordingIdentity(of: first)
        try check(try !files.completePhotoExport(of: first, saved: false, assetRequested: true, expectedIdentity: identity), "Failed Photos export must retain the recording")
        try check(try Data(contentsOf: first) == video, "Failed export must retain the exact original bytes")
        try check(try !files.completePhotoExport(of: first, saved: false, assetRequested: false, expectedIdentity: identity), "Denied authorization must not delete the recording")
        try check(try !files.completePhotoExport(of: first, saved: true, assetRequested: false, expectedIdentity: identity), "Empty successful Photos transaction is not a saved asset")

        let reopened = MobileRecordingFiles(directory: files.directory)
        try check(try reopened.pending().map(\.url).contains(first), "Retained recording must be recoverable after reopening storage")
        try check(try Data(contentsOf: first) == video, "Reopening must not replace retained content")
        let aliasedDirectory = root.appendingPathComponent("DirectoryAlias", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: aliasedDirectory, withDestinationURL: files.directory)
        let aliasedFile = aliasedDirectory.appendingPathComponent(first.lastPathComponent)
        try check(files.owns(aliasedFile), "Parent directory alias must identify the same owned recording")
        try check(MobileRecordingFiles.canonicalURL(aliasedFile) == first, "Canonical file URLs must match directory enumeration results")
        try check(try reopened.completePhotoExport(of: first, saved: true, assetRequested: true, expectedIdentity: identity), "Successful retry may remove the owned local copy")
        try check(!FileManager.default.fileExists(atPath: first.path), "Successful retry must remove its own recording")

        let edited = try files.newRecordingURL()
        try video.write(to: edited)
        let originalIdentity = try files.recordingIdentity(of: edited)
        let changedVideo = Data("fixture: edited video must remain local".utf8)
        try changedVideo.write(to: edited)
        try check(try !files.completePhotoExport(of: edited, saved: true, assetRequested: true, expectedIdentity: originalIdentity), "Successful export must not delete a subsequently edited recording")
        try check(try Data(contentsOf: edited) == changedVideo, "Edited recording bytes must survive export cleanup")
        let replacementIdentity = try files.recordingIdentity(of: edited)
        try video.write(to: edited, options: .atomic)
        try check(try !files.completePhotoExport(of: edited, saved: true, assetRequested: true, expectedIdentity: replacementIdentity), "Successful export must not delete a replacement at the same URL")
        try check(try !files.completePhotoExport(of: edited, saved: true, assetRequested: true, expectedIdentity: nil), "Export without a source identity must keep the local copy")

        let unknown = files.directory.appendingPathComponent("unrelated.mov")
        try video.write(to: unknown)
        var rejected = false
        do { _ = try files.completePhotoExport(of: unknown, saved: true, assetRequested: true, expectedIdentity: identity) }
        catch { rejected = true }
        try check(rejected && FileManager.default.fileExists(atPath: unknown.path), "Unknown local files must never be deleted")

        let outside = root.appendingPathComponent("MacMaxxing-\(UUID().uuidString).mov")
        try video.write(to: outside)
        rejected = false
        do { _ = try files.completePhotoExport(of: outside, saved: true, assetRequested: true, expectedIdentity: identity) }
        catch { rejected = true }
        try check(rejected && FileManager.default.fileExists(atPath: outside.path), "Valid name outside the owned directory must not be deleted")

        let link = files.directory.appendingPathComponent("MacMaxxing-\(UUID().uuidString).mov")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        try check(try !files.pending().map(\.id).contains(link.lastPathComponent), "Symlinks must not become recoverable recordings")
        rejected = false
        do { _ = try files.completePhotoExport(of: link, saved: true, assetRequested: true, expectedIdentity: identity) }
        catch { rejected = true }
        try check(rejected && FileManager.default.fileExists(atPath: outside.path), "Export cleanup must not follow a symlink")

        let empty = try files.newRecordingURL()
        try Data().write(to: empty)
        try check(try !files.pending().map(\.id).contains(empty.lastPathComponent), "Empty failed capture must not be offered as a video")

        let legacy = root.appendingPathComponent("Legacy", isDirectory: true)
        try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
        let old = legacy.appendingPathComponent("MacMaxxing-\(UUID().uuidString).mov")
        try video.write(to: old)
        let other = legacy.appendingPathComponent("another-app.mov")
        try video.write(to: other)
        try files.migrateLegacyRecordings(from: legacy)
        let adopted = files.directory.appendingPathComponent(old.lastPathComponent)
        try check(try Data(contentsOf: adopted) == video && !FileManager.default.fileExists(atPath: old.path), "Known legacy temporary video must migrate without byte loss")
        try check(FileManager.default.fileExists(atPath: other.path), "Migration must leave unrelated temporary files alone")
        try check(try files.pending().map(\.id).contains(adopted.lastPathComponent), "Adopted legacy video must appear in recovery")

        let collision = legacy.appendingPathComponent(adopted.lastPathComponent)
        let secondVideo = Data("fixture: separate copy".utf8)
        try secondVideo.write(to: collision)
        try files.migrateLegacyRecordings(from: legacy)
        try check(try Data(contentsOf: adopted) == video && Data(contentsOf: collision) == secondVideo, "Migration collision must preserve both copies")

        var lifecycle = MobileRecordingLifecycle()
        let a = URL(fileURLWithPath: "/fixture/A.mov")
        let b = URL(fileURLWithPath: "/fixture/B.mov")
        try check(lifecycle.begin(a), "First recording must begin")
        try check(!lifecycle.begin(b), "Finalizing active recording must prevent another start")
        try check(!lifecycle.requestStop() && lifecycle.stopRequested, "Stop before didStart must remain pending")
        try check(lifecycle.started(a), "didStart must honor the pending stop")
        try check(!lifecycle.finish(b) && lifecycle.activeURL == a, "Stale completion must not finish another file")
        try check(lifecycle.finish(a) && lifecycle.activeURL == nil, "Actual completion must release the active recording")
        try check(lifecycle.begin(b) && !lifecycle.stopRequested && !lifecycle.hasStarted, "Next recording must clear previous stop state")
        try check(!lifecycle.started(a) && !lifecycle.finish(a) && lifecycle.activeURL == b, "Old callbacks must not change the new recording")
        try check(!lifecycle.started(b) && lifecycle.requestStop(), "Stop after didStart must be applied immediately")
        try check(lifecycle.finish(b), "Second recording must finish normally")

        let flag = "AVRecordingFinishedFixture"
        try check(MobileRecordingLifecycle.completedSuccessfully(error: nil, successFlagKey: flag), "Nil error means completed capture")
        let playable = NSError(domain: "AVFixture", code: 1, userInfo: [flag: NSNumber(value: true)])
        try check(MobileRecordingLifecycle.completedSuccessfully(error: playable, successFlagKey: flag), "Playable capture with an AV warning must be accepted")
        let failed = NSError(domain: "AVFixture", code: 1, userInfo: [flag: NSNumber(value: false)])
        try check(!MobileRecordingLifecycle.completedSuccessfully(error: failed, successFlagKey: flag), "False success flag must reject failed capture")
        try check(!MobileRecordingLifecycle.completedSuccessfully(error: NSError(domain: "AVFixture", code: 1), successFlagKey: flag), "Error without success flag must not be accepted")
        print("PASS: \(checks) mobile recording safety checks")
    }
}
