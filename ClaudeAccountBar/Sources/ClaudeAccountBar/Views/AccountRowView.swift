import AppKit
import SwiftUI

/// Interactive card representing a single Claude account (`Default (~/.claude)` or managed profile).
public struct AccountRowView: View {
    public let profile: AccountProfile
    public let verification: AccountVerificationState
    public let usage: AccountUsageSummary?
    public let isSwitching: Bool
    public let isKeyboardSelected: Bool
    public let onSwitch: () -> Void
    public let onSwitchAndOpenTerminal: () -> Void
    public let onChooseFolderAndLaunch: () -> Void
    public let onVerify: () -> Void
    public let onRevealInFinder: () -> Void
    public let onRequestRemove: () -> Void

    @State private var isHovered = false

    public init(
        profile: AccountProfile,
        verification: AccountVerificationState,
        usage: AccountUsageSummary? = nil,
        isSwitching: Bool,
        isKeyboardSelected: Bool = false,
        onSwitch: @escaping () -> Void,
        onSwitchAndOpenTerminal: @escaping () -> Void,
        onChooseFolderAndLaunch: @escaping () -> Void,
        onVerify: @escaping () -> Void,
        onRevealInFinder: @escaping () -> Void,
        onRequestRemove: @escaping () -> Void
    ) {
        self.profile = profile
        self.verification = verification
        self.usage = usage
        self.isSwitching = isSwitching
        self.isKeyboardSelected = isKeyboardSelected
        self.onSwitch = onSwitch
        self.onSwitchAndOpenTerminal = onSwitchAndOpenTerminal
        self.onChooseFolderAndLaunch = onChooseFolderAndLaunch
        self.onVerify = onVerify
        self.onRevealInFinder = onRevealInFinder
        self.onRequestRemove = onRequestRemove
    }

