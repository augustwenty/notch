import AppKit
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let source = NotificationSource()
    private let model = NotchModel()
    private var panel: NotchPanel!
    private var statusItem: NSStatusItem!
    private var history: [CapturedNotification] = []
    private let historyLimit = 15

    func applicationDidFinishLaunching(_ note: Notification) {
        panel = NotchPanel(model: model)
        panel.orderFrontRegardless()

        model.onActiveChange = { [weak self] active in
            self?.panel.ignoresMouseEvents = !active   // never block the menu bar while idle
        }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "bell.badge", accessibilityDescription: "Notch")
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        source.onStatus = { [weak self] status in
            self?.updateIcon(for: status)
            if case .running = status, let self, self.history.isEmpty {
                self.history = self.source.recent(limit: self.historyLimit)
            }
        }
        source.onNew = { [weak self] items in
            guard let self else { return }
            self.history = Array((items.reversed() + self.history).prefix(self.historyLimit))
            self.model.enqueue(items)
        }
        source.start()

        NotificationCenter.default.addObserver(
            self, selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    @objc private func screensChanged() { panel.reposition(model: model) }

    private func updateIcon(for status: NotificationSource.Status) {
        let symbol: String
        switch status {
        case .running: symbol = "bell.badge"
        case .starting: symbol = "bell"
        default: symbol = "bell.slash"
        }
        statusItem.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Notch")
    }

    // MARK: - Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        switch source.status {
        case .running:
            menu.addItem(disabled("Capturing notifications"))
        case .noAccess:
            menu.addItem(disabled("⚠︎ Needs Full Disk Access"))
            menu.addItem(item("Grant Full Disk Access…", #selector(openFullDiskAccess)))
        case .notFound:
            menu.addItem(disabled("⚠︎ Notification database not found"))
        case .error(let msg):
            menu.addItem(disabled("⚠︎ \(msg)"))
        case .starting:
            menu.addItem(disabled("Starting…"))
        }
        menu.addItem(.separator())

        if history.isEmpty {
            menu.addItem(disabled("No recent notifications"))
        } else {
            menu.addItem(disabled("Recent"))
            for (i, n) in history.enumerated() {
                let title = [AppInfo.name(for: n.bundleID), n.title.isEmpty ? n.body : n.title]
                    .joined(separator: ": ")
                let mi = item(String(title.prefix(60)), #selector(replay(_:)))
                mi.tag = i
                let icon = AppInfo.icon(for: n.bundleID).copy() as! NSImage
                icon.size = NSSize(width: 16, height: 16)
                mi.image = icon
                menu.addItem(mi)
            }
        }
        menu.addItem(.separator())

        menu.addItem(item("Show Test Notification", #selector(showTest)))
        let login = item("Launch at Login", #selector(toggleLogin))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)
        menu.addItem(.separator())
        menu.addItem(item("Quit Notch", #selector(NSApplication.terminate(_:)), key: "q"))
    }

    private func item(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let mi = NSMenuItem(title: title, action: action, keyEquivalent: key)
        mi.target = action == #selector(NSApplication.terminate(_:)) ? NSApp : self
        return mi
    }

    private func disabled(_ title: String) -> NSMenuItem {
        let mi = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        mi.isEnabled = false
        return mi
    }

    @objc private func replay(_ sender: NSMenuItem) {
        guard history.indices.contains(sender.tag) else { return }
        model.show(history[sender.tag])
    }

    @objc private func showTest() {
        model.show(CapturedNotification(
            id: -Int64(Date().timeIntervalSince1970 * 1000), bundleID: "com.apple.finder",
            title: "Hello from the notch", subtitle: "",
            body: "This is what a captured notification looks like. Hover to keep it open, click to open the app.",
            date: Date()))
    }

    @objc private func openFullDiskAccess() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            NSLog("Notch: login item error: \(error)")
        }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
