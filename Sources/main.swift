import AppKit
import SwiftUI
import UniformTypeIdentifiers

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let store = Store()
    private let popover = NSPopover()
    private var statusItem: NSStatusItem!

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.autosaveName = "Doorman"
        statusItem.button?.target = self
        statusItem.button?.action = #selector(togglePopover)
        statusItem.button?.imagePosition = .imageLeading

        let content = NSHostingController(rootView: ContentView(store: store) { [weak self] in self?.chooseFile() })
        content.sizingOptions = .preferredContentSize
        popover.contentViewController = content
        popover.behavior = .transient
        popover.delegate = self

        updateButton()
        store.start()

        // Show where Doorman lives the first time it runs.
        if !UserDefaults.standard.bool(forKey: "hasLaunched") {
            UserDefaults.standard.set(true, forKey: "hasLaunched")
            DispatchQueue.main.async { self.showPopover() }
        }
    }

    /// Opening the app again shows the list, in case the icon is hidden behind the notch.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showPopover()
        return false
    }

    private func updateButton() {
        let count = withObservationTracking { store.items.count } onChange: { [weak self] in
            DispatchQueue.main.async { self?.updateButton() }
        }
        guard let button = statusItem.button else { return }
        let image = NSImage(systemSymbolName: count == 0 ? "door.left.hand.closed" : "door.left.hand.open", accessibilityDescription: nil)
        image?.isTemplate = true
        button.image = image
        button.title = count == 0 ? "" : " \(count)"
        let label = count == 0 ? "Doorman: nothing is blocked" : "Doorman: \(count) blocked"
        button.toolTip = label
        button.setAccessibilityLabel(label)
    }

    @objc private func togglePopover() {
        if popover.isShown { popover.performClose(nil) } else { showPopover() }
    }

    private func showPopover() {
        guard let button = statusItem.button, !popover.isShown else { return }
        NSApp.activate()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
        store.scan()
    }

    /// Stay open while macOS asks for Touch ID or a password.
    func popoverShouldClose(_ popover: NSPopover) -> Bool { store.busyID == nil }
    func popoverDidClose(_ notification: Notification) { store.notice = nil }

    private func chooseFile() {
        popover.performClose(nil)
        let panel = NSOpenPanel()
        panel.message = "Choose an app or installer that macOS is blocking."
        panel.prompt = "Check"
        panel.allowedContentTypes = [.applicationBundle] + ["pkg", "mpkg"].compactMap { UTType(filenameExtension: $0) }
        panel.directoryURL = .downloadsDirectory
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            await store.choose(url)
            showPopover()
        }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