    public var body: some View {
        HStack(spacing: 10) {
            Button {
                if NSEvent.modifierFlags.contains(.option) {
                    onSwitchAndOpenTerminal()
                } else {
                    onSwitch()
                }
            } label: {
                HStack(spacing: 10) {
                    if profile.isActive {
                        Capsule()
                            .fill(Color.accentColor)
                            .frame(width: 3, height: 34)
                    }

                    avatarSquircle

                    VStack(alignment: .leading, spacing: 4) {
                        topIdentityLine
                        bottomStatusLine
                    }

                    Spacer(minLength: 4)
                }
                .padding(.vertical, 10)
                .padding(.leading, profile.isActive ? 8 : 11)
                .frame(maxWidth: .infinity, minHeight: 68, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(accessibilityLabelText)

            trailingActionStack
                .padding(.trailing, 10)
        }
        .background(cardBackground)
        .overlay(cardBorder)
        .onHover { hovering in
            isHovered = hovering
        }
        .help(cardTooltipText)
        .contextMenu {
            Button("Switch to \(profile.displayTitle)") {
                onSwitch()
            }
            Button("Switch & Open") {
                onSwitchAndOpenTerminal()
            }
            Button("Switch & Open in Folder…") {
                onChooseFolderAndLaunch()
            }
            Divider()
            Button("Refresh Identity & Usage") {
                onVerify()
            }
            Button("Reveal Folder in Finder") {
                onRevealInFinder()
            }
            if !profile.isSystemDefault {
                Divider()
                Button("Remove Profile…", role: .destructive) {
                    onRequestRemove()
                }
            }
        }
    }

    // MARK: - Left Avatar

    private var avatarSquircle: some View {
        ZStack(alignment: .bottomTrailing) {
            Group {
                if profile.isSystemDefault {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color(red: 0.34, green: 0.36, blue: 0.96),
                                    Color(red: 0.16, green: 0.56, blue: 0.98)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .overlay {
                            Image(systemName: "sparkles")
                                .font(.system(size: 15.5, weight: .semibold))
                                .foregroundStyle(.white)
                        }
                } else {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color(red: 0.14, green: 0.55, blue: 0.56),
                                    Color(red: 0.21, green: 0.37, blue: 0.49)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .overlay {
                            Text("\(profile.index)")
                                .font(.system(size: 15, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(.white)
                        }
                }
            }
            .frame(width: 36, height: 36)

            Circle()
                .fill(avatarStatusDotColor)
                .frame(width: 9, height: 9)
                .overlay(
                    Circle()
                        .stroke(Color(nsColor: .windowBackgroundColor), lineWidth: 1.75)
                )
                .offset(x: 2, y: 2)
        }
        .frame(width: 36, height: 36)
    }

    // MARK: - Center Identity & Usage Stack

    private var topIdentityLine: some View {
        HStack(spacing: 5) {
            Text(primaryDisplayLabel)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.middle)

            if let planBadgeText {
                Text(planBadgeText.uppercased())
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 5.5)
                    .padding(.vertical, 2)
                    .background(Color.accentColor.opacity(0.14), in: Capsule())
                    .fixedSize(horizontal: true, vertical: false)
            }

            if profile.authKind == .unsupportedApi {
                Text("API")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(.orange.opacity(0.16), in: Capsule())
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
    }

    private var bottomStatusLine: some View {
        HStack(spacing: 6) {
            Text(profile.isSystemDefault ? "Default · ~/.claude" : profile.name)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.horizontal, 5.5)
                .padding(.vertical, 1.5)
                .background(Color.primary.opacity(0.065), in: Capsule())

            usageOrAuthDetail
        }
    }

    @ViewBuilder
    private var usageOrAuthDetail: some View {
        if case .verified(let loggedIn, _, _, _, _, _) = verification, !loggedIn {
            HStack(spacing: 4) {
                Circle()
                    .fill(Color.orange)
                    .frame(width: 6, height: 6)
                Text("Logged out")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.orange)
                    .lineLimit(1)
            }
        } else if case .failed(let message, _) = verification, verifiedEmail == nil {
            HStack(spacing: 4) {
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.red)
                Text("Auth check failed")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.red)
                    .lineLimit(1)
            }
            .help(message)
        } else if let usage {
            if usage.turns5h == 0 {
                HStack(spacing: 4) {
                    Circle()
                        .fill(Color.green)
                        .frame(width: 6, height: 6)
                    Text(usage.compact5hSummary)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Color.green)
                        .lineLimit(1)
                }
                .layoutPriority(1)
            } else {
                HStack(spacing: 5) {
                    usageGaugeBar(for: usage)
                    Text(usage.compact5hSummary)
                        .font(.system(size: 10.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .layoutPriority(1)
            }
        } else if case .checking = verification {
            HStack(spacing: 4) {
                ProgressView()
                    .controlSize(.mini)
                Text("Checking…")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
        } else {
            Text("Scanning usage…")
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
    }

    private func usageGaugeBar(for summary: AccountUsageSummary) -> some View {
        let clamped = min(1.0, max(0.0, summary.loadFraction))
        let fillWidth = max(5.0, 44.0 * clamped)
        return ZStack(alignment: .leading) {
            Capsule()
                .fill(Color.primary.opacity(0.11))
                .frame(width: 44, height: 5)
            Capsule()
                .fill(usageTintColor(for: summary))
                .frame(width: fillWidth, height: 5)
        }
        .frame(width: 44, height: 5)
    }

    // MARK: - Right Trailing Stack

    private var trailingActionStack: some View {
        VStack(alignment: .trailing, spacing: 5) {
            trailingTopBadge
                .frame(height: 15)

            openCTAButton
        }
    }

    @ViewBuilder
    private var trailingTopBadge: some View {
        if isSwitching {
            ProgressView()
                .controlSize(.mini)
        } else if profile.isActive {
            HStack(spacing: 3.5) {
                Circle()
                    .fill(Color.green)
                    .frame(width: 5.5, height: 5.5)
                Text("ACTIVE")
                    .font(.system(size: 8.5, weight: .bold, design: .rounded))
                    .tracking(0.4)
            }
            .foregroundStyle(.green)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.green.opacity(0.14), in: Capsule())
        } else if profile.index >= 1 && profile.index <= 9 {
            Text("⌘\(profile.index)")
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
        } else {
            EmptyView()
        }
    }

    @ViewBuilder
    private var openCTAButton: some View {
        let label = HStack(spacing: 4) {
            Image(systemName: "play.fill")
                .font(.system(size: 9, weight: .semibold))
            Text("Open")
                .font(.system(size: 11.5, weight: .semibold))
        }
        .frame(minHeight: 22)

        if profile.isActive || isHovered || isKeyboardSelected {
            Button {
                onSwitchAndOpenTerminal()
            } label: {
                label
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .frame(minHeight: 30)
            .help("Switch & Open Claude Code in selected folder (⌥-Click)")
            .accessibilityLabel("Open Claude Code for \(profile.displayTitle)")
        } else {
            Button {
                onSwitchAndOpenTerminal()
            } label: {
                label
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .frame(minHeight: 30)
            .help("Switch & Open Claude Code in selected folder (⌥-Click)")
            .accessibilityLabel("Open Claude Code for \(profile.displayTitle)")
        }
    }

    // MARK: - Computed Helpers

    private var verifiedEmail: String? {
        if case .verified(_, let email, _, _, _, _) = verification,
           let email,
           !email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return email
        }
        return nil
    }

    private var planBadgeText: String? {
        if case .verified(let loggedIn, _, let planTier, _, _, _) = verification, loggedIn {
            return CachedProfileIdentity.formatPlanTier(planTier)
        }
        return nil
    }

    private var primaryDisplayLabel: String {
        verifiedEmail ?? profile.displayTitle
    }

    private var avatarStatusDotColor: Color {
        switch verification {
        case .verified(let loggedIn, _, _, _, _, _):
            return loggedIn ? .green : .orange
        case .failed:
            return .red
        case .checking:
            return .secondary
        case .unverified:
            return profile.isActive ? .green : .gray.opacity(0.6)
        }
    }

    private func usageTintColor(for summary: AccountUsageSummary) -> Color {
        switch summary.loadLevel {
        case .fresh, .light:
            return .green
        case .moderate:
            return .blue
        case .heavy:
            return .orange
        }
    }

    private var cardBackground: some View {
        let fillColor: Color
        if profile.isActive {
            fillColor = Color.accentColor.opacity(isHovered ? 0.14 : 0.11)
        } else if isKeyboardSelected {
            fillColor = Color.accentColor.opacity(0.08)
        } else if isHovered {
            fillColor = Color.primary.opacity(0.08)
        } else {
            fillColor = Color.primary.opacity(0.045)
        }

        return RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(fillColor)
    }

    private var cardBorder: some View {
        let strokeColor: Color
        let lineWidth: CGFloat

        if profile.isActive {
            strokeColor = Color.accentColor.opacity(0.65)
            lineWidth = 1.5
        } else if isKeyboardSelected {
            strokeColor = Color.accentColor.opacity(0.45)
            lineWidth = 1.1
        } else if isHovered {
            strokeColor = Color.primary.opacity(0.16)
            lineWidth = 0.75
        } else {
            strokeColor = Color.primary.opacity(0.09)
            lineWidth = 0.75
        }

        return RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(strokeColor, lineWidth: lineWidth)
    }

    private var cardTooltipText: String {
        var headerParts: [String] = [profile.displayTitle]
        if let email = verifiedEmail {
            headerParts.append(email)
        }
        if let plan = planBadgeText {
            headerParts.append(plan)
        }
        let header = headerParts.joined(separator: " · ")

        if let usage {
            return "\(header)\n\n\(usage.detailedTooltip())"
        }
        return "\(header)\nClick to switch • ⌥-Click or ▶ Open to launch Claude Code"
    }

    private var accessibilityLabelText: String {
        let activeText = profile.isActive ? ", active" : ""
        let identity = verifiedEmail.map { ", \($0)" } ?? ""
        return "Account \(profile.index), \(profile.displayTitle)\(identity)\(activeText)"
    }
}
