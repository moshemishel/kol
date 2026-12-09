import Cocoa

// `Kol --selftest …`: checks from a terminal, without the microphone (see SelfTest.swift).
// The log goes to stderr: a check never writes the owner's Kol.log.
if let i = CommandLine.arguments.firstIndex(of: "--selftest") {
    Log.sink = .stderr
    MainActor.assumeIsolated { SelfTest.run(Array(CommandLine.arguments[(i + 1)...])) }
}

let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.setActivationPolicy(.accessory)   // menu bar only: no Dock icon
app.run()
