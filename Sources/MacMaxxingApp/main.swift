import AppKit

let singleInstanceGuard = SingleInstanceGuard()
if singleInstanceGuard.acquire() {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
