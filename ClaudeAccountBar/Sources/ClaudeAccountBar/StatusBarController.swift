import AppKit
import Observation
import SwiftUI

/// Manages the native AppKit `NSStatusItem`, `NSPopover`, and right-click/classic `NSMenu`.
@MainActor
public final class StatusBarController: NSObject, NSMenuDelegate, NSPopoverDelegate {
    private static let popoverWidth: CGFloat = 408

    private let viewModel: AppViewModel
    private let settings: AppSettings
    private let statusItem: NSStatusItem
    private let popover: NSPopover
    private var hostingController: NSHostingController<MenuPopoverView>?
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

        viewModel.isPopoverVisible = true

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
        viewModel.isPopoverVisible = false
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
        guard statusItem.menu === menu else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.statusItem.menu === menu else { return }
            self.statusItem.menu = nil
        }
    }

    @objc
    private func handleMenuItemAction(_ sender: NSMenuItem) {
        statusItem.menu = nil
        guard let box = sender.representedObject as? MenuActionBox else { return }
        box.perform()
    }

    public func popoverDidClose(_ notification: Notification) {
        viewModel.isPopoverVisible = false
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
            _ = viewModel.diagnosticsByProfile
            _ = viewModel.bannerError
            _ = viewModel.bannerNotice
            _ = settings.menuBarStyleMode
            _ = settings.badgeMode
            _ = settings.usageDisplayMode
            _ = settings.popoverCardDensity
            _ = settings.popoverDefaultTab
            _ = settings.showMenuBarStatusDot
            _ = settings.permissionMode
            _ = settings.modelChoice
            _ = settings.customModelName
            _ = settings.fallbackModelName
            _ = settings.effortLevel
            _ = settings.sessionMode
            _ = settings.forkSessionOnResume
            _ = settings.remoteControlMode
            _ = settings.chromeMode
            _ = settings.connectIDEOnLaunch
            _ = settings.safeModeOnLaunch
            _ = settings.bareModeOnLaunch
            _ = settings.verboseOnLaunch
            _ = settings.worktreeOnLaunch
            _ = settings.additionalClaudeFlags
            _ = settings.autoCompactMode
            _ = settings.sessionNamingMode
            _ = settings.customSessionName
            _ = settings.appendSystemPrompt
            _ = settings.customAgentName
            _ = settings.openInClaudeDesktop
            _ = settings.defaultWorkingDirectoryPath
            _ = settings.pinnedWorkingDirectoryPaths
            _ = settings.recentWorkingDirectoryPaths
            _ = settings.profileSortOrder
            _ = settings.workspaceRules
            _ = settings.profileOverrides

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
        let activeProfile = viewModel.snapshot.activeProfile

        if let activeName, !activeName.isEmpty {
            let badgeText = resolvedBadgeTitle(activeName: activeName, activeProfile: activeProfile)
            let dotColor = statusDotNSColor(for: activeName)

            if settings.showMenuBarStatusDot {
                button.attributedTitle = makeBadgeAttributedTitle(text: badgeText, dotColor: dotColor)
                button.imagePosition = .imageLeading
            } else {
                button.title = badgeText
                button.imagePosition = badgeText.isEmpty ? .imageOnly : .imageLeading
            }

            let identityDetail = activeStatusTooltipDetail(for: activeName)
            button.toolTip = "ClaudeAccountBar — \(identityDetail)\nClick to open · ⌥-Click to cycle profile"
        } else {
            // Never render "None" in the menu bar when no profile is active.
            button.title = ""
            button.imagePosition = .imageOnly
            button.toolTip = "ClaudeAccountBar — No active profile\nClick to open"
        }
    }

    private func resolvedBadgeTitle(activeName: String, activeProfile: AccountProfile?) -> String {
        switch settings.badgeMode {
        case .profileName:
            if let activeProfile {
                return settings.shortBadgeLabel(for: activeProfile)
            }
            return activeName
        case .emailPrefix:
            if let activeProfile,
               let prefix = viewModel.activeEmailPrefix(for: activeProfile),
               !prefix.isEmpty {
                return prefix
            }
            if let activeProfile {
                return settings.shortBadgeLabel(for: activeProfile)
            }
            return activeName
        case .profileAndWorkspace:
            let profilePart = activeProfile.map { settings.shortBadgeLabel(for: $0) } ?? activeName
            if let workspacePart = activeWorkspaceBadgeLabel(for: activeName), !workspacePart.isEmpty {
                return "\(profilePart) · \(workspacePart)"
            }
            return profilePart
        case .numberOnly:
            if let activeProfile = viewModel.orderedProfiles.first(where: \.isActive) ?? activeProfile {
                return "\(activeProfile.index)"
            }
            return ""
        case .iconOnly:
            return ""
        }
    }

    private func activeWorkspaceBadgeLabel(for activeName: String) -> String? {
        let configuredDir = settings.defaultWorkingDirectoryPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !configuredDir.isEmpty {
            if let rule = settings.workspaceRule(for: configuredDir) {
                return truncateBadgeComponent(rule.displayName, maxLength: 16)
            }
            let leaf = URL(fileURLWithPath: configuredDir, isDirectory: true).lastPathComponent
            if !leaf.isEmpty {
                return truncateBadgeComponent(leaf, maxLength: 16)
            }
        }
        if let latestProject = viewModel.usageByProfile[activeName]?.latestSession?.projectName,
           !latestProject.isEmpty {
            return truncateBadgeComponent(latestProject, maxLength: 16)
        }
        return nil
    }

    private func truncateBadgeComponent(_ value: String, maxLength: Int) -> String {
        guard value.count > maxLength else { return value }
        return String(value.prefix(max(1, maxLength - 1))) + "…"
    }

    private func statusDotNSColor(for activeName: String) -> NSColor {
        if let activeProfile = viewModel.snapshot.profiles.first(where: { $0.name == activeName }) {
            let availability = viewModel.availabilityState(for: activeProfile)
            switch availability {
            case .active:
                return .systemGreen
            case .activeCooldown, .cooldown, .loggedOut:
                return .systemOrange
            case .disabled:
                return .systemGray
            case .authError:
                return .systemRed
            case .available:
                return .systemGreen
            }
        }
        guard let state = viewModel.verifications[activeName] else {
            return .systemGreen
        }
        switch state {
        case .verified(let loggedIn, _, _, _, _, _):
            return loggedIn ? .systemGreen : .systemOrange
        case .failed:
            return .systemRed
        case .checking, .unverified:
            return .systemGreen
        }
    }

    private func makeBadgeAttributedTitle(text: String, dotColor: NSColor) -> NSAttributedString {
        let attributed = NSMutableAttributedString()
        let dotAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: text.isEmpty ? 7.5 : 8.5, weight: .bold),
            .foregroundColor: dotColor,
            .baselineOffset: text.isEmpty ? 1.0 : 1.2
        ]
        attributed.append(NSAttributedString(string: text.isEmpty ? "●" : "● ", attributes: dotAttributes))

        if !text.isEmpty {
            let textAttributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.menuBarFont(ofSize: 0),
                .foregroundColor: NSColor.labelColor
            ]
            attributed.append(NSAttributedString(string: text, attributes: textAttributes))
        }
        return attributed
    }

    private func activeStatusTooltipDetail(for activeName: String) -> String {
        let activeProfile = viewModel.snapshot.activeProfile
            ?? viewModel.snapshot.profiles.first(where: { $0.name == activeName })
        let profileLabel = activeProfile.map { viewModel.displayTitle(for: $0) } ?? activeName
        var parts: [String] = [profileLabel]

        if let state = viewModel.verifications[activeName],
           case .verified(let loggedIn, let email, let planTier, _, _, _) = state,
           loggedIn {
            if let email, !email.isEmpty, email != profileLabel {
                parts.append(email)
            }
            if let formattedPlan = CachedProfileIdentity.formatPlanTier(planTier), !formattedPlan.isEmpty {
                parts.append(formattedPlan)
            }
        }

        if let activeProfile {
            let availability = viewModel.availabilityState(for: activeProfile)
            if case .activeCooldown(let until, _) = availability,
               let remaining = ProfileAvailabilityState.formatCountdown(until: until) {
                parts.append("Cooldown · resets in \(remaining)")
            } else if case .loggedOut = availability {
                parts.append("Logged out")
            } else if case .disabled = availability {
                parts.append("Disabled")
            }
        }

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
        let maxHeight: CGFloat
        if let visibleHeight = currentScreen?.visibleFrame.height, visibleHeight > 200 {
            maxHeight = max(260, visibleHeight - 32)
        } else {
            maxHeight = 900
        }
        let fitted = controller.sizeThatFits(in: NSSize(width: Self.popoverWidth, height: maxHeight))
        if fitted.width > 0 && fitted.height > 0 {
            let clampedHeight = min(fitted.height, maxHeight)
            let targetSize = NSSize(width: Self.popoverWidth, height: clampedHeight)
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

    // MARK: - Testing Hooks

    internal func buildClassicMenuForTesting() -> NSMenu {
        buildClassicMenu()
    }

    internal func buildRightClickMenuForTesting() -> NSMenu {
        buildRightClickMenu()
    }

    // MARK: - Dynamic NSMenu Builders

    private func buildRightClickMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        let headerTitle = activeHeaderMenuTitle()
        let headerItem = NSMenuItem(title: headerTitle, action: nil, keyEquivalent: "")
        headerItem.isEnabled = false
        menu.addItem(headerItem)
        menu.addItem(.separator())

        let profiles = viewModel.orderedProfiles
        if profiles.isEmpty {
            let emptyItem = NSMenuItem(title: "No Claude Code profiles yet", action: nil, keyEquivalent: "")
            emptyItem.isEnabled = false
            menu.addItem(emptyItem)
        } else {
            appendProfileSelectionAndLaunchItems(to: menu, profiles: profiles)
        }

        menu.addItem(.separator())
        appendRecentSessionsSubmenu(to: menu)
        appendSmartWorkspacesSubmenu(to: menu)
        appendLaunchControlSubmenus(to: menu)
        menu.addItem(.separator())
        appendMaintenanceSubmenu(to: menu)

        menu.addItem(
            makeActionItem(title: "Refresh Identity & Activity") { [weak self] in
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

        let targetMode: MenuBarStyleMode = settings.menuBarStyleMode == .menu ? .window : .menu
        menu.addItem(makeSwitchViewModeItem(targetMode: targetMode))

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
                makeActionItem(title: "Open Diagnostics…") { [weak self] in
                    self?.viewModel.openSettings(section: .diagnostics)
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

        let profiles = viewModel.orderedProfiles
        if profiles.isEmpty {
            let emptyItem = NSMenuItem(title: "No Claude Code profiles yet", action: nil, keyEquivalent: "")
            emptyItem.isEnabled = false
            menu.addItem(emptyItem)
        } else {
            appendProfileSelectionAndLaunchItems(to: menu, profiles: profiles)
        }

        menu.addItem(.separator())
        appendRecentSessionsSubmenu(to: menu)

        let dirHeader = NSMenuItem(title: "Folder: \(viewModel.displayWorkingDirectory)", action: nil, keyEquivalent: "")
        dirHeader.isEnabled = false
        menu.addItem(dirHeader)

        menu.addItem(
            makeActionItem(title: "Choose Working Directory…") { [weak self] in
                _ = self?.viewModel.chooseWorkingDirectory(reopenPopoverAfter: false)
            }
        )

        appendSmartWorkspacesSubmenu(to: menu)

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

        menu.addItem(.separator())
        appendLaunchControlSubmenus(to: menu)
        menu.addItem(.separator())
        appendMaintenanceSubmenu(to: menu)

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
                let label = viewModel.displayTitle(for: profile)
                removeSubmenu.addItem(
                    makeActionItem(title: "\(label)\(profile.isActive ? " (active)" : "")…") { [weak self] in
                        self?.viewModel.openRemoveProfile(profile)
                    }
                )
            }
            removeMenuItem.submenu = removeSubmenu
            menu.addItem(removeMenuItem)
        }

        let refreshItem = makeActionItem(
            title: viewModel.isVerifyingAny ? "Refreshing Identity & Activity…" : "Refresh Identity & Activity"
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

        menu.addItem(makeSwitchViewModeItem(targetMode: .window))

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

    // MARK: - Shared Menu Section Builders

    private func appendProfileSelectionAndLaunchItems(to menu: NSMenu, profiles: [AccountProfile]) {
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

        let activeExclusion: Set<String> = viewModel.snapshot.activeProfile.map { [$0.name] } ?? []
        let nextAvailable = viewModel.bestAvailableProfile(excluding: activeExclusion)
        let nextAvailableTitle: String = {
            if let nextAvailable {
                return "Switch to Next Available (\(viewModel.displayTitle(for: nextAvailable)))"
            }
            return "Switch to Next Available"
        }()
        let nextAvailableItem = makeActionItem(title: nextAvailableTitle) { [weak self] in
            guard let self else { return }
            Task { @MainActor in
                await self.viewModel.switchToNextAvailableProfile()
            }
        }
        nextAvailableItem.isEnabled = (nextAvailable != nil)
        menu.addItem(nextAvailableItem)

        let managedProfiles = profiles.filter { !$0.isSystemDefault }
        if !managedProfiles.isEmpty {
            let cooldownItem = NSMenuItem(title: "Cooldown", action: nil, keyEquivalent: "")
            let cooldownMenu = NSMenu()
            for profile in managedProfiles {
                let state = viewModel.availabilityState(for: profile)
                let statusSuffix: String = {
                    if let remaining = state.formattedCooldownRemaining() {
                        return " (Cooldown · \(remaining))"
                    }
                    return ""
                }()
                let profileSubItem = NSMenuItem(
                    title: "\(viewModel.displayTitle(for: profile))\(statusSuffix)",
                    action: nil,
                    keyEquivalent: ""
                )
                let durationsMenu = NSMenu()
                for (label, duration) in [("Mark 1h", "1h"), ("Mark 2h", "2h"), ("Mark 5h", "5h")] {
                    durationsMenu.addItem(
                        makeActionItem(title: label) { [weak self] in
                            guard let self else { return }
                            Task { @MainActor in
                                await self.viewModel.markProfileCooldown(profile, duration: duration)
                            }
                        }
                    )
                }
                durationsMenu.addItem(.separator())
                let clearItem = makeActionItem(title: "Clear Cooldown") { [weak self] in
                    guard let self else { return }
                    Task { @MainActor in
                        await self.viewModel.clearProfileCooldown(profile)
                    }
                }
                clearItem.isEnabled = state.isCooldown || profile.cooldown != nil
                durationsMenu.addItem(clearItem)
                profileSubItem.submenu = durationsMenu
                cooldownMenu.addItem(profileSubItem)
            }
            cooldownItem.submenu = cooldownMenu
            menu.addItem(cooldownItem)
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

    private func appendRecentSessionsSubmenu(to menu: NSMenu) {
        let recentItem = NSMenuItem(title: "Recent Sessions", action: nil, keyEquivalent: "")
        let recentSubmenu = NSMenu()

        let sessions = viewModel.allRecentSessions
        if sessions.isEmpty {
            let empty = NSMenuItem(title: "No recent local sessions", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            recentSubmenu.addItem(empty)
        } else {
            for entry in sessions.prefix(10) {
                let accountLabel = viewModel.displayTitle(for: entry.profile)
                let modelPart = RecentClaudeSession.formatModelDisplayName(entry.session.modelName).map { " · \($0)" } ?? ""
                let title = "[\(accountLabel)] \(entry.session.compactBreadcrumb())\(modelPart)"
                recentSubmenu.addItem(
                    makeActionItem(title: title) { [weak self] in
                        guard let self else { return }
                        Task { @MainActor in
                            await self.viewModel.resumeRecentSession(entry.session, for: entry.profile)
                        }
                    }
                )
            }
        }

        recentItem.submenu = recentSubmenu
        menu.addItem(recentItem)
    }

    private func appendSmartWorkspacesSubmenu(to menu: NSMenu) {
        guard !settings.pinnedWorkingDirectoryPaths.isEmpty else { return }
        let workspacesItem = NSMenuItem(title: "Smart Workspaces", action: nil, keyEquivalent: "")
        let workspacesSubmenu = NSMenu()

        for path in settings.pinnedWorkingDirectoryPaths {
            let rule = settings.workspaceRule(for: path)
            let label = rule?.displayName ?? viewModel.shortenedPath(path)
            let preferredLabel = rule?.preferredProfileName.map { " (\($0))" } ?? ""
            let item = makeActionItem(title: "▶ \(label)\(preferredLabel) — \(viewModel.shortenedPath(path))") { [weak self] in
                guard let self else { return }
                let fallback = self.viewModel.snapshot.activeProfile ?? self.viewModel.orderedProfiles.first
                Task { @MainActor in
                    await self.viewModel.launchWorkspace(path: path, fallbackProfile: fallback)
                }
            }
            item.state = (path == settings.defaultWorkingDirectoryPath) ? .on : .off
            workspacesSubmenu.addItem(item)
        }

        workspacesSubmenu.addItem(.separator())

        let setFolderSubmenuItem = NSMenuItem(title: "Set Default Folder Only", action: nil, keyEquivalent: "")
        let setFolderSubmenu = NSMenu()
        for path in settings.pinnedWorkingDirectoryPaths {
            let item = makeActionItem(title: viewModel.shortenedPath(path)) { [weak self] in
                self?.viewModel.selectRecentWorkingDirectory(path)
            }
            item.state = (path == settings.defaultWorkingDirectoryPath) ? .on : .off
            setFolderSubmenu.addItem(item)
        }
        setFolderSubmenuItem.submenu = setFolderSubmenu
        workspacesSubmenu.addItem(setFolderSubmenuItem)

        workspacesSubmenu.addItem(
            makeActionItem(title: "Use Home (~)") { [weak self] in
                self?.viewModel.clearWorkingDirectory()
            }
        )
        workspacesSubmenu.addItem(
            makeActionItem(title: "Manage Smart Workspaces…") { [weak self] in
                self?.viewModel.openSettings(section: .workspaces)
            }
        )

        workspacesItem.submenu = workspacesSubmenu
        menu.addItem(workspacesItem)
    }

    private func appendLaunchControlSubmenus(to menu: NSMenu) {
        let presetsItem = NSMenuItem(title: "Launch Presets", action: nil, keyEquivalent: "")
        let presetsSubmenu = NSMenu()
        for preset in settings.allPresets {
            let title = preset.subtitle.isEmpty ? preset.name : "\(preset.name) — \(preset.subtitle)"
            presetsSubmenu.addItem(
                makeActionItem(title: title) { [weak self] in
                    self?.viewModel.applyPreset(preset)
                }
            )
        }
        presetsSubmenu.addItem(.separator())
        presetsSubmenu.addItem(
            makeActionItem(title: "Open Launch Studio…") { [weak self] in
                self?.viewModel.openSettings(section: .launchStudio)
            }
        )
        presetsItem.submenu = presetsSubmenu
        menu.addItem(presetsItem)

        let permissionItem = NSMenuItem(
            title: "Permission Mode (\(settings.permissionMode.shortLabel))",
            action: nil,
            keyEquivalent: ""
        )
        let permissionSubmenu = NSMenu()
        for mode in ClaudePermissionMode.allCases {
            let item = makeActionItem(title: mode.displayName) { [weak self] in
                self?.settings.permissionMode = mode
            }
            item.state = settings.permissionMode == mode ? .on : .off
            permissionSubmenu.addItem(item)
        }
        permissionItem.submenu = permissionSubmenu
        menu.addItem(permissionItem)

        let modelItem = NSMenuItem(
            title: "Model (\(settings.modelChoice.shortLabel))",
            action: nil,
            keyEquivalent: ""
        )
        let modelSubmenu = NSMenu()
        for choice in ClaudeModelChoice.allCases {
            let item = makeActionItem(title: choice.displayName) { [weak self] in
                self?.settings.modelChoice = choice
            }
            item.state = settings.modelChoice == choice ? .on : .off
            modelSubmenu.addItem(item)
        }
        modelSubmenu.addItem(.separator())
        for effort in ClaudeEffortLevel.allCases {
            let effortItem = makeActionItem(title: "Effort: \(effort.displayName)") { [weak self] in
                self?.settings.effortLevel = effort
            }
            effortItem.state = settings.effortLevel == effort ? .on : .off
            modelSubmenu.addItem(effortItem)
        }
        modelItem.submenu = modelSubmenu
        menu.addItem(modelItem)

        let sessionItem = NSMenuItem(
            title: "Session Mode (\(settings.sessionMode.shortLabel))",
            action: nil,
            keyEquivalent: ""
        )
        let sessionSubmenu = NSMenu()
        for mode in ClaudeSessionMode.allCases {
            let item = makeActionItem(title: mode.displayName) { [weak self] in
                self?.settings.sessionMode = mode
            }
            item.state = settings.sessionMode == mode ? .on : .off
            sessionSubmenu.addItem(item)
        }
        sessionSubmenu.addItem(.separator())
        let worktreeItem = makeActionItem(title: "Isolated Git Worktree (--worktree)") { [weak self] in
            self?.settings.worktreeOnLaunch.toggle()
        }
        worktreeItem.state = settings.worktreeOnLaunch ? .on : .off
        sessionSubmenu.addItem(worktreeItem)

        let desktopItem = makeActionItem(title: "Open in Claude Desktop (--desktop)") { [weak self] in
            self?.settings.openInClaudeDesktop.toggle()
        }
        desktopItem.state = settings.openInClaudeDesktop ? .on : .off
        sessionSubmenu.addItem(desktopItem)

        sessionSubmenu.addItem(.separator())
        for compact in AutoCompactMode.allCases {
            let compactItem = makeActionItem(title: "Auto-Compact: \(compact.displayName)") { [weak self] in
                self?.settings.autoCompactMode = compact
            }
            compactItem.state = settings.autoCompactMode == compact ? .on : .off
            sessionSubmenu.addItem(compactItem)
        }

        sessionItem.submenu = sessionSubmenu
        menu.addItem(sessionItem)

        let remoteControlItem = NSMenuItem(
            title: "Remote Control (/rc) (\(settings.remoteControlMode.shortLabel))",
            action: nil,
            keyEquivalent: ""
        )
        let remoteControlSubmenu = NSMenu()
        for mode in RemoteControlLaunchMode.allCases {
            let item = makeActionItem(title: mode.displayName) { [weak self] in
                self?.settings.remoteControlMode = mode
            }
            item.state = settings.remoteControlMode == mode ? .on : .off
            remoteControlSubmenu.addItem(item)
        }
        remoteControlItem.submenu = remoteControlSubmenu
        menu.addItem(remoteControlItem)
    }

    private func appendMaintenanceSubmenu(to menu: NSMenu) {
        let hasAlert = viewModel.hasAnyFailedUpdateMarker
        let title = hasAlert
            ? "Maintenance (Auto-update alert)"
            : "Maintenance (Update Claude / Claude Doctor)"
        let maintenanceItem = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let submenu = NSMenu()

        submenu.addItem(
            makeActionItem(title: "Update Claude Code") { [weak self] in
                guard let self else { return }
                Task { @MainActor in
                    await self.viewModel.runClaudeUpdateInTerminal()
                }
            }
        )
        submenu.addItem(
            makeActionItem(title: "Run Claude Doctor") { [weak self] in
                guard let self else { return }
                Task { @MainActor in
                    await self.viewModel.runClaudeDoctorInTerminal()
                }
            }
        )

        if hasAlert {
            submenu.addItem(.separator())
            submenu.addItem(
                makeActionItem(title: "Clear Stale Update Alert") { [weak self] in
                    self?.viewModel.clearStaleAutoUpdateWarnings()
                }
            )
        }

        if settings.remoteControlMode == .followConfig && !viewModel.profilesWithRemoteControlAtStartup.isEmpty {
            submenu.addItem(
                makeActionItem(title: "Set Remote Control → Off") { [weak self] in
                    self?.viewModel.suppressRemoteControlStartup()
                }
            )
        }

        submenu.addItem(.separator())
        submenu.addItem(
            makeActionItem(title: "Copy Launch Command") { [weak self] in
                self?.viewModel.copyLaunchCommandPreview()
            }
        )
        submenu.addItem(
            makeActionItem(title: "Open Diagnostics…") { [weak self] in
                self?.viewModel.openSettings(section: .diagnostics)
            }
        )

        maintenanceItem.submenu = submenu
        menu.addItem(maintenanceItem)
    }

    private func activeHeaderMenuTitle() -> String {
        guard let activeProfile = viewModel.snapshot.activeProfile else {
            return viewModel.snapshot.activeProfileName.map { "Active: \($0)" } ?? "No Active Profile"
        }
        return "Active: \(activeStatusTooltipDetail(for: activeProfile.name))"
    }

    private func profileMenuTitle(for profile: AccountProfile, includeReadiness: Bool) -> String {
        var primaryLabel = viewModel.displayTitle(for: profile)
        var detailParts: [String] = []
        var statusNote: String?

        if primaryLabel != profile.name {
            detailParts.append(profile.name)
        }

        if let state = viewModel.verifications[profile.name] {
            switch state {
            case .verified(let loggedIn, let email, let planTier, _, _, _):
                if loggedIn {
                    if let email, !email.isEmpty, email != primaryLabel {
                        if primaryLabel == profile.displayTitle {
                            primaryLabel = email
                            if !detailParts.contains(profile.name) {
                                detailParts.append(profile.name)
                            }
                        } else {
                            detailParts.append(email)
                        }
                    }
                    if let formattedPlan = CachedProfileIdentity.formatPlanTier(planTier) {
                        detailParts.append(formattedPlan)
                    }
                } else {
                    if let email, !email.isEmpty, email != primaryLabel {
                        detailParts.append(email)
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

        let availability = viewModel.availabilityState(for: profile)
        switch availability {
        case .activeCooldown(let until, _), .cooldown(let until, _):
            if let remaining = ProfileAvailabilityState.formatCountdown(until: until) {
                detailParts.append("Cooldown \(remaining)")
            } else {
                detailParts.append("Cooldown")
            }
        case .disabled:
            detailParts.append("Disabled")
        case .active, .available, .loggedOut, .authError:
            break
        }

        var base = "\(profile.index). \(primaryLabel)"
        if !detailParts.isEmpty {
            base += " (\(detailParts.joined(separator: " · ")))"
        } else if let statusNote {
            base += " \(statusNote)"
        }

        if includeReadiness,
           let usage = viewModel.usageByProfile[profile.name],
           let summaryText = usage.primarySummaryText(for: settings.usageDisplayMode) {
            base += " — \(summaryText)"
        }

        return base
    }

    private func makeSwitchViewModeItem(targetMode: MenuBarStyleMode) -> NSMenuItem {
        let title = targetMode == .window ? "Switch to Popover Window" : "Switch to Classic Menu"
        return makeActionItem(title: title) { [weak self] in
            guard let self else { return }
            self.settings.menuBarStyleMode = targetMode
            if targetMode == .window {
                DispatchQueue.main.async { [weak self] in
                    self?.showPopover()
                }
            }
        }
    }

    private func makeActionItem(
        title: String,
        keyEquivalent: String = "",
        action: @escaping @MainActor () -> Void
    ) -> NSMenuItem {
        let box = MenuActionBox(action: action)
        let item = NSMenuItem(
            title: title,
            action: #selector(handleMenuItemAction(_:)),
            keyEquivalent: keyEquivalent
        )
        item.target = self
        item.representedObject = box
        if !keyEquivalent.isEmpty {
            item.keyEquivalentModifierMask = [.command]
        }
        return item
    }
}

@MainActor
private final class MenuActionBox {
    private let action: @MainActor () -> Void

    init(action: @escaping @MainActor () -> Void) {
        self.action = action
    }

    func perform() {
        action()
    }
}
