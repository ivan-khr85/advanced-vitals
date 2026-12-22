import AppKit
import OSLog
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var menu: VitalsMenu?
    private var observations: [NSKeyValueObservation] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        menu = VitalsMenu()
        updateLoginItem()
        // `defaults write` changes these too.
        observations = [
            observe(\.openAtLogin) { [weak self] in self?.updateLoginItem() },
            observe(\.sharing) { [weak self] in self?.menu?.updateServer() },
            observe(\.port) { [weak self] in self?.menu?.updateServer() },
        ]
    }

    private func observe<Value>(_ key: KeyPath<UserDefaults, Value>, _ action: @escaping @MainActor () -> Void) -> NSKeyValueObservation {
        UserDefaults.standard.observe(key) { _, _ in Task { @MainActor in action() } }
    }

    private func updateLoginItem() {
        let loginItem = SMAppService.mainApp, openAtLogin = Preferences(.standard).openAtLogin
        guard openAtLogin != (loginItem.status == .enabled) else { return }
        do {
            try openAtLogin ? loginItem.register() : loginItem.unregister()
        } catch {
            Logger().error("Login item not changed: \(error.localizedDescription, privacy: .public)")
        }
    }
}

/// The names match the keys in `Preferences`, because key-value observing needs both.
private extension UserDefaults {
    @objc dynamic var openAtLogin: Bool { bool(forKey: Preferences.Key.openAtLogin) }
    @objc dynamic var sharing: String? { string(forKey: Preferences.Key.sharing) }
    @objc dynamic var port: Int { integer(forKey: Preferences.Key.port) }
}
