import Cocoa

// `Kol --selftest …` checks the OpenAI side from a terminal, without the microphone (see SelfTest.swift).
if let i = CommandLine.arguments.firstIndex(of: "--selftest") {
    SelfTest.run(Array(CommandLine.arguments[(i + 1)...]))
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)   // menu bar only: no Dock icon, no window
app.run()
