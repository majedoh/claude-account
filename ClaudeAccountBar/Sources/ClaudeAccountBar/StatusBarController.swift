import AppKit
import Observation
import SwiftUI

/// Manages the native AppKit `NSStatusItem`, `NSPopover`, and right-click/classic `NSMenu`.
@MainActor
public final class StatusBarController: NSObject, NSMenuDelegate, NSPopoverDelegate {
    private static let popoverWidth: CGFloat = 384

    private let viewModel: AppViewModel
    private let settings: AppSettings
    private let statusItem: NSStatusItem
    private let popover: NSPopover
    private var hostingController: NSHostingController<MenuPopoverView>?
    private var menuActionTargets: [MenuActionBox] = []
    private var isInvalidated = false

    public var currentScreen: NSScreen? {
        if popover.isShown, let popoverScreen = popover.contentViewController?.view.window?.screen {
            return popoverScreen
        }
        let mouseLocation = NSEvent.mouseLocation
        if let mouseScreen = NSScreen.screens.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) }) {
            return mouseScreen
        }
        return statusItem.button?.window?.screen
            ?? NSScreen.main
            ?? NSScreen.screens.first
    }

    public init(viewModel: AppViewModel, settings: AppSettings) {
        self.viewModel = viewModel
        self.settings = settings
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.popover = NSPopover()

        super.init()

        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self

        viewModel.onPopoverLayoutChanged = { [weak self] in
            self?.updatePopoverContentSize()
        }

        configureStatusButton()
        ensureHostingController()
        observeModelChanges()
    }

    public func invalidate() {
        isInvalidated = true
        closePopover()
        statusItem.menu = nil
        NSStatusBar.system.removeStatusItem(statusItem)
    }

    public func showPopover() {
        guard !isInvalidated, let button = statusItem.button else { return }

        Task { @MainActor [weak self] in
            await self?.viewModel.refreshUsageOnly()
        }

        if popover.isShown {
            NSApp.activate(ignoringOtherApps: true)
            updatePopoverContentSize()
            return
        }

        updatePopoverContentSize()
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    public func closePopover() {
        if popover.isShown {
            popover.performClose(nil)
        }
    }

    public func togglePopover() {
        if popover.isShown {
            closePopover()
        } else {
            showPopover()
        }
    }

    // MARK: - NSMenuDelegate & NSPopoverDelegate

    public func menuDidClose(_ menu: NSMenu) {
        statusItem.menu = nil
        menuActionTargets.removeAll()
    }

    public func popoverDidClose(_ notification: Notification) {
        // Keep observation active; nothing extra required on transient close.
    }

    // MARK: - Status Button Configuration & Observation

    private func configureStatusButton() {
        guard let button = statusItem.button else { return }
        button.target = self
        button.action = #selector(handleStatusBarClick(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        button.imageHugsTitle = true
        button.imageScaling = .scaleNone
        button.font = NSFont.menuBarFont(ofSize: 0)
        button.image = Self.makeStatusBarTemplateIcon()
        updateStatusBarButton()
    }

    private func observeModelChanges() {
        guard !isInvalidated else { return }

        withObservationTracking {
            _ = viewModel.snapshot
            _ = viewModel.verifications
            _ = viewModel.usageByProfile
            _ = settings.menuBarStyleMode
            _ = settings.badgeMode
            updateStatusBarButton()
            if popover.isShown {
                updatePopoverContentSize()
            }
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.observeModelChanges()
            }
        }
    }

    private func updateStatusBarButton() {
        guard let button = statusItem.button else { return }

        if settings.menuBarStyleMode == .menu && popover.isShown {
            closePopover()
        }

        if button.image == nil {
            button.image = Self.makeStatusBarTemplateIcon()
        }

        let activeName = viewModel.snapshot.activeProfileName
        let badgeTitle: String

        if let activeName, !activeName.isEmpty {
            switch settings.badgeMode {
            case .profileName:
                badgeTitle = activeName
            case .numberOnly:
                if let activeProfile = viewModel.snapshot.activeProfile {
                    badgeTitle = "\(activeProfile.index)"
                } else {
                    badgeTitle = ""
                }
            case .iconOnly:
                badgeTitle = ""
            }

            let identityDetail = activeStatusTooltipDetail(for: activeName)
            button.toolTip = "ClaudeAccountBar — \(identityDetail)\nClick to open · ⌥-Click to cycle profile"
        } else {
            // Never render "None" in the menu bar when no profile is active.
            badgeTitle = ""
            button.toolTip = "ClaudeAccountBar — No active profile\nClick to open"
        }

        button.title = badgeTitle
        button.imagePosition = badgeTitle.isEmpty ? .imageOnly : .imageLeading
    }

    private func activeStatusTooltipDetail(for activeName: String) -> String {
        let profileLabel = viewModel.snapshot.activeProfile?.displayTitle ?? activeName
        guard let state = viewModel.verifications[activeName],
              case .verified(let loggedIn, let email, let planTier, _, _, _) = state,
              loggedIn else {
            return profileLabel
        }
        let formattedPlan = CachedProfileIdentity.formatPlanTier(planTier)
        let parts = [profileLabel, email, formattedPlan].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.joined(separator: " · ")
    }

    private static func makeStatusBarTemplateIcon() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { _ in
            NSColor.black.setStroke()

            let bezelRect = NSRect(x: 1.75, y: 3.5, width: 14.5, height: 11.0)
            let bezel = NSBezierPath(roundedRect: bezelRect, xRadius: 3.0, yRadius: 3.0)
            bezel.lineWidth = 1.4
            bezel.stroke()

            let prompt = NSBezierPath()
            prompt.lineWidth = 1.45
            prompt.lineCapStyle = .round
            prompt.lineJoinStyle = .round
            prompt.move(to: NSPoint(x: 4.8, y: 11.2))
            prompt.line(to: NSPoint(x: 7.7, y: 9.0))
            prompt.line(to: NSPoint(x: 4.8, y: 6.8))
            prompt.move(to: NSPoint(x: 9.2, y: 6.8))
            prompt.line(to: NSPoint(x: 13.0, y: 6.8))
            prompt.stroke()

            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "ClaudeAccountBar"
        return image
    }

    @discardableResult
    private func ensureHostingController() -> NSHostingController<MenuPopoverView> {
        if let hostingController {
            return hostingController
        }

        let rootView = MenuPopoverView(viewModel: viewModel, settings: settings)
        let controller = NSHostingController(rootView: rootView)
        controller.sizingOptions = [.preferredContentSize]
        popover.contentViewController = controller
        self.hostingController = controller
        return controller
    }

    private func updatePopoverContentSize() {
        let controller = ensureHostingController()
        controller.view.layoutSubtreeIfNeeded()
        let fitted = controller.sizeThatFits(in: NSSize(width: Self.popoverWidth, height: 1200))
        if fitted.width > 0 && fitted.height > 0 {
            let targetSize = NSSize(width: Self.popoverWidth, height: fitted.height)
            controller.preferredContentSize = targetSize
            popover.contentSize = targetSize
        }
    }

    // MARK: - Click Handling

    @objc
    private func handleStatusBarClick(_ sender: NSStatusBarButton) {
        let currentEvent = NSApp.currentEvent
        let modifiers = currentEvent?.modifierFlags ?? NSEvent.modifierFlags
        let isRightClick = currentEvent?.type == .rightMouseUp
            || currentEvent?.type == .rightMouseDown
            || modifiers.contains(.control)
        let isOptionClick = modifiers.contains(.option)

        if isRightClick {
            presentStatusItemMenu(buildRightClickMenu())
            return
        }

        if isOptionClick {
            viewModel.cycleToNextProfile()
            return
        }

        switch settings.menuBarStyleMode {
        case .window:
            togglePopover()
        case .menu:
            presentStatusItemMenu(buildClassicMenu())
        }
    }

    private func presentStatusItemMenu(_ menu: NSMenu) {
        closePopover()
        menu.delegate = self
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
    }

    // MARK: - Dynamic NSMenu Builders

    private func buildRightClickMenu() -> NSMenu {
        menuActionTargets.removeAll()
        let menu = NSMenu()
        menu.autoenablesItems = false

        let headerTitle = activeHeaderMenuTitle()
        let headerItem = NSMenuItem(title: headerTitle, action: nil, keyEquivalent: "")
        headerItem.isEnabled = false
        menu.addItem(headerItem)
        menu.addItem(.separator())

        let profiles = viewModel.snapshot.profiles
        if profiles.isEmpty {
            let emptyItem = NSMenuItem(title: "No Claude Code profiles yet", action: nil, keyEquivalent: "")
            emptyItem.isEnabled = false
            menu.addItem(emptyItem)
        } else {
            for profile in profiles {
                let keyEq = (profile.index >= 1 && profile.index <= 9) ? "\(profile.index)" : ""
                let item = makeActionItem(
                    title: profileMenuTitle(for: profile, includeReadiness: true),
                    keyEquivalent: keyEq
                ) { [weak self] in
                    guard let self else { return }
                    Task { @MainActor in
                        await self.viewModel.switchToProfile(profile.name)
                    }
                }
                item.state = profile.isActive ? .on : .off
                menu.addItem(item)
            }

            menu.addItem(.separator())

            let switchAndLaunchItem = NSMenuItem(title: "Switch & Open", action: nil, keyEquivalent: "")
            let switchAndLaunchSubmenu = NSMenu()
            for profile in profiles {
                switchAndLaunchSubmenu.addItem(
                    makeActionItem(title: profileMenuTitle(for: profile, includeReadiness: false)) { [weak self] in
                        guard let self else { return }
                        Task { @MainActor in
                            await self.viewModel.switchAndOpenTerminal(profile)
                        }
                    }
                )
            }
            switchAndLaunchItem.submenu = switchAndLaunchSubmenu
            menu.addItem(switchAndLaunchItem)

            let switchFolderItem = NSMenuItem(title: "Switch & Open in Folder…", action: nil, keyEquivalent: "")
            let switchFolderSubmenu = NSMenu()
            for profile in profiles {
                switchFolderSubmenu.addItem(
                    makeActionItem(title: profileMenuTitle(for: profile, includeReadiness: false)) { [weak self] in
                        guard let self else { return }
                        Task { @MainActor in
                            await self.viewModel.switchAndChooseFolder(profile)
                        }
                    }
                )
            }
            switchFolderItem.submenu = switchFolderSubmenu
            menu.addItem(switchFolderItem)
        }

        menu.addItem(.separator())

        menu.addItem(
            makeActionItem(title: "Refresh Identity & Usage") { [weak self] in
                guard let self else { return }
                Task { @MainActor in
                    await self.viewModel.refreshAllMetadata()
                }
            }
        )

        let loginItem = makeActionItem(title: "Launch at Login") { [weak self] in
            guard let self else { return }
            self.viewModel.setLaunchAtLogin(!self.settings.launchAtLogin)
        }
        loginItem.state = settings.launchAtLogin ? .on : .off
        menu.addItem(loginItem)

        menu.addItem(
            makeActionItem(title: "Preferences…", keyEquivalent: ",") { [weak self] in
                self?.viewModel.openSettings()
            }
        )

        menu.addItem(
            makeActionItem(title: "Quit ClaudeAccountBar", keyEquivalent: "q") {
                NSApplication.shared.terminate(nil)
            }
        )

        return menu
    }

    private func buildClassicMenu() -> NSMenu {
        menuActionTargets.removeAll()
        let menu = NSMenu()
        menu.autoenablesItems = false

        let summaryItem = NSMenuItem(title: activeHeaderMenuTitle(), action: nil, keyEquivalent: "")
        summaryItem.isEnabled = false
        menu.addItem(summaryItem)

        if !viewModel.snapshot.health.isHealthy {
            menu.addItem(.separator())
            let healthItem = NSMenuItem(
                title: "Health Check (\(viewModel.snapshot.health.issues.count) issue(s))",
                action: nil,
                keyEquivalent: ""
            )
            let healthMenu = NSMenu()
            for issue in viewModel.snapshot.health.issues {
                let issueItem = NSMenuItem(title: issue.title, action: nil, keyEquivalent: "")
                issueItem.isEnabled = false
                healthMenu.addItem(issueItem)
            }
            healthMenu.addItem(.separator())
            if viewModel.hasShimPathIssue {
                healthMenu.addItem(
                    makeActionItem(title: "Fix PATH (~/\(viewModel.recommendedShellConfigFilename))") { [weak self] in
                        self?.viewModel.configureShellPathAutomatically()
                    }
                )
            }
            healthMenu.addItem(
                makeActionItem(title: "Copy PATH export") { [weak self] in
                    self?.viewModel.copyPathExportSnippet()
                }
            )
            healthMenu.addItem(
                makeActionItem(title: "Refresh") { [weak self] in
                    guard let self else { return }
                    Task { @MainActor in
                        await self.viewModel.refreshAllMetadata()
                    }
                }
            )
            healthItem.submenu = healthMenu
            menu.addItem(healthItem)
        }

        if let errorMessage = viewModel.snapshot.errorMessage, !errorMessage.isEmpty {
            menu.addItem(.separator())
            let errItem = NSMenuItem(title: "Error: \(errorMessage)", action: nil, keyEquivalent: "")
            errItem.isEnabled = false
            menu.addItem(errItem)
        }

        menu.addItem(.separator())

        let profiles = viewModel.snapshot.profiles
        if profiles.isEmpty {
            let emptyItem = NSMenuItem(title: "No Claude Code profiles yet", action: nil, keyEquivalent: "")
            emptyItem.isEnabled = false
            menu.addItem(emptyItem)
        } else {
            for profile in profiles {
                let keyEq = (profile.index >= 1 && profile.index <= 9) ? "\(profile.index)" : ""
                let item = makeActionItem(
                    title: profileMenuTitle(for: profile, includeReadiness: true),
                    keyEquivalent: keyEq
                ) { [weak self] in
                    guard let self else { return }
                    Task { @MainActor in
                        await self.viewModel.switchToProfile(profile.name)
                    }
                }
                item.state = profile.isActive ? .on : .off
                menu.addItem(item)
            }

            menu.addItem(.separator())

            let launchMenuItem = NSMenuItem(title: "Switch & Open", action: nil, keyEquivalent: "")
            let launchSubmenu = NSMenu()
            for profile in profiles {
                launchSubmenu.addItem(
                    makeActionItem(title: profileMenuTitle(for: profile, includeReadiness: false)) { [weak self] in
                        guard let self else { return }
                        Task { @MainActor in
                            await self.viewModel.switchAndOpenTerminal(profile)
                        }
                    }
                )
            }
            launchMenuItem.submenu = launchSubmenu
            menu.addItem(launchMenuItem)

            let folderLaunchItem = NSMenuItem(title: "Switch & Open in Folder…", action: nil, keyEquivalent: "")
            let folderLaunchSubmenu = NSMenu()
            for profile in profiles {
                folderLaunchSubmenu.addItem(
                    makeActionItem(title: profileMenuTitle(for: profile, includeReadiness: false)) { [weak self] in
                        guard let self else { return }
                        Task { @MainActor in
                            await self.viewModel.switchAndChooseFolder(profile)
                        }
                    }
                )
            }
            folderLaunchItem.submenu = folderLaunchSubmenu
            menu.addItem(folderLaunchItem)
        }

        menu.addItem(.separator())

        let dirHeader = NSMenuItem(title: "Folder: \(viewModel.displayWorkingDirectory)", action: nil, keyEquivalent: "")
        dirHeader.isEnabled = false
        menu.addItem(dirHeader)

        menu.addItem(
            makeActionItem(title: "Choose Working Directory…") { [weak self] in
                _ = self?.viewModel.chooseWorkingDirectory(reopenPopoverAfter: false)
            }
        )

        if !settings.recentWorkingDirectoryPaths.isEmpty {
            let recentsItem = NSMenuItem(title: "Recent Folders", action: nil, keyEquivalent: "")
            let recentsSubmenu = NSMenu()
            for path in settings.recentWorkingDirectoryPaths.prefix(8) {
                let item = makeActionItem(title: viewModel.shortenedPath(path)) { [weak self] in
                    self?.viewModel.selectRecentWorkingDirectory(path)
                }
                item.state = (path == settings.defaultWorkingDirectoryPath) ? .on : .off
                recentsSubmenu.addItem(item)
            }
            recentsSubmenu.addItem(.separator())
            recentsSubmenu.addItem(
                makeActionItem(title: "Use Home (~)") { [weak self] in
                    self?.viewModel.clearWorkingDirectory()
                }
            )
            recentsItem.submenu = recentsSubmenu
            menu.addItem(recentsItem)
        }

        let skipPermItem = makeActionItem(title: "Skip Permissions (--dangerously-skip-permissions)") { [weak self] in
            self?.settings.dangerouslySkipPermissions.toggle()
        }
        skipPermItem.state = settings.dangerouslySkipPermissions ? .on : .off
        menu.addItem(skipPermItem)

        let continueItem = makeActionItem(title: "Continue Last Session (--continue)") { [weak self] in
            self?.settings.continueSessionOnLaunch.toggle()
        }
        continueItem.state = settings.continueSessionOnLaunch ? .on : .off
        menu.addItem(continueItem)

        menu.addItem(.separator())

        menu.addItem(
            makeActionItem(title: "Add Account…") { [weak self] in
                self?.viewModel.openAddAccount()
            }
        )

        let removableProfiles = profiles.filter { !$0.isSystemDefault }
        if !removableProfiles.isEmpty {
            let removeMenuItem = NSMenuItem(title: "Remove Profile", action: nil, keyEquivalent: "")
            let removeSubmenu = NSMenu()
            for profile in removableProfiles {
                removeSubmenu.addItem(
                    makeActionItem(title: "\(profile.name)\(profile.isActive ? " (active)" : "")…") { [weak self] in
                        self?.viewModel.openRemoveProfile(profile)
                    }
                )
            }
            removeMenuItem.submenu = removeSubmenu
            menu.addItem(removeMenuItem)
        }

        let refreshItem = makeActionItem(
            title: viewModel.isVerifyingAny ? "Refreshing Identity & Usage…" : "Refresh Identity & Usage"
        ) { [weak self] in
            guard let self else { return }
            Task { @MainActor in
                await self.viewModel.refreshAllMetadata()
            }
        }
        refreshItem.isEnabled = !viewModel.isVerifyingAny
        menu.addItem(refreshItem)

        menu.addItem(.separator())

        let loginItem = makeActionItem(title: "Launch at Login") { [weak self] in
            guard let self else { return }
            self.viewModel.setLaunchAtLogin(!self.settings.launchAtLogin)
        }
        loginItem.state = settings.launchAtLogin ? .on : .off
        menu.addItem(loginItem)

        menu.addItem(
            makeActionItem(title: "Preferences…", keyEquivalent: ",") { [weak self] in
                self?.viewModel.openSettings()
            }
        )

        menu.addItem(.separator())

        menu.addItem(
            makeActionItem(title: "Quit ClaudeAccountBar", keyEquivalent: "q") {
                NSApplication.shared.terminate(nil)
            }
        )

        return menu
    }

    private func activeHeaderMenuTitle() -> String {
        guard let activeProfile = viewModel.snapshot.activeProfile else {
            return viewModel.snapshot.activeProfileName.map { "Active: \($0)" } ?? "No Active Profile"
        }
        return "Active: \(activeStatusTooltipDetail(for: activeProfile.name))"
    }

    private func profileMenuTitle(for profile: AccountProfile, includeReadiness: Bool) -> String {
        var primaryLabel = profile.name
        var detailParts: [String] = []
        var statusNote: String?

        if let state = viewModel.verifications[profile.name] {
            switch state {
            case .verified(let loggedIn, let email, let planTier, _, _, _):
                if loggedIn {
                    if let email, !email.isEmpty {
                        primaryLabel = email
                        detailParts.append(profile.name)
                    }
                    if let formattedPlan = CachedProfileIdentity.formatPlanTier(planTier) {
                        detailParts.append(formattedPlan)
                    }
                } else {
                    if let email, !email.isEmpty {
                        primaryLabel = email
                        detailParts.append(profile.name)
                    }
                    detailParts.append("Logged out")
                }
            case .failed:
                statusNote = "(verify failed)"
            case .checking:
                statusNote = "(checking…)"
            case .unverified:
                break
            }
        }

        var base = "\(profile.index). \(primaryLabel)"
        if !detailParts.isEmpty {
            base += " (\(detailParts.joined(separator: " · ")))"
        } else if let statusNote {
            base += " \(statusNote)"
        }

        if includeReadiness, let usage = viewModel.usageByProfile[profile.name] {
            if usage.turns5h == 0 {
                base += " — Ready"
            } else {
                let turnsText = "\(usage.turns5h) turn\(usage.turns5h == 1 ? "" : "s")"
                base += " — \(turnsText) (\(AccountUsageSummary.formatCompactCount(usage.tokens5h)) tok)"
            }
        }

        return base
    }

    private func makeActionItem(
        title: String,
        keyEquivalent: String = "",
        action: @escaping @MainActor () -> Void
    ) -> NSMenuItem {
        let box = MenuActionBox(action: action)
        menuActionTargets.append(box)
        let item = NSMenuItem(
            title: title,
            action: #selector(MenuActionBox.perform(_:)),
            keyEquivalent: keyEquivalent
        )
        item.target = box
        if !keyEquivalent.isEmpty {
            item.keyEquivalentModifierMask = [.command]
        }
        return item
    }
}

@MainActor
private final class MenuActionBox: NSObject {
    private let action: @MainActor () -> Void

    init(action: @escaping @MainActor () -> Void) {
        self.action = action
        super.init()
    }

    @objc
    func perform(_ sender: Any?) {
        action()
    }
}
