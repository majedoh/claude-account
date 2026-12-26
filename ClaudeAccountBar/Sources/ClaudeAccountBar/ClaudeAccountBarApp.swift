import AppKit
import Foundation

@main
public enum ClaudeAccountBarEntryPoint {
    @MainActor
    public static func main() {
        let arguments = CommandLine.arguments
        if arguments.contains("--version") {
            print("ClaudeAccountBar 1.5.0")
            exit(0)
        }

        let isSelfTestExit = arguments.contains("--self-test-exit")
        let isLaunchedAtLogin = arguments.contains("--launched-at-login")

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)

        let delegate = ClaudeAccountBarAppDelegate(
            isSelfTestExit: isSelfTestExit,
            isLaunchedAtLogin: isLaunchedAtLogin
        )
        app.delegate = delegate

        withExtendedLifetime(delegate) {
            app.run()
        }
    }
}

@MainActor
public final class ClaudeAccountBarAppDelegate: NSObject, NSApplicationDelegate {
    private let isSelfTestExit: Bool
    private let isLaunchedAtLogin: Bool

    private var settings: AppSettings?
    private var viewModel: AppViewModel?
    private var statusBarController: StatusBarController?
    private var settingsWindowController: SettingsWindowController?
    private var addAccountWindowController: AddAccountWindowController?
    private var removeProfileWindowController: RemoveProfileWindowController?

    public init(isSelfTestExit: Bool, isLaunchedAtLogin: Bool) {
        self.isSelfTestExit = isSelfTestExit
        self.isLaunchedAtLogin = isLaunchedAtLogin
        super.init()
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        installMinimalResponderMainMenu()

        let settings = AppSettings()
        let viewModel = AppViewModel(settings: settings)
        let statusBarController = StatusBarController(viewModel: viewModel, settings: settings)
        let settingsWindowController = SettingsWindowController(viewModel: viewModel, settings: settings)
        let addAccountWindowController = AddAccountWindowController(viewModel: viewModel, settings: settings)
        let removeProfileWindowController = RemoveProfileWindowController(viewModel: viewModel)

        viewModel.onRequestClosePopover = { [weak statusBarController] in
            statusBarController?.closePopover()
        }
        viewModel.onRequestShowPopover = { [weak statusBarController] in
            statusBarController?.showPopover()
        }
        viewModel.activeScreenProvider = { [weak statusBarController] in
            statusBarController?.currentScreen
        }
        viewModel.onRequestOpenSettings = { [weak settingsWindowController, weak statusBarController] in
            settingsWindowController?.show(activeScreen: statusBarController?.currentScreen)
        }
        viewModel.onRequestOpenSettingsSection = { [weak settingsWindowController, weak statusBarController] section in
            settingsWindowController?.show(section: section, activeScreen: statusBarController?.currentScreen)
        }
        viewModel.onRequestOpenAddAccount = { [weak addAccountWindowController, weak statusBarController] in
            addAccountWindowController?.show(activeScreen: statusBarController?.currentScreen)
        }
        viewModel.onRequestOpenRemoveProfile = { [weak removeProfileWindowController, weak statusBarController] profile in
            removeProfileWindowController?.show(profile: profile, activeScreen: statusBarController?.currentScreen)
        }

        self.settings = settings
        self.viewModel = viewModel
        self.statusBarController = statusBarController
        self.settingsWindowController = settingsWindowController
        self.addAccountWindowController = addAccountWindowController
        self.removeProfileWindowController = removeProfileWindowController

        viewModel.start()

        if isSelfTestExit {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                NSApp.terminate(nil)
            }
            return
        }

        if !isLaunchedAtLogin {
            DispatchQueue.main.async { [weak self] in
                self?.openPrimaryInterfaceForCurrentMode()
            }
        }
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !isSelfTestExit {
            openPrimaryInterfaceForCurrentMode()
        }
        return true
    }

    public func applicationWillTerminate(_ notification: Notification) {
        statusBarController?.invalidate()
    }

    private func openPrimaryInterfaceForCurrentMode() {
        if settings?.menuBarStyleMode == .menu {
            settingsWindowController?.show(activeScreen: statusBarController?.currentScreen)
        } else {
            statusBarController?.showPopover()
        }
    }

    @objc
    private func openPreferencesFromMainMenu(_ sender: Any?) {
        settingsWindowController?.show(activeScreen: statusBarController?.currentScreen)
    }

    private func installMinimalResponderMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appSubmenu = NSMenu()
        let preferencesItem = NSMenuItem(
            title: "Preferences…",
            action: #selector(openPreferencesFromMainMenu(_:)),
            keyEquivalent: ","
        )
        preferencesItem.target = self
        appSubmenu.addItem(preferencesItem)
        appSubmenu.addItem(.separator())
        appSubmenu.addItem(
            NSMenuItem(
                title: "Quit ClaudeAccountBar",
                action: #selector(NSApplication.terminate(_:)),
                keyEquivalent: "q"
            )
        )
        appMenuItem.submenu = appSubmenu
        mainMenu.addItem(appMenuItem)

        let editMenuItem = NSMenuItem()
        let editSubmenu = NSMenu(title: "Edit")
        editSubmenu.addItem(NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        editSubmenu.addItem(NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        editSubmenu.addItem(NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        editSubmenu.addItem(NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editMenuItem.submenu = editSubmenu
        mainMenu.addItem(editMenuItem)

        let windowMenuItem = NSMenuItem()
        let windowSubmenu = NSMenu(title: "Window")
        windowSubmenu.addItem(NSMenuItem(title: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        windowMenuItem.submenu = windowSubmenu
        mainMenu.addItem(windowMenuItem)

        NSApp.mainMenu = mainMenu
    }
}
