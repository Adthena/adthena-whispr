import AppKit
import SwiftUI

@main
@MainActor
final class Application: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let model = AppModel()
    // Read once: an update replaces the bundle while this copy is running.
    private let appURL = Bundle.main.bundleURL
    private var item: NSStatusItem!
    private var window: NSWindow!
    private let quickMenu = NSMenu()
    private let trayIcon = NSImage(named: "AdthenaTemplate")
    private var trayTarget: PasteTarget?
    private var overlay: NSPanel!
    private var permissionTimer: Timer?

    static func main() {
        if CommandLine.arguments.contains("--check-connection") {
            Task {
                do {
                    guard let key = try await Credentials().load()?.key else {
                        print("Open Adthena Whispr → Setup to add an OpenAI API key.")
                        exit(2)
                    }
                    print("Key loaded. Checking the OpenAI live session without microphone audio…")
                    try await LiveStream.testConnection(key: key)
                    print("Live session accepted.")
                    exit(0)
                } catch {
                    print(AppModel.explain(error))
                    exit(1)
                }
            }
            RunLoop.main.run()
            return
        }
        let app = NSApplication.shared
        let delegate = Application()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if CommandLine.arguments.contains("--replace-previous") {
            let me = NSRunningApplication.current
            for app in NSRunningApplication.runningApplications(withBundleIdentifier: "com.adthena.whispr")
            where app.processIdentifier != me.processIdentifier &&
                  app.bundleURL?.standardizedFileURL == Bundle.main.bundleURL.standardizedFileURL {
                app.terminate()
            }
        }
        installEditMenu()
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.toolTip = "Adthena Whispr"
        item.button?.setAccessibilityLabel("Adthena Whispr")
        quickMenu.delegate = self
        quickMenu.autoenablesItems = false
        item.menu = quickMenu
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 938, height: 675),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "Adthena Whispr"
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: WorkspaceView(model: model))
        window.contentMinSize = NSSize(width: 830, height: 590)
        window.center()
        window.setFrameAutosaveName("Adthena Whispr Main")
        overlay = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 400, height: 138),
                          styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: true)
        overlay.contentView = NSHostingView(rootView: RecordingView(meter: model.meter))
        overlay.level = .statusBar
        overlay.isOpaque = false
        overlay.backgroundColor = .clear
        overlay.hasShadow = false
        overlay.ignoresMouseEvents = true
        overlay.hidesOnDeactivate = false
        overlay.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        model.meter.changed = { [weak self] in self?.updateOverlay() }
        model.openPanel = { [weak self] in self?.showWindow(.setup) }
        model.restart = { [weak self] in self?.relaunch() }
        model.updater.restart = { [weak self] in
            while let self, model.busy || model.keyOperation { try? await Task.sleep(for: .milliseconds(300)) }
            self?.relaunch()
            // A successful relaunch quits this copy long before the wait ends.
            try? await Task.sleep(for: .seconds(15))
        }
        updateOverlay()
        model.refresh()
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.model.refresh() }
        }
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification,
                     NSWorkspace.screensDidSleepNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(suspend),
                                                              name: name, object: nil)
        }
        Task {
            await model.loadCredential()
            if !model.ready || !UserDefaults.standard.bool(forKey: "openedWorkspace") ||
                CommandLine.arguments.contains("--reopened") || CommandLine.arguments.contains("--replace-previous") {
                showWindow(model.ready ? .home : .setup)
                UserDefaults.standard.set(true, forKey: "openedWorkspace")
            }
        }
    }

    private func installEditMenu() {
        let menu = NSMenu()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit Adthena Whispr", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = appMenu
        let edit = NSMenu(title: "Edit")
        for (title, key, selector) in [("Undo", "z", "undo:"), ("Redo", "Z", "redo:"),
                                       ("Cut", "x", "cut:"), ("Copy", "c", "copy:"),
                                       ("Paste", "v", "paste:"), ("Select All", "a", "selectAll:")] {
            edit.addItem(withTitle: title, action: NSSelectorFromString(selector), keyEquivalent: key)
        }
        menu.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = edit
        let file = NSMenu(title: "Window")
        file.addItem(withTitle: "Show Adthena Whispr", action: #selector(openHome), keyEquivalent: "0").target = self
        file.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        menu.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = file
        NSApp.mainMenu = menu
    }

    @objc private func suspend() {
        model.hotkey.reset()
        model.cancel()
        model.meter.show(.hidden)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        model.refresh()
        trayTarget = model.trusted ? PasteTarget() : nil
        func add(_ title: String, _ icon: String?, _ action: Selector, enabled: Bool = true) -> NSMenuItem {
            let entry = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            entry.target = self
            entry.image = icon.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
            entry.isEnabled = enabled
            return entry
        }
        add("Open Adthena Whispr", nil, #selector(openHome)).image = trayIcon
        _ = add(model.ready ? "Setup…" : "Finish Setup…", "key", #selector(openSetup))
        if model.busy { _ = add("Cancel Dictation", "xmark.circle", #selector(cancelDictation)) }
        menu.addItem(.separator())
        let paste = add("Paste Last Transcript", "doc.on.clipboard", #selector(pasteLast),
                        enabled: !model.recent.isEmpty && model.trusted && !model.busy && trayTarget != nil)
        paste.keyEquivalent = "v"
        paste.keyEquivalentModifierMask = [.control, .option]
        _ = add("Copy Last Transcript", "doc.on.doc", #selector(copyLast), enabled: !model.recent.isEmpty)
        menu.addItem(.separator())
        _ = add("Settings…", "gearshape", #selector(openSettings))
        _ = add(model.updater.available ? "Update Available…" : "Check for Updates…", "arrow.down.circle", #selector(openUpdates))
        _ = add("Quit & Reopen", "arrow.clockwise", #selector(relaunch), enabled: !model.busy && !model.restarting && !model.keyOperation)
        _ = add("Quit Adthena Whispr", "power", #selector(quit))
    }

    @objc private func openHome() { showWindow(.home) }
    @objc private func openSetup() { showWindow(.setup) }
    @objc private func openSettings() { showWindow(.settings) }
    @objc private func openUpdates() {
        showWindow(.settings)
        if !model.updater.available { model.updater.check() }
    }
    @objc private func cancelDictation() { model.cancel() }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func copyLast() {
        if let last = model.recent.first { Clipboard.copy(last.text) }
    }
    @objc private func pasteLast() {
        guard let target = trayTarget else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            self?.model.pasteLast(into: target)
        }
    }

    private func showWindow(_ page: SectionPage) {
        model.refresh()
        model.section = page
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    @objc private func relaunch() {
        guard !model.restarting, !model.busy, !model.keyOperation else { return }
        model.restarting = true
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        config.arguments = ["--reopened"]
        NSWorkspace.shared.openApplication(at: appURL, configuration: config) { [weak self] app, error in
            let success = error == nil && app != nil && app?.processIdentifier != ProcessInfo.processInfo.processIdentifier
            DispatchQueue.main.async {
                guard let self else { return }
                if success { NSApp.terminate(nil) }
                else {
                    self.model.restarting = false
                    self.model.issue = "macOS couldn’t reopen Adthena Whispr. This copy is still running."
                    self.showWindow(.settings)
                }
            }
        }
    }

    private func updateOverlay() {
        let mode = model.meter.mode
        let image = switch mode {
        case .listening: NSImage(systemSymbolName: "record.circle.fill", accessibilityDescription: "Recording")
        case .finishing: NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: "Transcribing")
        default: trayIcon
        }
        image?.isTemplate = true
        item.button?.image = image
        item.button?.contentTintColor = mode == .listening ? .systemRed : nil
        guard mode != .hidden else { overlay.orderOut(nil); return }
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main {
            overlay.setFrameOrigin(NSPoint(x: screen.visibleFrame.midX - 200, y: screen.visibleFrame.minY + 10))
        }
        overlay.orderFrontRegardless()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow(model.ready ? .home : .setup)
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        permissionTimer?.invalidate()
        model.hotkey.uninstall()
        model.cancel()
        Clipboard.restore()
    }
}
