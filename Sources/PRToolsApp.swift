import AppKit
import Carbon.HIToolbox
import SwiftUI

enum GlobalShortcut: String, CaseIterable {
    case controlShiftM, controlOptionM, commandControlM

    var title: String {
        switch self {
        case .controlShiftM: "⌃⇧M"
        case .controlOptionM: "⌃⌥M"
        case .commandControlM: "⌘⌃M"
        }
    }

    var modifiers: UInt32 {
        switch self {
        case .controlShiftM: UInt32(controlKey | shiftKey)
        case .controlOptionM: UInt32(controlKey | optionKey)
        case .commandControlM: UInt32(cmdKey | controlKey)
        }
    }
}

@main
struct PRToolsApp: App {
    @NSApplicationDelegateAdaptor(WidgetDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra("PR Tools", systemImage: "arrow.triangle.branch") {
            Button("Déplier / replier PR Tools") {
                delegate.controller.toggle()
            }
            Button(delegate.model.pinned ? "Désépingler le panneau" : "Épingler le panneau") {
                delegate.controller.togglePin()
            }
            Button("Actualiser GitLab") { Task { await delegate.model.refresh() } }
            Button("Réglages…") { delegate.controller.showSettings() }
            Divider()
            Button("Quitter PR Tools") { NSApplication.shared.terminate(nil) }
        }
        .menuBarExtraStyle(.menu)
    }
}

@MainActor
final class WidgetDelegate: NSObject, NSApplicationDelegate {
    let model = WidgetModel()
    lazy var controller = PanelController(model: model)
    private var polling: Task<Void, Never>?
    private var terminalPolling: Task<Void, Never>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        controller.start()
        polling = Task { [model] in
            while !Task.isCancelled {
                await model.refresh()
                try? await Task.sleep(for: .seconds(300))
            }
        }
        terminalPolling = Task { [model] in
            while !Task.isCancelled {
                model.checkTerminal()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        polling?.cancel()
        terminalPolling?.cancel()
        controller.stop()
    }
}

private final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class PanelController: NSObject {
    private let model: WidgetModel
    private let panel: FloatingPanel
    private let hosting = NSHostingView(rootView: AnyView(EmptyView()))
    private var settingsWindow: NSWindow?
    private var watcher: EventHandlerRef?
    private var hotKey: EventHotKeyRef?
    private var registeredShortcut: GlobalShortcut?
    private var expanded = false
    private var renderedHeight: Double?

    init(model: WidgetModel) {
        self.model = model
        panel = FloatingPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
                              backing: .buffered, defer: false)
        super.init()
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.contentView = hosting
        hosting.wantsLayer = true
    }

    func start() {
        expanded = model.pinned
        applyView()
        panel.orderFrontRegardless()
        observeModel()
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        registerHotkey()
    }

    func stop() {
        NotificationCenter.default.removeObserver(self)
        if let hotKey { UnregisterEventHotKey(hotKey); self.hotKey = nil }
        if let watcher { RemoveEventHandler(watcher); self.watcher = nil }
        registeredShortcut = nil
    }

    func toggle() {
        expanded.toggle()
        applyView()
        panel.orderFrontRegardless()
    }

    func togglePin() {
        model.pinned.toggle()
        if model.pinned { expanded = true }
        applyView()
        panel.orderFrontRegardless()
    }

    private func registerHotkey() {
        let shortcut = model.shortcut
        guard shortcut != registeredShortcut else { return }
        registeredShortcut = shortcut
        if let hotKey { UnregisterEventHotKey(hotKey); self.hotKey = nil }
        guard let dispatcher = GetEventDispatcherTarget() else {
            model.shortcutError = "Le répartiteur des événements clavier est indisponible."
            return
        }
        let signature: OSType = 0x5052544c
        if watcher == nil {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))
            let object = Unmanaged.passUnretained(self).toOpaque()
            let installed = InstallEventHandler(dispatcher, { _, event, info in
                guard let info, let event else { return OSStatus(eventNotHandledErr) }
                var hotKeyID = EventHotKeyID()
                let result = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                               nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
                guard result == noErr, hotKeyID.signature == 0x5052544c, hotKeyID.id == 1 else {
                    return OSStatus(eventNotHandledErr)
                }
                let controller = Unmanaged<PanelController>.fromOpaque(info).takeUnretainedValue()
                Task { @MainActor in controller.toggle() }
                return noErr
            }, 1, &spec, object, &watcher)
            guard installed == noErr else {
                model.shortcutError = "Impossible d’activer le raccourci (\(installed))."
                return
            }
        }
        let status = RegisterEventHotKey(UInt32(kVK_ANSI_M), shortcut.modifiers,
                                        EventHotKeyID(signature: signature, id: 1), dispatcher, 0, &hotKey)
        model.shortcutError = status == noErr && hotKey != nil
            ? nil : "Le raccourci \(shortcut.title) est indisponible (\(status)). Choisis une autre combinaison."
    }

    private var screen: NSScreen? {
        NSScreen.screens.first { Self.id($0) == model.screenID } ?? NSScreen.screens.first ?? NSScreen.main
    }

    static func id(_ screen: NSScreen) -> String {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return screen.localizedName }
        let display = CGDirectDisplayID(number.uint32Value)
        if let uuid = CGDisplayCreateUUIDFromDisplayID(display)?.takeRetainedValue(),
           let string = CFUUIDCreateString(nil, uuid) {
            return string as String
        }
        return number.stringValue
    }

    @objc private func screensChanged() {
        applyView()
    }

    private func observeModel() {
        withObservationTracking {
            _ = model.items
            _ = model.notice
            _ = model.summary(minimal: !expanded).halo
            _ = model.config.example
            _ = model.unreadCount
            _ = model.screenID
            _ = model.shortcut
            _ = model.collapsedSections
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.registerHotkey()
                self.applyView(refreshRoot: false)
                self.observeModel()
            }
        }
    }

    private func applyView(refreshRoot: Bool = true) {
        guard let bounds = screen?.visibleFrame else { return }
        if refreshRoot || renderedHeight != bounds.height {
            renderedHeight = bounds.height
            hosting.rootView = AnyView(WidgetView(model: model, expanded: expanded, maxHeight: bounds.height,
                                                  toggle: { [weak self] in self?.toggle() },
                                                  pin: { [weak self] in self?.togglePin() },
                                                  settings: { [weak self] in self?.showSettings() }))
        }
        hosting.invalidateIntrinsicContentSize()
        hosting.layoutSubtreeIfNeeded()
        let size = hosting.fittingSize
        guard size.width > 0, size.height > 0 else { return }
        let target = NSRect(x: bounds.maxX - size.width - 1, y: bounds.maxY - size.height - 1, width: size.width, height: size.height)
        if panel.frame != target { panel.setFrame(target, display: true, animate: false) }
    }

    func showSettings() {
        if settingsWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 520),
                                  styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            window.title = "Réglages PR Tools"
            window.isReleasedWhenClosed = false
            window.contentMinSize = NSSize(width: 620, height: 420)
            window.contentView = NSHostingView(rootView: SettingsView(model: model))
            window.center()
            settingsWindow = window
        }
        NSApplication.shared.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }
}
