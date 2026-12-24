import AppKit
import Carbon
import Darwin
import SwiftUI

@MainActor final class DeskDelegate: NSObject, NSApplicationDelegate {
    let model = DeskModel()
    private let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let popover = NSPopover()
    private var window: NSWindow?
    private var shortcuts: [EventHotKeyRef] = []
    private var shortcutHandler: EventHandlerRef?

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMenu()
        if let button = status.button {
            button.target = self
            button.action = #selector(togglePanel)
            button.toolTip = "Kiriş · Hızlı panel (⌃⌥K)"
            button.setAccessibilityLabel("Kiriş hızlı panel")
        }
        popover.behavior = .transient
        popover.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        popover.contentViewController = NSHostingController(rootView: PanelView(model: model, close: { [weak self] in
            self?.popover.performClose(nil)
        }, open: { [weak self] route in self?.showWindow(route) }))
        popover.contentSize = .init(width: 385, height: 420)
        registerShortcuts()
        model.captureWillStart = { [weak self] in
            guard let self else { return }
            self.popover.performClose(nil)
            if self.window?.isKeyWindow == true { NSApp.hide(nil) }
        }
        model.metricsChanged = { [weak self] sample in self?.updateStatus(sample) }
        model.start()
        if !UserDefaults.standard.bool(forKey: "didOpen") {
            UserDefaults.standard.set(true, forKey: "didOpen")
            showWindow(.overview)
        }
    }

    private func updateStatus(_ sample: SystemSample) {
        let image = NSImage(systemSymbolName: "square.stack.3d.up", accessibilityDescription: "Kiriş")
        image?.isTemplate = true
        status.button?.image = image
        status.button?.imagePosition = .imageLeading
        status.button?.title = "CPU \(metricPercent(sample.cpu))  RAM \(metricPercent(sample.memoryPercent))"
        status.button?.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        status.button?.setAccessibilityLabel("Kiriş, CPU \(metricPercent(sample.cpu)), RAM \(metricPercent(sample.memoryPercent))")
    }

    @objc private func togglePanel() {
        if popover.isShown {
            popover.performClose(nil)
        } else if let button = status.button {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    private func showWindow(_ page: DeskSection) {
        popover.performClose(nil)
        model.route = page
        if window == nil {
            let view = NSHostingController(rootView: MainView(model: model))
            let new = NSWindow(contentViewController: view)
            new.title = "Kiriş"
            new.setContentSize(.init(width: 860, height: 620))
            new.minSize = .init(width: 690, height: 470)
            new.isReleasedWhenClosed = false
            new.tabbingMode = .disallowed
            new.center()
            window = new
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showWindow(.overview)
        return true
    }

    @objc private func openMainWindow() { showWindow(.overview) }
    @objc private func openSettings() { showWindow(.settings) }
    @objc private func captureSelection() { model.takeScreenshot(selection: true) }
    @objc private func captureScreen() { model.takeScreenshot(selection: false) }

    private func buildMenu() {
        let bar = NSMenu()
        let root = NSMenuItem()
        root.submenu = NSMenu(title: "Kiriş")
        let items: [(String, Selector, String)] = [
            ("Kiriş penceresini aç", #selector(openMainWindow), "0"),
            ("Ayarlar…", #selector(openSettings), ","),
            ("Alan yakala", #selector(captureSelection), ""),
            ("Ana ekranı yakala", #selector(captureScreen), "")
        ]
        for (title, action, key) in items {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.target = self
            root.submenu?.addItem(item)
        }
        root.submenu?.addItem(.separator())
        root.submenu?.addItem(withTitle: "Kiriş’ten çık", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        bar.addItem(root)
        let edit = NSMenuItem()
        edit.submenu = NSMenu(title: "Düzen")
        for (title, action, key) in [
            ("Kes", "cut:", "x"), ("Kopyala", "copy:", "c"), ("Yapıştır", "paste:", "v"), ("Tümünü Seç", "selectAll:", "a")
        ] {
            edit.submenu?.addItem(withTitle: title, action: Selector(action), keyEquivalent: key)
        }
        bar.addItem(edit)
        NSApp.mainMenu = bar
    }

    private func registerShortcuts() {
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let context = Unmanaged.passUnretained(self).toOpaque()
        let result = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var hotkey = EventHotKeyID()
            let result = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &hotkey)
            guard result == noErr else { return result }
            let id = hotkey.id
            let delegate = Unmanaged<DeskDelegate>.fromOpaque(context).takeUnretainedValue()
            Task { @MainActor in
                switch id {
                case 1: delegate.togglePanel()
                case 2: delegate.captureSelection()
                case 3: delegate.captureScreen()
                default: break
                }
            }
            return noErr
        }, 1, &event, context, &shortcutHandler)
        guard result == noErr else { return }
        for (index, key, modifiers) in [
            (1, kVK_ANSI_K, controlKey | optionKey),
            (2, kVK_ANSI_4, optionKey | shiftKey),
            (3, kVK_ANSI_3, optionKey | shiftKey)
        ] {
            let id = EventHotKeyID(signature: 0x4B727332, id: UInt32(index))
            var ref: EventHotKeyRef?
            if RegisterEventHotKey(UInt32(key), UInt32(modifiers), id, GetApplicationEventTarget(), 0, &ref) == noErr,
               let ref { shortcuts.append(ref) }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        shortcuts.forEach { UnregisterEventHotKey($0) }
        if let shortcutHandler { RemoveEventHandler(shortcutHandler) }
    }
}

@main struct KirisCommand {
    @MainActor static func main() {
        signal(SIGPIPE, SIG_IGN)
        if CommandLine.arguments.dropFirst().first == "--claude-statusline" {
            let requested = CommandLine.arguments.dropFirst(2).first.map { URL(fileURLWithPath: $0, isDirectory: true) }
            let input = FileHandle.standardInput.readDataToEndOfFile()
            if let snapshot = try? ClaudeBridge.capture(input: input, root: requested ?? History.root) {
                print([snapshot.fiveHour.map { "5s %\($0.remaining) kaldı" },
                       snapshot.weekly.map { "7g %\($0.remaining) kaldı" }].compactMap { $0 }.joined(separator: " · "))
            }
        } else if CommandLine.arguments.dropFirst().first == "--self-test" {
            do { try SelfTest.run() }
            catch {
                FileHandle.standardError.write(Data("Test hatası: \(error)\n".utf8))
                exit(1)
            }
        } else {
            let app = NSApplication.shared
            app.setActivationPolicy(.regular)
            let delegate = DeskDelegate()
            app.delegate = delegate
            app.run()
        }
    }
}
