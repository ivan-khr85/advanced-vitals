import AppKit

/// The menu in the menu bar. It measures only while it is open.
@MainActor
final class VitalsMenu: NSObject, NSMenuDelegate {
    private static let refreshInterval = Duration.seconds(2)
    private static let guide = URL(string: "https://github.com/ivan-khr85/advanced-vitals#use-the-numbers")!
    private static let activityMonitor = "com.apple.ActivityMonitor"

    private let defaults = UserDefaults.standard
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()
    private lazy var server = Server(fingerprint: { Preferences(.standard).token }) { [weak self] state in Task { @MainActor in self?.state = state } }
    private var state = Server.State.off { didSet { updateStatus() } }
    private var counters = Counters.now
    private var refreshing: Task<Void, Never>?

    /// The lines that change while the menu is open.
    private var processor: NSMenuItem?
    private var memory: NSMenuItem?
    private var power: NSMenuItem?
    private var battery: NSMenuItem?
    private var volumes: [NSMenuItem] = []
    private var status: NSMenuItem?

    override init() {
        super.init()
        let image = NSImage(systemSymbolName: "waveform.path.ecg.rectangle", accessibilityDescription: "Advanced Vitals")
        image?.isTemplate = true
        item.button?.image = image
        item.menu = menu
        menu.delegate = self
        menu.autoenablesItems = false
        updateServer()
    }

    func updateServer() {
        let preferences = Preferences(defaults)
        Task { await server.start(preferences.sharing, port: preferences.port) }
    }

    // MARK: The menu opens and closes

    func menuNeedsUpdate(_ menu: NSMenu) {
        counters = .now
        build(Vitals(from: counters, to: counters, drives: .now))
        // The port may be free again.
        if case .failed = state { updateServer() }
    }

    func menuWillOpen(_ menu: NSMenu) {
        refreshing = Task {
            // The first average comes soon, the next ones are steadier.
            var pause = Duration.milliseconds(500)
            while !Task.isCancelled {
                try? await Task.sleep(for: pause)
                guard !Task.isCancelled else { return }
                let start = counters
                counters = .now
                update(Vitals(from: start, to: counters, drives: .now))
                pause = Self.refreshInterval
            }
        }
    }

    func menuDidClose(_ menu: NSMenu) {
        refreshing?.cancel()
        refreshing = nil
    }

    // MARK: What it shows

