import AppKit

if CommandLine.arguments.contains("--inspect") {
    MainActor.assumeIsolated { SpotlightAssistant.printDiagnostics() }
    exit(0)
}

MainActor.assumeIsolated {
    let application = NSApplication.shared
    let delegate = AppDelegate()
    application.delegate = delegate
    application.run()
}
