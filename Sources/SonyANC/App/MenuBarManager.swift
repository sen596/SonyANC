import Cocoa
import Combine
import Carbon
import SwiftUI
import SonyANCCore
import SonyMDRProtocol

/// Non-activating status panel subclass that avoids stealing key focus from full-screen applications.
final class StatusPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class MenuBarManager: NSObject {
    static let shared = MenuBarManager()

    private var statusItem: NSStatusItem?
    private var popoverPanel: StatusPanel?
    private var settingsWindow: NSWindow?
    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var keyEventMonitor: Any?
    private var cancellables = Set<AnyCancellable>()

    private var hotKeyRefA: EventHotKeyRef?
    private var hotKeyRefO: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?

    func setupMenuBar() {
        setupMainMenu()
        setupPopoverPanel()

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem?.button {
            button.image = NSImage(systemSymbolName: "ear.and.waveform", accessibilityDescription: "Sony Headphones Control")
            button.action = #selector(statusBarButtonClicked(_:))
            button.target = self
        }

        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.dismissPopoverIfClickOutside()
        }

        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            self?.dismissPopoverIfClickOutside()
            return event
        }

        keyEventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if flags == .command && event.charactersIgnoringModifiers?.lowercased() == "q" {
                NSApplication.shared.terminate(nil)
                return nil
            }
            return event
        }

        NSApp.setActivationPolicy(.accessory)
        registerGlobalHotkey()

        Publishers.Merge3(
            SonyHeadphonesController.shared.$currentMode.map { _ in () }.eraseToAnyPublisher(),
            SonyHeadphonesController.shared.$connectionStatus.map { _ in () }.eraseToAnyPublisher(),
            SonyHeadphonesController.shared.$multipointEnabled.map { _ in () }.eraseToAnyPublisher()
        )
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self = self, let panel = self.popoverPanel, panel.isVisible,
                      let button = self.statusItem?.button else {
                    return
                }
                self.resizeAndPositionPopover(relativeTo: button)
            }
            .store(in: &cancellables)

        DispatchQueue.main.async { [weak self] in
            self?.openSettingsWindow()
        }
    }

    func cleanup() {
        cancellables.removeAll()

        if let monitor = globalMouseMonitor {
            NSEvent.removeMonitor(monitor)
            globalMouseMonitor = nil
        }
        if let monitor = localMouseMonitor {
            NSEvent.removeMonitor(monitor)
            localMouseMonitor = nil
        }
        if let monitor = keyEventMonitor {
            NSEvent.removeMonitor(monitor)
            keyEventMonitor = nil
        }

        if let ref = hotKeyRefA {
            UnregisterEventHotKey(ref)
            hotKeyRefA = nil
        }
        if let ref = hotKeyRefO {
            UnregisterEventHotKey(ref)
            hotKeyRefO = nil
        }
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
            eventHandlerRef = nil
        }
    }

    // MARK: - Custom Non-Activating Popover Panel

    private func setupPopoverPanel() {
        let panel = StatusPanel(
            contentRect: NSRect(x: 0, y: 0, width: 330, height: 260),
            styleMask: [.nonactivatingPanel, .fullSizeContentView, .borderless],
            backing: .buffered,
            defer: false
        )
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = true

        let popoverSwiftView = PopoverView(
            onOpenSettings: { [weak self] in
                self?.closePopoverPanel()
                self?.openSettingsWindow()
            },
            onQuit: {
                NSApplication.shared.terminate(nil)
            }
        )
        panel.contentViewController = NSHostingController(rootView: popoverSwiftView)
        self.popoverPanel = panel
    }

    @objc private func statusBarButtonClicked(_ sender: AnyObject?) {
        guard let panel = popoverPanel, let button = statusItem?.button else { return }

        if panel.isVisible {
            closePopoverPanel()
        } else {
            SonyHeadphonesController.shared.refreshOrConnect()
            resizeAndPositionPopover(relativeTo: button)
            panel.orderFrontRegardless()
        }
    }

    private func resizeAndPositionPopover(relativeTo button: NSStatusBarButton) {
        guard let panel = popoverPanel else { return }

        let width: CGFloat = 330
        let fittingHeight = panel.contentViewController?.view.fittingSize.height ?? 260
        let height = max(210, fittingHeight)

        let buttonScreenFrame = button.window?.convertToScreen(button.frame) ?? .zero
        var x = buttonScreenFrame.midX - (width / 2)
        let y = buttonScreenFrame.minY - height - 8

        if let screenFrame = (button.window?.screen ?? NSScreen.main)?.visibleFrame {
            if x + width > screenFrame.maxX - 10 {
                x = screenFrame.maxX - width - 10
            }
            if x < screenFrame.minX + 10 {
                x = screenFrame.minX + 10
            }
        }

        panel.setFrame(NSRect(x: x, y: y, width: width, height: height), display: true)
    }

    private func dismissPopoverIfClickOutside() {
        guard let panel = popoverPanel, panel.isVisible else { return }

        let mouseLoc = NSEvent.mouseLocation
        if NSPointInRect(mouseLoc, panel.frame) {
            return
        }
        if let children = panel.childWindows, children.contains(where: { NSPointInRect(mouseLoc, $0.frame) }) {
            return
        }

        if let button = statusItem?.button, let buttonWin = button.window {
            let buttonScreenFrame = buttonWin.convertToScreen(button.frame)
            if NSPointInRect(mouseLoc, buttonScreenFrame) {
                return
            }
        }

        DispatchQueue.main.async { [weak self] in
            self?.closePopoverPanel()
        }
    }

    func closePopoverPanel() {
        popoverPanel?.orderOut(nil)
    }

    // MARK: - Standard macOS Main Menu Bar

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu(title: "SonyANC")

        let aboutItem = NSMenuItem(
            title: "About SonyANC",
            action: #selector(showAboutPanel),
            keyEquivalent: ""
        )
        aboutItem.target = self
        appMenu.addItem(aboutItem)
        appMenu.addItem(NSMenuItem.separator())

        let settingsItem = NSMenuItem(
            title: "Control Center...",
            action: #selector(openSettingsWindowFromMenu),
            keyEquivalent: ","
        )
        settingsItem.target = self
        appMenu.addItem(settingsItem)
        appMenu.addItem(NSMenuItem.separator())

        appMenu.addItem(NSMenuItem(
            title: "Hide SonyANC",
            action: #selector(NSApplication.hide(_:)),
            keyEquivalent: "h"
        ))

        let hideOthersItem = NSMenuItem(
            title: "Hide Others",
            action: #selector(NSApplication.hideOtherApplications(_:)),
            keyEquivalent: "h"
        )
        hideOthersItem.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(hideOthersItem)

        appMenu.addItem(NSMenuItem(
            title: "Show All",
            action: #selector(NSApplication.unhideAllApplications(_:)),
            keyEquivalent: ""
        ))
        appMenu.addItem(NSMenuItem.separator())

        appMenu.addItem(NSMenuItem(
            title: "Quit SonyANC",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        ))
        appMenuItem.submenu = appMenu

        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu

        let windowMenuItem = NSMenuItem()
        mainMenu.addItem(windowMenuItem)
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowMenu.addItem(NSMenuItem.separator())
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenuItem.submenu = windowMenu

        NSApp.mainMenu = mainMenu
    }

    @objc private func showAboutPanel() {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineSpacing = 2.5

        let authorAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10, weight: .light),
            .foregroundColor: NSColor.secondaryLabelColor,
            .paragraphStyle: paragraph
        ]

        let descAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11),
            .foregroundColor: NSColor.secondaryLabelColor,
            .paragraphStyle: paragraph
        ]

        let linkFont = NSFont.systemFont(ofSize: 12.5, weight: .medium)

        let credits = NSMutableAttributedString()
        credits.append(NSAttributedString(
            string: "Designed by sen_596\n\n",
            attributes: authorAttrs
        ))
        credits.append(NSAttributedString(
            string: "A clean, distraction-free macOS alternative to Sony's mobile Sound Connect app — built around modern HCI, UI, and UX principles.\n\n",
            attributes: descAttrs
        ))

        let repoLink = NSMutableAttributedString(string: "GitHub Repository", attributes: [
            .font: linkFont,
            .link: AppLinks.repoURL,
            .paragraphStyle: paragraph
        ])
        let sep = NSAttributedString(string: "   •   ", attributes: [
            .font: linkFont,
            .foregroundColor: NSColor.secondaryLabelColor,
            .paragraphStyle: paragraph
        ])
        let coffeeLink = NSMutableAttributedString(string: "Buy Me a Coffee ☕️", attributes: [
            .font: linkFont,
            .link: AppLinks.kofiURL,
            .paragraphStyle: paragraph
        ])

        credits.append(repoLink)
        credits.append(sep)
        credits.append(coffeeLink)

        NSApplication.shared.orderFrontStandardAboutPanel(options: [
            .applicationName: "SonyANC",
            .applicationVersion: AppLinks.version,
            .version: "",
            .credits: credits
        ])
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func openSettingsWindowFromMenu() {
        openSettingsWindow()
    }

    func openSettingsWindow() {
        closePopoverPanel()

        if let window = settingsWindow {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        NSApp.setActivationPolicy(.regular)

        let controller = NSHostingController(rootView: ControlCenterView())
        let window = NSWindow(contentViewController: controller)
        window.title = "Sony Control Center"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = false
        window.minSize = NSSize(width: 360, height: 500)
        window.setContentSize(NSSize(width: 460, height: 680))
        window.backgroundColor = .clear

        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        self.settingsWindow = window

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(windowWillClose(_:)),
            name: NSWindow.willCloseNotification,
            object: window
        )
    }

    @objc private func windowWillClose(_ notification: Notification) {
        if let window = notification.object as? NSWindow, window === settingsWindow {
            NotificationCenter.default.removeObserver(
                self,
                name: NSWindow.willCloseNotification,
                object: window
            )
            settingsWindow = nil
            NSApp.setActivationPolicy(.accessory)
        }
    }

    // MARK: - Global Hotkey Listener (`⌃⌥A` Mode Toggle, `⌃⌥O` Optimizer)

    private func registerGlobalHotkey() {
        let hotKeyIDA = EventHotKeyID(signature: 0x53414e43, id: 1) // 'SANC'
        let hotKeyIDO = EventHotKeyID(signature: 0x53414e43, id: 2)

        let modifiers = UInt32(controlKey | optionKey)
        let keyCodeA = UInt32(kVK_ANSI_A)
        let keyCodeO = UInt32(kVK_ANSI_O)

        let statusA = RegisterEventHotKey(keyCodeA, modifiers, hotKeyIDA, GetApplicationEventTarget(), 0, &hotKeyRefA)
        if statusA != noErr {
            TelemetryLogger.shared.log("Failed to register global hotkey ⌃⌥A (OSStatus \(statusA))", category: "Hotkeys")
        }
        let statusO = RegisterEventHotKey(keyCodeO, modifiers, hotKeyIDO, GetApplicationEventTarget(), 0, &hotKeyRefO)
        if statusO != noErr {
            TelemetryLogger.shared.log("Failed to register global hotkey ⌃⌥O (OSStatus \(statusO))", category: "Hotkeys")
        }

        if statusA == noErr || statusO == noErr {
            var eventSpec = EventTypeSpec(
                eventClass: OSType(kEventClassKeyboard),
                eventKind: UInt32(kEventHotKeyPressed)
            )
            let handlerStatus = InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
                var hotKeyID = EventHotKeyID()
                let status = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard status == noErr else { return status }

                DispatchQueue.main.async {
                    let ctrl = SonyHeadphonesController.shared
                    guard ctrl.connectionStatus == .connected else { return }
                    if hotKeyID.id == 1 {
                        let nextMode: ANCMode = (ctrl.currentMode == .anc) ? .ambient : .anc
                        ctrl.sendModeCommand(mode: nextMode)
                    } else if hotKeyID.id == 2 {
                        ctrl.sendOptimizerCommand()
                    }
                }
                return noErr
            }, 1, &eventSpec, nil, &eventHandlerRef)
            if handlerStatus != noErr {
                TelemetryLogger.shared.log("Failed to install hotkey event handler (OSStatus \(handlerStatus))", category: "Hotkeys")
            }
        }
    }
}