    private func build(_ vitals: Vitals) {
        menu.removeAllItems()
        processor = add(Line("Processor", "…"), #selector(openActivityMonitor))
        memory = add(Line("Memory", vitals.memory.line), #selector(openActivityMonitor))
        power = vitals.power.map { add(Line("Power", $0.line), #selector(openActivityMonitor)) }
        battery = vitals.battery.map { add(Line("Battery", $0.line), #selector(openBatterySettings)) }

        menu.addItem(.sectionHeader(title: "Free Space"))
        volumes = vitals.volumes.map { add(Line($0.name, $0.line), #selector(openStorageSettings)) }

        if !vitals.ssds.isEmpty {
            menu.addItem(.sectionHeader(title: "SSD Wear"))
            for ssd in vitals.ssds {
                add(Line(ssd.name, ssd.line), nil).submenu = details(of: ssd)
            }
        }

        menu.addItem(.sectionHeader(title: "Share the Numbers"))
        let sharing = Preferences(defaults).sharing
        for (choice, title) in [(Sharing.off, "Only in This Menu"), (.mac, "With Apps on This Mac"), (.network, "With Devices on the Local Network")] {
            let item = add(title, #selector(share))
            item.state = sharing == choice ? .on : .off
            item.representedObject = choice.rawValue
        }
        if sharing != .off {
            menu.addItem(.separator())
            status = add("", #selector(copyAddress))
            updateStatus()
            add("Copy a New Token…", #selector(copyNewToken))
            add("Copy Configuration for Home Assistant", #selector(copyHomeAssistant))
            add("How to Use the Numbers…", #selector(openGuide))
        }

        menu.addItem(.separator())
        add("Open at Login", #selector(toggleOpenAtLogin)).state = Preferences(defaults).openAtLogin ? .on : .off
        add("Quit Advanced Vitals", #selector(NSApplication.terminate), to: NSApp)
    }

    private func update(_ vitals: Vitals) {
        processor?.show(Line("Processor", vitals.processor.line))
        memory?.show(Line("Memory", vitals.memory.line))
        if let line = vitals.power?.line { power?.show(Line("Power", line)) }
        if let line = vitals.battery?.line { battery?.show(Line("Battery", line)) }
        // A disk that came or went is there the next time.
        guard volumes.count == vitals.volumes.count else { return }
        for (item, volume) in zip(volumes, vitals.volumes) { item.show(Line(volume.name, volume.line)) }
    }

    private func updateStatus() {
        guard let status else { return }
        switch state {
        case .off: status.title = "Not shared"
        case .ready: status.title = "Copy \(address)"
        case .waiting: status.title = "Waiting for the network"
        case .failed(let reason): status.title = reason
        }
        if case .ready = state { status.isEnabled = true } else { status.isEnabled = false }
    }

    private func details(of ssd: SolidState) -> NSMenu {
        let menu = NSMenu()
        for line in ssd.details {
            let item = NSMenuItem(title: line, action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
        }
        return menu
    }

    @discardableResult
    private func add(_ title: String, _ action: Selector?, to target: AnyObject? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = target ?? self
        menu.addItem(item)
        return item
    }

    @discardableResult
    private func add(_ line: Line, _ action: Selector?) -> NSMenuItem {
        let item = add(line.label, action)
        item.show(line)
        return item
    }

    // MARK: What it does

    private var address: String {
        let preferences = Preferences(defaults)
        return Address.current.url(for: preferences.sharing, port: preferences.port)
    }

    @objc private func openActivityMonitor() { open(NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.activityMonitor)) }
    @objc private func openBatterySettings() { open(URL(string: "x-apple.systempreferences:com.apple.Battery-Settings.extension")) }
    @objc private func openStorageSettings() { open(URL(string: "x-apple.systempreferences:com.apple.settings.Storage")) }
    @objc private func openGuide() { open(Self.guide) }
    private func open(_ url: URL?) { url.map { _ = NSWorkspace.shared.open($0) } }

    @objc private func share(_ item: NSMenuItem) { defaults.set(item.representedObject, forKey: Preferences.Key.sharing) }
    @objc private func toggleOpenAtLogin() { defaults.set(!Preferences(defaults).openAtLogin, forKey: Preferences.Key.openAtLogin) }
    @objc private func copyAddress() { Clipboard.copy(address) }

    @objc private func copyHomeAssistant() {
        let vitals = Vitals(from: counters, to: .now, drives: .now)
        Clipboard.copy(HomeAssistant(address: .current, url: address).configuration(for: vitals))
    }

    @objc private func copyNewToken() {
        let isFirst = Preferences(defaults).token == nil
        let alert = NSAlert()
        alert.messageText = "Copy a new token?"
        alert.informativeText = "Other devices and apps show it to read the numbers. The app keeps only a fingerprint of it, so you can't copy the same token later."
            + (isFirst ? "" : " Whatever uses the current token stops getting the numbers.")
        alert.addButton(withTitle: "Copy New Token")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let token = Token.random()
        defaults.set(token.fingerprint, forKey: Preferences.Key.token)
        Clipboard.copy(token.text, isSecret: true)
    }
}

/// A name on the left and a number on the right.
struct Line: Equatable {
    let label: String
    let value: String

    init(_ label: String, _ value: String) {
        self.label = label
        self.value = value
    }
}

@MainActor private extension NSMenuItem {
    /// Where the numbers end. The menu is about as wide as its longest command.
    private static let edge: CGFloat = 268
    private static let style: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.tabStops = [NSTextTab(textAlignment: .right, location: edge)]
        style.lineBreakMode = .byTruncatingMiddle
        return style
    }()

    func show(_ line: Line) {
        let size = NSFont.menuFont(ofSize: 0).pointSize
        let text = NSMutableAttributedString(string: "\(line.label)\t", attributes: [.font: NSFont.menuFont(ofSize: 0), .paragraphStyle: Self.style])
        text.append(NSAttributedString(string: line.value, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: .regular), .paragraphStyle: Self.style]))
        attributedTitle = text
        setAccessibilityLabel("\(line.label), \(line.value)")
    }
}

enum Clipboard {
    /// A secret stays off the lists that clipboard managers keep, and leaves the clipboard by itself.
    private static let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
    private static let secretLife = Duration.seconds(120)

    @MainActor
    static func copy(_ text: String, isSecret: Bool = false) {
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(text, forType: .string)
        guard isSecret else { return }
        board.setString("", forType: concealed)
        let version = board.changeCount
        Task {
            try? await Task.sleep(for: secretLife)
            if board.changeCount == version { board.clearContents() }
        }
    }
}
