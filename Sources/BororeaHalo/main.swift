import AppKit
// MARK: - Entry point

// Dev test runs (launch flags) may run beside the installed copy; everything else is single-instance.
if !Housekeeping.run() && !(devTools && CommandLine.arguments.count > 1) { exit(0) }

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
