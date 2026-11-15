import AppKit
import SwiftUI

/// Interactive row representing a single `claude-account` profile in the menu bar popover.
public struct AccountRowView: View {
    public let profile: AccountProfile
    public let verification: AccountVerificationState
    public let isSwitching: Bool
    public let isKeyboardSelected: Bool
    public let onSwitch: () -> Void
    public let onSwitchAndOpenTerminal: () -> Void
    public let onVerify: () -> Void
    public let onRequestRemove: () -> Void

    @State private var isHovered = false

    public init(
        profile: AccountProfile,
        verification: AccountVerificationState,
        isSwitching: Bool,
        isKeyboardSelected: Bool = false,
        onSwitch: @escaping () -> Void,
        onSwitchAndOpenTerminal: @escaping () -> Void,
        onVerify: @escaping () -> Void,
        onRequestRemove: @escaping () -> Void
    ) {
        self.profile = profile
        self.verification = verification
        self.isSwitching = isSwitching
        self.isKeyboardSelected = isKeyboardSelected
        self.onSwitch = onSwitch
        self.onSwitchAndOpenTerminal = onSwitchAndOpenTerminal
        self.onVerify = onVerify
        self.onRequestRemove = onRequestRemove
    }

    public var body: some View {
        HStack(spacing: 10) {
            indexBadge

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(profile.name)
                        .font(.system(size: 13, weight: profile.isActive ? .semibold : .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    if profile.authKind == .unsupportedApi {
                        Text("API")
                            .font(.system(size: 9.5, weight: .semibold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(.orange.opacity(0.18), in: Capsule())
                            .foregroundStyle(.orange)
                    }
                }

                verificationLine
            }

            Spacer(minLength: 4)

            if isHovered || isKeyboardSelected {
                Button {
                    onSwitchAndOpenTerminal()
                } label: {
                    Image(systemName: "terminal")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("Switch & Open Terminal (⌥-Click)")
            }

            if profile.index >= 1 && profile.index <= 9 {
                Text("⌘\(profile.index)")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
            }

            statusTrailingIndicator
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(rowBackground)
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .onHover { hovering in
            isHovered = hovering
        }
        .onTapGesture {
            if NSEvent.modifierFlags.contains(.option) {
                onSwitchAndOpenTerminal()
            } else {
                onSwitch()
            }
        }
        .contextMenu {
            Button("Switch to Profile") {
                onSwitch()
            }
            Button("Switch & Open Terminal") {
                onSwitchAndOpenTerminal()
            }
            Button("Verify Auth Status") {
                onVerify()
            }
            Divider()
            Button("Remove Profile…", role: .destructive) {
                onRequestRemove()
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityLabelText)
    }

    private var indexBadge: some View {
        Text("\(profile.index)")
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(profile.isActive ? .white : .secondary)
            .frame(width: 20, height: 20)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(profile.isActive ? Color.accentColor : Color.secondary.opacity(0.16))
            )
    }

    @ViewBuilder
    private var statusTrailingIndicator: some View {
        if isSwitching {
            ProgressView()
                .controlSize(.small)
                .frame(width: 16, height: 16)
        } else if profile.isActive {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.green)
                .frame(width: 16, height: 16)
        } else {
            Image(systemName: "circle")
                .font(.system(size: 14))
                .foregroundStyle(isHovered ? Color.secondary : Color.clear)
                .frame(width: 16, height: 16)
        }
    }

    @ViewBuilder
    private var verificationLine: some View {
        switch verification {
        case .unverified:
            EmptyView()
        case .checking:
            HStack(spacing: 4) {
                ProgressView()
                    .controlSize(.mini)
                Text("Checking auth…")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
        case .verified(let loggedIn, let email, let planTier, let orgName, _, _):
            if loggedIn {
                let summary = [email, planTier, orgName]
                    .compactMap { $0 }
                    .filter { !$0.isEmpty }
                    .joined(separator: " · ")
                HStack(spacing: 4) {
                    Image(systemName: "checkmark.shield.fill")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.green)
                    Text(summary.isEmpty ? "Logged in" : summary)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            } else {
                HStack(spacing: 4) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.orange)
                    Text("Logged out")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.orange)
                }
            }
        case .failed(let message, _):
            HStack(spacing: 4) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.red)
                Text(message)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.red)
                    .lineLimit(1)
            }
            .help(message)
        }
    }

    private var rowBackground: some View {
        let fillColor: Color
        if isKeyboardSelected {
            fillColor = Color.accentColor.opacity(0.16)
        } else if isHovered {
            fillColor = Color.primary.opacity(0.07)
        } else if profile.isActive {
            fillColor = Color.accentColor.opacity(0.08)
        } else {
            fillColor = Color.clear
        }

        return RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(fillColor)
    }

    private var accessibilityLabelText: String {
        let activeText = profile.isActive ? ", active" : ""
        return "Profile \(profile.index), \(profile.name)\(activeText)"
    }
}
