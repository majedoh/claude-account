import AppKit
import SwiftUI

/// Manages the native macOS Preferences window (`SettingsView`) across menu bar modes.
@MainActor
public final class SettingsWindowController {
    private let viewModel: AppViewModel
    private let settings: AppSettings
    private var window: NSWindow?

    public init(viewModel: AppViewModel, settings: AppSettings) {
        self.viewModel = viewModel
        self.settings = settings
    }

    public func show(activeScreen: NSScreen? = nil) {
        viewModel.onRequestClosePopover?()

        let window = ensureWindow()
        centerWindow(window, on: activeScreen)

        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    public func close() {
        window?.close()
    }

    private func ensureWindow() -> NSWindow {
        if let window {
            return window
        }

        let rootView = SettingsView(viewModel: viewModel, settings: settings)
        let hostingController = NSHostingController(rootView: rootView)
        hostingController.sizingOptions = [.preferredContentSize]

        let created = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 540),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        created.title = "ClaudeAccountBar Preferences"
        created.isReleasedWhenClosed = false
        created.contentViewController = hostingController
        created.setContentSize(NSSize(width: 560, height: 540))
        self.window = created
        return created
    }
}

/// Lightweight window controller hosting `AddAccountInlineView` when triggered from classic `.menu` mode.
@MainActor
public final class AddAccountWindowController {
    private let viewModel: AppViewModel
    private let settings: AppSettings
    private var window: NSWindow?

    public init(viewModel: AppViewModel, settings: AppSettings) {
        self.viewModel = viewModel
        self.settings = settings
    }

    public func show(activeScreen: NSScreen? = nil) {
        viewModel.onRequestClosePopover?()

        let contentView = AddAccountInlineView(
            viewModel: viewModel,
            settings: settings,
            onClose: { [weak self] in
                self?.close()
            }
        )
        .frame(width: 360)
        .fixedSize(horizontal: false, vertical: true)

        let hostingController = NSHostingController(rootView: contentView)
        hostingController.sizingOptions = [.preferredContentSize]

        let targetWindow: NSWindow
        if let existing = window {
            existing.contentViewController = hostingController
            targetWindow = existing
        } else {
            let created = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 360, height: 320),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            created.title = "Add Claude Account"
            created.isReleasedWhenClosed = false
            created.contentViewController = hostingController
            self.window = created
            targetWindow = created
        }

        hostingController.view.layoutSubtreeIfNeeded()
        let fittingSize = hostingController.sizeThatFits(in: NSSize(width: 360, height: 800))
        if fittingSize.width > 0 && fittingSize.height > 0 {
            targetWindow.setContentSize(NSSize(width: 360, height: fittingSize.height))
        }
        centerWindow(targetWindow, on: activeScreen)

        NSApp.activate(ignoringOtherApps: true)
        targetWindow.makeKeyAndOrderFront(nil)
    }

    public func close() {
        window?.close()
    }
}

/// Lightweight window controller hosting `RemoveProfileInlineView` when triggered from classic `.menu` mode.
@MainActor
public final class RemoveProfileWindowController {
    private let viewModel: AppViewModel
    private var window: NSWindow?

    public init(viewModel: AppViewModel) {
        self.viewModel = viewModel
    }

    public func show(profile: AccountProfile, activeScreen: NSScreen? = nil) {
        viewModel.onRequestClosePopover?()

        let contentView = RemoveProfileInlineView(
            profile: profile,
            viewModel: viewModel,
            onClose: { [weak self] in
                self?.close()
            }
        )
        .frame(width: 360)
        .fixedSize(horizontal: false, vertical: true)

        let hostingController = NSHostingController(rootView: contentView)
        hostingController.sizingOptions = [.preferredContentSize]

        let targetWindow: NSWindow
        if let existing = window {
            existing.contentViewController = hostingController
            targetWindow = existing
        } else {
            let created = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 360, height: 280),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            created.title = "Remove Profile"
            created.isReleasedWhenClosed = false
            created.contentViewController = hostingController
            self.window = created
            targetWindow = created
        }

        hostingController.view.layoutSubtreeIfNeeded()
        let fittingSize = hostingController.sizeThatFits(in: NSSize(width: 360, height: 800))
        if fittingSize.width > 0 && fittingSize.height > 0 {
            targetWindow.setContentSize(NSSize(width: 360, height: fittingSize.height))
        }
        centerWindow(targetWindow, on: activeScreen)

        NSApp.activate(ignoringOtherApps: true)
        targetWindow.makeKeyAndOrderFront(nil)
    }

    public func close() {
        window?.close()
    }
}

@MainActor
private func centerWindow(_ window: NSWindow, on activeScreen: NSScreen?) {
    let screen = activeScreen ?? NSScreen.main ?? NSScreen.screens.first
    guard let visibleFrame = screen?.visibleFrame else {
        window.center()
        return
    }
    let size = window.frame.size
    let originX = floor(visibleFrame.midX - size.width / 2.0)
    let originY = floor(visibleFrame.midY - size.height / 2.0)
    window.setFrameOrigin(NSPoint(x: originX, y: originY))
}
