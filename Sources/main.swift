import AppKit

let arguments = Array(CommandLine.arguments.dropFirst())
// macOS itself may add arguments beginning with "-" when it opens an app.
if let first = arguments.first, !first.hasPrefix("-") {
    exit(CommandLineMode.run(arguments))
}

MainActor.assumeIsolated {
    let delegate = AppDelegate()
    let app = NSApplication.shared
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { app.run() }
}
