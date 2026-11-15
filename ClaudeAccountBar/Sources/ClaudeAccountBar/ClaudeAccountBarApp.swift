import AppKit
import Foundation
import SwiftUI

@main
public enum ClaudeAccountBarEntryPoint {
    @MainActor
    public static func main() {
        let arguments = CommandLine.arguments
        if arguments.contains("--version") {
            print("ClaudeAccountBar 1.0.0")
            exit(0)
        }

        if arguments.contains("--self-test-exit") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                exit(0)
            }
        }

        ClaudeAccountBarApp.main()
    }
}

@MainActor
struct ClaudeAccountBarApp: App {
    @State private var settings: AppSettings
    @State private var viewModel: AppViewModel

    init() {
        let settings = AppSettings()
        let viewModel = AppViewModel(settings: settings)
        _settings = State(initialValue: settings)
        _viewModel = State(initialValue: viewModel)

        Task { @MainActor in
            if Bundle.main.bundleURL.pathExtension != "app" {
                NSApplication.shared.setActivationPolicy(.accessory)
            }
            viewModel.start()
        }
    }

    var body: some Scene {
        MenuBarExtra(
            isInserted: Binding(
                get: { settings.menuBarStyleMode == .window },
                set: { isWindow in
                    settings.menuBarStyleMode = isWindow ? .window : .menu
                }
            )
        ) {
            MenuPopoverView(viewModel: viewModel, settings: settings)
        } label: {
            MenuBarStatusLabel(
                snapshot: viewModel.snapshot,
                badgeMode: settings.badgeMode
            )
        }
        .menuBarExtraStyle(.window)

        MenuBarExtra(
            isInserted: Binding(
                get: { settings.menuBarStyleMode == .menu },
                set: { isMenu in
                    settings.menuBarStyleMode = isMenu ? .menu : .window
                }
            )
        ) {
            MenuBarClassicMenuContent(viewModel: viewModel, settings: settings)
        } label: {
            MenuBarStatusLabel(
                snapshot: viewModel.snapshot,
                badgeMode: settings.badgeMode
            )
        }
        .menuBarExtraStyle(.menu)

        Settings {
            SettingsView(viewModel: viewModel, settings: settings)
        }
    }
}

private struct MenuBarStatusLabel: View {
    let snapshot: AccountSnapshot
    let badgeMode: MenuBarBadgeMode

    var body: some View {
        switch badgeMode {
        case .profileName:
            Label(snapshot.activeProfile?.name ?? "None", systemImage: "terminal.fill")
                .labelStyle(.titleAndIcon)
        case .numberOnly:
            Label(
                snapshot.activeProfile.map { "\($0.index)" } ?? "–",
                systemImage: "terminal.fill"
            )
            .labelStyle(.titleAndIcon)
        case .iconOnly:
            Label("ClaudeAccountBar", systemImage: "terminal.fill")
                .labelStyle(.iconOnly)
        }
    }
}
