import AppKit

// macOS may add arguments of its own, such as -psn_0_12345 or -NSDocumentRevisionsDebugMode.
if let argument = CommandLine.arguments.dropFirst().first, argument.hasPrefix("--") {
    exit(Command.run(argument))
}
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
