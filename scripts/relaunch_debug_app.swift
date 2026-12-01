import AppKit
import Foundation

// Use running application objects, never Launch Services' ambiguous bundle-ID
// AppleEvent lookup or a process-name signal. A cancelled quit stays cancelled.
func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func wait(until deadline: Date, condition: () -> Bool) -> Bool {
    while !condition() {
        guard Date() < deadline else { return false }
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
    }
    return true
}

func canonical(_ url: URL) -> URL {
    url.standardizedFileURL.resolvingSymlinksInPath()
}

let arguments = CommandLine.arguments
guard arguments.count == 4, let timeout = Double(arguments[3]), timeout > 0 else {
    fail("Kullanım: relaunch_debug_app quit bundleID süre | start uygulamaYolu süre")
}
let deadline = Date().addingTimeInterval(timeout)
switch arguments[1] {
case "quit":
    let identifier = arguments[2]
    let applications = NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
    for application in applications where !application.isTerminated {
        guard application.terminate() else {
            fail("Uygulama normal kapatmayı kabul etmedi; açık çalışmalar korunuyor. PID: \(application.processIdentifier)")
        }
    }
    guard wait(until: deadline, condition: {
        NSRunningApplication.runningApplications(withBundleIdentifier: identifier).isEmpty
    }) else {
        fail("Uygulama kapanmadı veya kapatma iptal edildi; derleme ve yeniden başlatma durduruldu. Açık çalışmaları kaydedip yeniden deneyin.")
    }
case "start":
    let target = canonical(URL(fileURLWithPath: arguments[2], isDirectory: true))
    guard let bundle = Bundle(url: target), let identifier = bundle.bundleIdentifier,
          let expectedVersion = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
          let expectedBuild = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String else {
        fail("Hedef uygulamanın kimliği veya sürümü okunamadı.")
    }
    guard NSRunningApplication.runningApplications(withBundleIdentifier: identifier).isEmpty else {
        fail("Başka bir uygulama kopyası çalışıyor; yeniden başlatma durduruldu.")
    }
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.createsNewApplicationInstance = true
    var completed = false
    var started: NSRunningApplication?
    var launchError: Error?
    NSWorkspace.shared.openApplication(at: target, configuration: configuration) { application, error in
        started = application
        launchError = error
        completed = true
    }
    guard wait(until: deadline, condition: { completed }) else {
        fail("Uygulama açma isteği zaman aşımına uğradı.")
    }
    if let launchError { fail("Uygulama açılamadı: \(launchError.localizedDescription)") }
    guard let application = started, let runningURL = application.bundleURL,
          canonical(runningURL) == target, application.bundleIdentifier == identifier else {
        fail("Açılan uygulama hedef kopyayla eşleşmiyor.")
    }
    // Launch completion precedes the app's single-instance check. Wait for its
    // event loop to finish launching so a silently exited copy cannot pass.
    guard wait(until: deadline, condition: { application.isTerminated || application.isFinishedLaunching }),
          !application.isTerminated else {
        fail("Yeni uygulama çalışır durumda kalmadı.")
    }
    guard let runningBundle = Bundle(url: runningURL),
          runningBundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == expectedVersion,
          runningBundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String == expectedBuild,
          NSRunningApplication.runningApplications(withBundleIdentifier: identifier).contains(where: {
              $0.processIdentifier == application.processIdentifier && !$0.isTerminated
          }) else {
        fail("Çalışan uygulamanın yolu, sürümü veya süreci doğrulanamadı.")
    }
    print("Doğrulanan uygulama: \(target.path) — \(expectedVersion) (\(expectedBuild)), PID \(application.processIdentifier)")
default:
    fail("Bilinmeyen yeniden başlatma işlemi.")
}
