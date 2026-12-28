import DozebotCore
import AppKit
import Combine
import SwiftUI

/// The menu bar icon and the panel under it.
@MainActor
final class StatusItem: NSObject {
    private let model: AppModel
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let popover = NSPopover()
    private var watching: AnyCancellable?

    init(model: AppModel, openSettings: @escaping () -> Void) {
        self.model = model
        super.init()
        let panel = NSHostingController(rootView: PanelView(model: model, openSettings: openSettings, close: { [popover] in popover.performClose(nil) }))
        panel.sizingOptions = .preferredContentSize
        popover.contentViewController = panel
        popover.behavior = .transient
        item.button?.target = self
        item.button?.action = #selector(toggle)
        watching = model.$text.removeDuplicates().sink { [weak self] in self?.show($0) }
    }

    private func show(_ text: PanelText) {
        item.button?.image = RobotIcon.image(text.robot, size: 18)
        // The shape alone isn't enough for everyone.
        item.button?.toolTip = "Dozebot: \(text.title). \(text.detail)"
        item.button?.setAccessibilityLabel("Dozebot: \(text.title)")
    }

    @objc private func toggle() {
        guard let button = item.button else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            model.panelOpened()
            Alerts.comeForward()
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
    }
}

@MainActor
final class Windows {
    private let model: AppModel
    private var settings: NSWindow?
    private var setup: NSWindow?

    init(model: AppModel) { self.model = model }

    func openSettings() {
        let window = settings ?? makeSettings()
        settings = window
        show(window)
    }

    func openSetup() {
        let view = SetupView(model: model) { [weak self] in self?.setup?.close() }
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.title = "Dozebot"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        setup = window
        show(window)
    }

    private func makeSettings() -> NSWindow {
        let tabs = NSTabViewController()
        tabs.tabStyle = .toolbar
        func add<V: View>(_ title: String, _ symbol: String, _ view: V) {
            let controller = NSHostingController(rootView: view)
            controller.sizingOptions = .preferredContentSize
            controller.title = title
            let tab = NSTabViewItem(viewController: controller)
            tab.label = title
            tab.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            tabs.addTabViewItem(tab)
        }
        add("Sleep", "moon", SleepSettings(model: model))
        add("Claude", "terminal", ClaudeSettings(model: model))
        add("General", "slider.horizontal.3", GeneralSettings(model: model))
        let window = NSWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable]
        window.toolbarStyle = .preference
        window.isReleasedWhenClosed = false
        return window
    }

    private func show(_ window: NSWindow) {
        if !window.isVisible { window.center() }
        Alerts.comeForward()
        window.makeKeyAndOrderFront(nil)
    }
}
