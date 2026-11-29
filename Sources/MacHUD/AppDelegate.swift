import AppKit
import Carbon
import CTelemetry

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var config: MacHUDConfig!
    private var telemetry: TelemetryService!
    private var panel: HUDPanel!
    private var rootView: HUDRootView!
    private var menuBar: MenuBarController!

    private var isUserVisible = true
    private var isScreenAsleepOrLocked = false
    private var isWindowOccluded = false

    private var globalFlagsMonitor: Any?
    private var localFlagsMonitor: Any?
    private var hotKeyRef: EventHotKeyRef?
    private var hotKeyHandlerRef: EventHandlerRef?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        config = ConfigStore.shared.load()
        telemetry = TelemetryService()

        rootView = HUDRootView(hardware: telemetry.hardware, config: config)
        let initialSize = rootView.preferredSize()
        let initialFrame = DisplayPlacement.restoreFrame(
            originX: config.originX,
            originTopY: config.originTopY,
            size: initialSize
        )

        panel = HUDPanel(contentRect: initialFrame)
        panel.delegate = self
        panel.contentView = rootView
        panel.applyWindowMode(config.windowMode)
        panel.applyClickThrough(config.clickThrough)

        bindCallbacks()
        setupMenuBar()
        setupPowerAndOcclusionObservers()
        setupOptionKeyMonitor()
        registerGlobalHotKey()

        telemetry.onSample = { [weak self] sample in
            self?.rootView.render(sample: sample)
        }
        telemetry.start(intervalSeconds: config.intervalSeconds, pollMask: config.activePollMask)

        if let idx = CommandLine.arguments.firstIndex(of: "--render-previews"),
           idx + 1 < CommandLine.arguments.count {
            let outDir = URL(fileURLWithPath: CommandLine.arguments[idx + 1], isDirectory: true)
            panel.orderFrontRegardless()
            renderPreviewScreenshots(to: outDir)
            return
        }

        panel.orderFrontRegardless()
        menuBar.sync(config: config, isVisible: isUserVisible)
    }

    private func renderPreviewScreenshots(to outDir: URL) {
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        // Temporarily poll all metrics at 1s so sparklines & Power populate cleanly for preview snapshots
        telemetry.updateConfig(intervalSeconds: 1, pollMask: UInt32(MACHUD_POLL_ALL.rawValue))
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.6) { [weak self] in
            guard let self else { return }
            // 1. Collapsed
            self.config.isExpanded = false
            self.rootView.updateConfig(self.config)
            self.saveViewSnapshot(self.rootView, to: outDir.appendingPathComponent("preview_collapsed.png"))

            // 2. Expanded
            self.config.isExpanded = true
            self.rootView.updateConfig(self.config)
            self.saveViewSnapshot(self.rootView, to: outDir.appendingPathComponent("preview_expanded.png"))

            // 3. Customize
            self.rootView.toggleCustomize()
            self.saveViewSnapshot(self.rootView, to: outDir.appendingPathComponent("preview_customize.png"))

            self.config.isExpanded = false
            NSApp.terminate(nil)
        }
    }

    private func saveViewSnapshot(_ view: NSView, to url: URL) {
        view.layoutSubtreeIfNeeded()
        let bounds = view.bounds
        let scale: CGFloat = 2.0
        let pad: CGFloat = 20

        // Explicitly allocate a 2x Retina bitmap so AppKit & CoreAnimation rasterize all text/layers natively at 2x
        let viewRep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int((bounds.width * scale).rounded()),
            pixelsHigh: Int((bounds.height * scale).rounded()),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )!
        viewRep.size = bounds.size
        view.cacheDisplay(in: bounds, to: viewRep)

        let totalW = Int(((bounds.width + pad * 2) * scale).rounded())
        let totalH = Int(((bounds.height + pad * 2) * scale).rounded())
        let canvas = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: totalW,
            pixelsHigh: totalH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )!
        canvas.size = NSSize(width: bounds.width + pad * 2, height: bounds.height + pad * 2)

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: canvas)
        NSGraphicsContext.current?.imageInterpolation = .none
        NSColor(srgbRed: 0.11, green: 0.13, blue: 0.17, alpha: 1.0).setFill()
        NSRect(origin: .zero, size: canvas.size).fill()
        let cardRect = NSRect(x: pad, y: pad, width: bounds.width, height: bounds.height)
        let clipPath = NSBezierPath(roundedRect: cardRect, xRadius: Theme.cornerRadius, yRadius: Theme.cornerRadius)
        clipPath.addClip()
        NSColor(srgbRed: 0.08, green: 0.09, blue: 0.13, alpha: 0.94).setFill()
        clipPath.fill()
        viewRep.draw(in: cardRect)
        NSGraphicsContext.restoreGraphicsState()

        if let data = canvas.representation(using: .png, properties: [:]) {
            try? data.write(to: url)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        telemetry?.stop()
        if let m = globalFlagsMonitor { NSEvent.removeMonitor(m) }
        if let m = localFlagsMonitor  { NSEvent.removeMonitor(m) }
        if let hk = hotKeyRef         { UnregisterEventHotKey(hk) }
        if let hr = hotKeyHandlerRef  { RemoveEventHandler(hr) }
    }

    private func bindCallbacks() {
        rootView.onToggleExpanded = { [weak self] in
            guard let self else { return }
            self.config.isExpanded.toggle()
            self.applyAndPersistConfig()
        }

        rootView.onConfigChanged = { [weak self] updated in
            guard let self else { return }
            self.config = updated
            self.applyAndPersistConfig(rebuildView: false)
        }

        rootView.onPreferredSizeChanged = { [weak self] newSize in
            guard let self else { return }
            self.panel.resizeKeepingTopEdge(to: newSize)
        }

        rootView.onCustomizingChanged = { [weak self] active in
            self?.panel.setCustomizing(active)
        }

        panel.onPositionCommitted = { [weak self] frame in
            guard let self else { return }
            self.config.originX = Double(frame.minX)
            self.config.originTopY = Double(frame.maxY)
            ConfigStore.shared.save(self.config)
        }

        panel.onOptionOverrideChanged = { [weak self] active in
            self?.rootView.setOptionHighlight(active)
        }

        panel.onRightClick = { [weak self] event in
            guard let self else { return }
            let ctxMenu = self.menuBar.makeContextMenu(config: self.config, isVisible: self.isUserVisible)
            NSMenu.popUpContextMenu(ctxMenu, with: event, for: self.rootView)
        }
    }

    private func setupMenuBar() {
        menuBar = MenuBarController()
        menuBar.onToggleVisible = { [weak self] in self?.toggleHUDVisibility() }
        menuBar.onSelectMode = { [weak self] mode in
            guard let self else { return }
            self.config.windowMode = mode
            self.applyAndPersistConfig()
        }
        menuBar.onToggleClickThrough = { [weak self] in
            guard let self else { return }
            self.config.clickThrough.toggle()
            self.applyAndPersistConfig()
        }
        menuBar.onSelectInterval = { [weak self] sec in
            guard let self else { return }
            self.config.intervalSeconds = sec
            self.applyAndPersistConfig()
        }
        menuBar.onToggleCustomize = { [weak self] in
            guard let self else { return }
            if !self.isUserVisible { self.toggleHUDVisibility() }
            self.rootView.toggleCustomize()
        }
        menuBar.onResetPosition = { [weak self] in
            guard let self else { return }
            let f = DisplayPlacement.defaultFrame(size: self.panel.frame.size)
            self.panel.setFrame(f, display: true, animate: false)
            self.config.originX = Double(f.minX)
            self.config.originTopY = Double(f.maxY)
            ConfigStore.shared.save(self.config)
        }
        menuBar.onQuit = { NSApp.terminate(nil) }
    }

    private func applyAndPersistConfig(rebuildView: Bool = true) {
        config.normalize()
        ConfigStore.shared.save(config)
        panel.applyWindowMode(config.windowMode)
        panel.applyClickThrough(config.clickThrough)
        if rebuildView {
            rootView.updateConfig(config)
        }
        telemetry.updateConfig(intervalSeconds: config.intervalSeconds, pollMask: config.activePollMask)
        menuBar.sync(config: config, isVisible: isUserVisible)
    }

    private func toggleHUDVisibility() {
        isUserVisible.toggle()
        if isUserVisible {
            panel.orderFrontRegardless()
        } else {
            panel.orderOut(nil)
        }
        updatePollingState()
        menuBar.sync(config: config, isVisible: isUserVisible)
    }

    // MARK: - Zero-CPU Pause When Hidden, Occluded, Asleep, or Locked

    private func setupPowerAndOcclusionObservers() {
        let wsnc = NSWorkspace.shared.notificationCenter
        wsnc.addObserver(self, selector: #selector(handleScreenSleep), name: NSWorkspace.screensDidSleepNotification, object: nil)
        wsnc.addObserver(self, selector: #selector(handleScreenWake), name: NSWorkspace.screensDidWakeNotification, object: nil)
        wsnc.addObserver(self, selector: #selector(handleScreenSleep), name: NSWorkspace.willSleepNotification, object: nil)
        wsnc.addObserver(self, selector: #selector(handleScreenWake), name: NSWorkspace.didWakeNotification, object: nil)

        let dnc = DistributedNotificationCenter.default()
        dnc.addObserver(self, selector: #selector(handleScreenSleep), name: NSNotification.Name("com.apple.screenIsLocked"), object: nil)
        dnc.addObserver(self, selector: #selector(handleScreenWake), name: NSNotification.Name("com.apple.screenIsUnlocked"), object: nil)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleScreenParametersChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        isWindowOccluded = !panel.occlusionState.contains(.visible)
        updatePollingState()
    }

    @objc private func handleScreenSleep() {
        isScreenAsleepOrLocked = true
        updatePollingState()
    }

    @objc private func handleScreenWake() {
        isScreenAsleepOrLocked = false
        updatePollingState()
    }

    @objc private func handleScreenParametersChanged() {
        let clamped = DisplayPlacement.clampToBestScreen(panel.frame)
        if clamped != panel.frame {
            panel.setFrameOrigin(clamped.origin)
        }
    }

    private func updatePollingState() {
        let shouldRun = isUserVisible && !isScreenAsleepOrLocked && !isWindowOccluded
        if shouldRun {
            telemetry.resume()
        } else {
            telemetry.pause()
        }
    }

    // MARK: - Option-Hold Temporary Interaction During Click-Through

    private func setupOptionKeyMonitor() {
        globalFlagsMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            let opt = event.modifierFlags.contains(.option)
            DispatchQueue.main.async { self?.panel.setOptionKeyHeld(opt) }
        }
        localFlagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            let opt = event.modifierFlags.contains(.option)
            self?.panel.setOptionKeyHeld(opt)
            return event
        }
    }

    // MARK: - Global Toggle Hotkey (Ctrl + Option + H)

    private func registerGlobalHotKey() {
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()

        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, _, userData in
                guard let userData else { return noErr }
                let delegate = Unmanaged<AppDelegate>.fromOpaque(userData).takeUnretainedValue()
                DispatchQueue.main.async { delegate.toggleHUDVisibility() }
                return noErr
            },
            1,
            &eventType,
            selfPtr,
            &hotKeyHandlerRef
        )

        let hotKeyID = EventHotKeyID(signature: OSType(0x4D485544), id: 1) // 'MHUD'
        // kVK_ANSI_H = 0x04
        RegisterEventHotKey(UInt32(kVK_ANSI_H), UInt32(controlKey | optionKey), hotKeyID, GetApplicationEventTarget(), 0, &hotKeyRef)
    }
}
