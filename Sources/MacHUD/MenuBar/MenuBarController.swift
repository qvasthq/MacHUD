import AppKit
import ServiceManagement

final class MenuBarController: NSObject {
    var onToggleVisible: (() -> Void)?
    var onSelectMode: ((HUDWindowMode) -> Void)?
    var onToggleClickThrough: (() -> Void)?
    var onSelectInterval: ((Int) -> Void)?
    var onToggleCustomize: (() -> Void)?
    var onResetPosition: (() -> Void)?
    var onQuit: (() -> Void)?

    private let statusItem: NSStatusItem
    private let menu = NSMenu()

    private var showHideItem: NSMenuItem!
    private var floatingItem: NSMenuItem!
    private var desktopItem: NSMenuItem!
    private var clickThroughItem: NSMenuItem!
    private var intervalItems: [Int: NSMenuItem] = [:]
    private var launchAtLoginItem: NSMenuItem!

    override init() {
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()

        if let button = statusItem.button {
            button.image = MenuBarIcon.makeTemplateImage()
            button.toolTip = "MacHUD — System Monitor Overlay"
        }

        buildMenu()
        statusItem.menu = menu
    }

    func makeContextMenu(config: MacHUDConfig, isVisible: Bool) -> NSMenu {
        sync(config: config, isVisible: isVisible)
        return menu
    }

    func sync(config: MacHUDConfig, isVisible: Bool) {
        showHideItem.title = isVisible ? "Hide HUD" : "Show HUD"
        floatingItem.state = config.windowMode == .floating ? .on : .off
        desktopItem.state = config.windowMode == .desktop ? .on : .off
        clickThroughItem.state = config.clickThrough ? .on : .off
        for (sec, item) in intervalItems {
            item.state = (config.intervalSeconds == sec) ? .on : .off
        }
        if #available(macOS 13.0, *) {
            launchAtLoginItem.state = (SMAppService.mainApp.status == .enabled) ? .on : .off
        }
    }

    private func buildMenu() {
        showHideItem = NSMenuItem(title: "Hide HUD", action: #selector(handleToggleVisible), keyEquivalent: "h")
        showHideItem.keyEquivalentModifierMask = [.control, .option]
        showHideItem.target = self
        menu.addItem(showHideItem)

        let customizeItem = NSMenuItem(title: "Customize Layout…", action: #selector(handleCustomize), keyEquivalent: ",")
        customizeItem.target = self
        menu.addItem(customizeItem)

        menu.addItem(.separator())

        floatingItem = NSMenuItem(title: "Floating Overlay (Always on Top)", action: #selector(handleFloating), keyEquivalent: "")
        floatingItem.target = self
        menu.addItem(floatingItem)

        desktopItem = NSMenuItem(title: "Desktop Pinned (On Wallpaper)", action: #selector(handleDesktop), keyEquivalent: "")
        desktopItem.target = self
        menu.addItem(desktopItem)

        clickThroughItem = NSMenuItem(title: "Click-through (Hold ⌥ to Move)", action: #selector(handleClickThrough), keyEquivalent: "")
        clickThroughItem.target = self
        menu.addItem(clickThroughItem)

        menu.addItem(.separator())

        let intervalParent = NSMenuItem(title: "Refresh Interval", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for sec in [1, 2, 5] {
            let item = NSMenuItem(title: "\(sec) second\(sec == 1 ? "" : "s")", action: #selector(handleInterval(_:)), keyEquivalent: "")
            item.tag = sec
            item.target = self
            sub.addItem(item)
            intervalItems[sec] = item
        }
        intervalParent.submenu = sub
        menu.addItem(intervalParent)

        let resetItem = NSMenuItem(title: "Reset Position", action: #selector(handleResetPosition), keyEquivalent: "")
        resetItem.target = self
        menu.addItem(resetItem)

        menu.addItem(.separator())

        launchAtLoginItem = NSMenuItem(title: "Launch at Login", action: #selector(handleLaunchAtLogin), keyEquivalent: "")
        launchAtLoginItem.target = self
        menu.addItem(launchAtLoginItem)

        let quitItem = NSMenuItem(title: "Quit MacHUD", action: #selector(handleQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    @objc private func handleToggleVisible() { onToggleVisible?() }
    @objc private func handleFloating()      { onSelectMode?(.floating) }
    @objc private func handleDesktop()       { onSelectMode?(.desktop) }
    @objc private func handleClickThrough()  { onToggleClickThrough?() }
    @objc private func handleCustomize()     { onToggleCustomize?() }
    @objc private func handleResetPosition() { onResetPosition?() }
    @objc private func handleQuit()          { onQuit?() }

    @objc private func handleInterval(_ sender: NSMenuItem) {
        onSelectInterval?(sender.tag)
    }

    @objc private func handleLaunchAtLogin() {
        if #available(macOS 13.0, *) {
            do {
                if SMAppService.mainApp.status == .enabled {
                    try SMAppService.mainApp.unregister()
                } else {
                    try SMAppService.mainApp.register()
                }
            } catch {
                // Ad-hoc builds outside /Applications may not permit SMAppService registration
                NSLog("MacHUD Launch at Login toggle failed: \(error.localizedDescription)")
            }
            launchAtLoginItem.state = (SMAppService.mainApp.status == .enabled) ? .on : .off
        }
    }
}
