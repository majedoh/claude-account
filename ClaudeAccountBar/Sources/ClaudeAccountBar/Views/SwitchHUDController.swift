import AppKit
import SwiftUI

private struct SwitchHUDContentView: View {
    let message: String
    let subtitle: String?

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(.green)

            VStack(alignment: .leading, spacing: 2) {
                Text(message)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .fixedSize()
    }
}

/// Displays a lightweight, non-activating translucent floating HUD banner
/// when switching active Claude Code profiles.
@MainActor
public final class SwitchHUDController {
    public static let shared = SwitchHUDController()

    private var panel: NSPanel?
    private var visualEffectView: NSVisualEffectView?
    private var hostingView: NSHostingView<SwitchHUDContentView>?
    private var dismissTask: Task<Void, Never>?
    private var showGeneration: UInt64 = 0

    private init() {}

    public func show(
        message: String,
        subtitle: String? = "Applies to newly opened Claude sessions",
        screen: NSScreen? = nil
    ) {
        guard let resolvedScreen = targetScreen(preferred: screen) else { return }

        showGeneration &+= 1
        let currentGeneration = showGeneration
        dismissTask?.cancel()

        let hudView = SwitchHUDContentView(message: message, subtitle: subtitle)
        let (panel, hostingView) = ensurePanel(initialView: hudView)
        hostingView.rootView = hudView
        hostingView.layoutSubtreeIfNeeded()

        let targetSize = hostingView.fittingSize
        let visibleFrame = resolvedScreen.visibleFrame
        let originX = floor(visibleFrame.midX - targetSize.width / 2.0)
        let originY = floor(visibleFrame.maxY - targetSize.height - 24.0)
        let frame = NSRect(origin: NSPoint(x: originX, y: originY), size: targetSize)

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        panel.setFrame(frame, display: true)
        if reduceMotion {
            panel.alphaValue = 1.0
            panel.orderFrontRegardless()
        } else {
            panel.alphaValue = 0.0
            panel.orderFrontRegardless()

            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.14
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1.0
            }
        }

        dismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1.6))
            guard !Task.isCancelled, let self, self.showGeneration == currentGeneration else {
                return
            }
            self.fadeOut(expectedGeneration: currentGeneration)
        }
    }

    public func hideImmediately() {
        showGeneration &+= 1
        dismissTask?.cancel()
        dismissTask = nil
        panel?.orderOut(nil)
    }

    private func fadeOut(expectedGeneration: UInt64) {
        guard let panel else { return }

        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            panel.orderOut(nil)
            return
        }

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.25
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0.0
        } completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.showGeneration == expectedGeneration else { return }
                self.panel?.orderOut(nil)
            }
        }
    }

    private func ensurePanel(initialView: SwitchHUDContentView) -> (NSPanel, NSHostingView<SwitchHUDContentView>) {
        if let panel, let hostingView {
            return (panel, hostingView)
        }

        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 280, height: 56),
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none

        let effectView = NSVisualEffectView()
        effectView.material = .hudWindow
        effectView.state = .active
        effectView.blendingMode = .behindWindow
        effectView.wantsLayer = true
        effectView.layer?.cornerRadius = 14
        effectView.layer?.cornerCurve = .continuous
        effectView.layer?.masksToBounds = true
        effectView.layer?.borderWidth = 0.5
        effectView.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.35).cgColor

        let hostingView = NSHostingView(rootView: initialView)
        hostingView.translatesAutoresizingMaskIntoConstraints = false
        effectView.addSubview(hostingView)

        NSLayoutConstraint.activate([
            hostingView.leadingAnchor.constraint(equalTo: effectView.leadingAnchor),
            hostingView.trailingAnchor.constraint(equalTo: effectView.trailingAnchor),
            hostingView.topAnchor.constraint(equalTo: effectView.topAnchor),
            hostingView.bottomAnchor.constraint(equalTo: effectView.bottomAnchor)
        ])

        panel.contentView = effectView

        self.panel = panel
        self.visualEffectView = effectView
        self.hostingView = hostingView
        return (panel, hostingView)
    }

    private func targetScreen(preferred: NSScreen?) -> NSScreen? {
        if let preferred {
            return preferred
        }
        let mouseLocation = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
    }
}
