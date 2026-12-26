import AppKit
import SwiftUI

// MARK: - Shared Profile Visual Helpers

extension ProfileAccentPreset {
    var gradientColors: [Color] {
        switch self {
        case .blue:
            return [Color(red: 0.25, green: 0.47, blue: 0.96), Color(red: 0.14, green: 0.62, blue: 0.98)]
        case .indigo:
            return [Color(red: 0.36, green: 0.34, blue: 0.92), Color(red: 0.49, green: 0.28, blue: 0.88)]
        case .purple:
            return [Color(red: 0.56, green: 0.30, blue: 0.90), Color(red: 0.72, green: 0.31, blue: 0.85)]
        case .emerald:
            return [Color(red: 0.12, green: 0.66, blue: 0.44), Color(red: 0.08, green: 0.52, blue: 0.36)]
        case .teal:
            return [Color(red: 0.12, green: 0.58, blue: 0.62), Color(red: 0.18, green: 0.42, blue: 0.58)]
        case .amber:
            return [Color(red: 0.94, green: 0.56, blue: 0.14), Color(red: 0.84, green: 0.38, blue: 0.10)]
        case .rose:
            return [Color(red: 0.90, green: 0.28, blue: 0.46), Color(red: 0.74, green: 0.20, blue: 0.42)]
        }
    }

    var tintColor: Color {
        switch self {
        case .blue:
            return .blue
        case .indigo:
            return .indigo
        case .purple:
            return .purple
        case .emerald:
            return Color(red: 0.10, green: 0.62, blue: 0.42)
        case .teal:
            return .teal
        case .amber:
            return .orange
        case .rose:
            return .pink
        }
    }
}

struct ProfileAvatarView: View {
    let profile: AccountProfile
    let accentPreset: ProfileAccentPreset?
    let customIconSymbol: String?
    var size: CGFloat = 36
    var statusDotColor: Color? = nil

    private var resolvedGradientColors: [Color] {
        if let accentPreset {
            return accentPreset.gradientColors
        }
        if profile.isSystemDefault {
            return [
                Color(red: 0.34, green: 0.36, blue: 0.96),
                Color(red: 0.16, green: 0.56, blue: 0.98)
            ]
        }
        return [
            Color(red: 0.14, green: 0.55, blue: 0.56),
            Color(red: 0.21, green: 0.37, blue: 0.49)
        ]
    }

    private var trimmedCustomSymbol: String? {
        let trimmed = customIconSymbol?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    var body: some View {
        let cornerRadius = max(7, size * 0.27)
        let iconSize = max(12, size * 0.43)
        let dotSize = max(7.5, size * 0.25)

        ZStack(alignment: .bottomTrailing) {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: resolvedGradientColors,
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay {
                    if let symbol = trimmedCustomSymbol {
                        Image(systemName: symbol)
                            .font(.system(size: iconSize, weight: .semibold))
                            .foregroundStyle(.white)
                    } else if profile.isSystemDefault {
                        Image(systemName: "sparkles")
                            .font(.system(size: iconSize, weight: .semibold))
                            .foregroundStyle(.white)
                    } else {
                        Text("\(profile.index)")
                            .font(.system(size: iconSize, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                    }
                }
                .frame(width: size, height: size)

            if let statusDotColor {
                Circle()
                    .fill(statusDotColor)
                    .frame(width: dotSize, height: dotSize)
                    .overlay(
                        Circle()
                            .stroke(Color(nsColor: .windowBackgroundColor), lineWidth: 1.75)
                    )
                    .offset(x: 2, y: 2)
            }
        }
        .frame(width: size, height: size)
    }
}

// MARK: - AccountRowView

/// Interactive card representing a single Claude account (`Default (~/.claude)` or managed profile).
public struct AccountRowView: View {
    public let profile: AccountProfile
    public let verification: AccountVerificationState
    public let usage: AccountUsageSummary?
    public let availability: ProfileAvailabilityState
    public let referenceDate: Date
    public let isSwitching: Bool
    public let isKeyboardSelected: Bool
    public let hasOverride: Bool
    public let hasDiagnosticAlert: Bool
    public let pinnedFolders: [String]
    public let override: ProfileLaunchOverride?
    public let usageDisplayMode: UsageDisplayMode
    public let cardDensity: PopoverCardDensity
    public let presets: [LaunchPreset]
    public let workspaceRules: [String: WorkspaceRule]
    public let onSwitch: () -> Void
    public let onSwitchAndOpenTerminal: () -> Void
    public let onChooseFolderAndLaunch: () -> Void
    public let onVerify: () -> Void
    public let onRevealInFinder: () -> Void
    public let onRequestRemove: () -> Void
    public let onOpenNewSession: (() -> Void)?
    public let onContinueLast: (() -> Void)?
    public let onOpenResumePicker: (() -> Void)?
    public let onOpenSafeMode: (() -> Void)?
    public let onOpenInPinnedFolder: ((String) -> Void)?
    public let onResumeRecentSession: ((RecentClaudeSession) -> Void)?
    public let onOpenWithPreset: ((LaunchPreset) -> Void)?
    public let onOpenInDesktop: (() -> Void)?
    public let onConfigureInPreferences: (() -> Void)?
    public let onSwitchToNextAvailable: (() -> Void)?
    public let onMarkCooldown: ((String) -> Void)?
    public let onClearCooldown: (() -> Void)?

    @State private var isHovered = false
    @State private var isOpenHovered = false
    @State private var isChevronHovered = false
    @State private var isBreadcrumbHovered = false

    public init(
        profile: AccountProfile,
        verification: AccountVerificationState,
        usage: AccountUsageSummary? = nil,
        availability: ProfileAvailabilityState? = nil,
        referenceDate: Date = Date(),
        isSwitching: Bool,
        isKeyboardSelected: Bool = false,
        hasOverride: Bool = false,
        hasDiagnosticAlert: Bool = false,
        pinnedFolders: [String] = [],
        override: ProfileLaunchOverride? = nil,
        usageDisplayMode: UsageDisplayMode = .activityAndWorkspace,
        cardDensity: PopoverCardDensity = .comfortable,
        presets: [LaunchPreset] = LaunchPreset.builtInPresets,
        workspaceRules: [String: WorkspaceRule] = [:],
        onSwitch: @escaping () -> Void,
        onSwitchAndOpenTerminal: @escaping () -> Void,
        onChooseFolderAndLaunch: @escaping () -> Void,
        onVerify: @escaping () -> Void,
        onRevealInFinder: @escaping () -> Void,
        onRequestRemove: @escaping () -> Void,
        onOpenNewSession: (() -> Void)? = nil,
        onContinueLast: (() -> Void)? = nil,
        onOpenResumePicker: (() -> Void)? = nil,
        onOpenSafeMode: (() -> Void)? = nil,
        onOpenInPinnedFolder: ((String) -> Void)? = nil,
        onResumeRecentSession: ((RecentClaudeSession) -> Void)? = nil,
        onOpenWithPreset: ((LaunchPreset) -> Void)? = nil,
        onOpenInDesktop: (() -> Void)? = nil,
        onConfigureInPreferences: (() -> Void)? = nil,
        onSwitchToNextAvailable: (() -> Void)? = nil,
        onMarkCooldown: ((String) -> Void)? = nil,
        onClearCooldown: (() -> Void)? = nil
    ) {
        self.profile = profile
        self.verification = verification
        self.usage = usage
        self.referenceDate = referenceDate
        self.availability = availability ?? profile.availabilityState(
            verification: verification,
            usage: usage,
            treatExhaustedWindowAsCooldown: usageDisplayMode == .rolling5hWindow,
            now: referenceDate
        )
        self.isSwitching = isSwitching
        self.isKeyboardSelected = isKeyboardSelected
        self.hasOverride = hasOverride
        self.hasDiagnosticAlert = hasDiagnosticAlert
        self.pinnedFolders = pinnedFolders
        self.override = override
        self.usageDisplayMode = usageDisplayMode
        self.cardDensity = cardDensity
        self.presets = presets
        self.workspaceRules = workspaceRules
        self.onSwitch = onSwitch
        self.onSwitchAndOpenTerminal = onSwitchAndOpenTerminal
        self.onChooseFolderAndLaunch = onChooseFolderAndLaunch
        self.onVerify = onVerify
        self.onRevealInFinder = onRevealInFinder
        self.onRequestRemove = onRequestRemove
        self.onOpenNewSession = onOpenNewSession
        self.onContinueLast = onContinueLast
        self.onOpenResumePicker = onOpenResumePicker
        self.onOpenSafeMode = onOpenSafeMode
        self.onOpenInPinnedFolder = onOpenInPinnedFolder
        self.onResumeRecentSession = onResumeRecentSession
        self.onOpenWithPreset = onOpenWithPreset
        self.onOpenInDesktop = onOpenInDesktop
        self.onConfigureInPreferences = onConfigureInPreferences
        self.onSwitchToNextAvailable = onSwitchToNextAvailable
        self.onMarkCooldown = onMarkCooldown
        self.onClearCooldown = onClearCooldown
    }

    private var isCompact: Bool {
        cardDensity == .compact
    }

    private var avatarSize: CGFloat {
        isCompact ? 30 : 36
    }

    private var activeTintColor: Color {
        override?.accentPreset?.tintColor ?? Color.accentColor
    }

    private var customAlias: String? {
        let trimmed = override?.customDisplayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    private var hasLaunchOverrides: Bool {
        guard let override else { return hasOverride }
        let dir = override.workingDirectoryPath?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return !dir.isEmpty
            || override.remoteControlMode != nil
            || override.modelChoice != nil
            || override.effortLevel != nil
            || override.permissionMode != nil
            || override.defaultPresetID != nil
    }

    public var body: some View {
        HStack(spacing: 8) {
            if profile.isActive {
                Capsule()
                    .fill(availability.isCooldown ? Color.orange : activeTintColor)
                    .frame(width: 3, height: isCompact ? 28 : 36)
                    .padding(.leading, 8)
            }

            VStack(alignment: .leading, spacing: isCompact ? 3 : 5) {
                Button {
                    if NSEvent.modifierFlags.contains(.option) {
                        onSwitchAndOpenTerminal()
                    } else {
                        onSwitch()
                    }
                } label: {
                    HStack(spacing: isCompact ? 8.5 : 10) {
                        ProfileAvatarView(
                            profile: profile,
                            accentPreset: override?.accentPreset,
                            customIconSymbol: override?.customIconSymbol,
                            size: avatarSize,
                            statusDotColor: avatarStatusDotColor
                        )

                        VStack(alignment: .leading, spacing: isCompact ? 2 : 3.5) {
                            topIdentityLine
                            bottomStatusLine
                        }

                        Spacer(minLength: 4)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(accessibilityLabelText)

                if usageDisplayMode != .minimalIdentity,
                   let latestSession = usage?.latestSession {
                    latestSessionResumePill(latestSession)
                        .padding(.leading, avatarSize + (isCompact ? 8.5 : 10))
                }
            }
            .padding(.vertical, isCompact ? 6.5 : 9.5)
            .padding(.leading, profile.isActive ? 2 : 11)
            .frame(maxWidth: .infinity, minHeight: isCompact ? 50 : 66, alignment: .leading)

            trailingActionStack
                .padding(.trailing, 10)
        }
        .background(cardBackground)
        .overlay(cardBorder)
        .shadow(
            color: profile.isActive ? activeTintColor.opacity(0.14) : Color.clear,
            radius: profile.isActive ? 6 : 0,
            x: 0,
            y: 2
        )
        .onHover { hovering in
            isHovered = hovering
        }
        .help(cardTooltipText)
        .contextMenu {
            accountContextMenuItems
        }
    }

    // MARK: - Center Identity & Telemetry Stack

    private var topIdentityLine: some View {
        HStack(spacing: 5) {
            Text(primaryDisplayLabel)
                .font(.system(size: isCompact ? 12.5 : 13, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.middle)

            if customAlias != nil {
                Text(profile.isSystemDefault ? "Default" : profile.name)
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(Color.primary.opacity(0.065), in: Capsule())
                    .fixedSize(horizontal: true, vertical: false)
            }

            if let planBadgeText {
                Text(planBadgeText.uppercased())
                    .font(.system(size: 8.5, weight: .bold, design: .rounded))
                    .foregroundStyle(activeTintColor)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(activeTintColor.opacity(0.14), in: Capsule())
                    .fixedSize(horizontal: true, vertical: false)
            }

            if hasLaunchOverrides {
                Text("Custom")
                    .font(.system(size: 8.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(.indigo)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(Color.indigo.opacity(0.14), in: Capsule())
                    .fixedSize(horizontal: true, vertical: false)
            }

            if hasDiagnosticAlert {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
                    .help("Auto-update alert detected in this profile's local directory")
            }

            if profile.authKind == .unsupportedApi {
                Text("API")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(.orange.opacity(0.16), in: Capsule())
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
    }

    @ViewBuilder
    private var bottomStatusLine: some View {
        if case .verified(let loggedIn, _, _, _, _, _) = verification, !loggedIn {
            HStack(spacing: 5) {
                rawSlugPillIfNeeded
                HStack(spacing: 4) {
                    Circle()
                        .fill(Color.orange)
                        .frame(width: 6, height: 6)
                    Text("Logged out")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                }
            }
        } else if case .failed(let message, _) = verification, verifiedEmail == nil {
            HStack(spacing: 5) {
                rawSlugPillIfNeeded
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
            }
        } else if usageDisplayMode == .minimalIdentity {
            HStack(spacing: 5) {
                if let email = verifiedEmail, customAlias != nil {
                    Text(email)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                } else if customAlias == nil {
                    Text(profile.isSystemDefault ? "Default · ~/.claude" : profile.name)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                } else {
                    Text(profile.isSystemDefault ? "~/.claude" : "Managed profile")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
        } else if let usage {
            if usageDisplayMode == .rolling5hWindow {
                HStack(spacing: 5) {
                    rawSlugPillIfNeeded
                    rolling5hUsageDetail(for: usage)
                }
            } else {
                activityTelemetryDetail(for: usage)
            }
        } else if case .checking = verification {
            HStack(spacing: 5) {
                rawSlugPillIfNeeded
                HStack(spacing: 4) {
                    ProgressView()
                        .controlSize(.mini)
                    Text("Checking…")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
            }
        } else {
            HStack(spacing: 5) {
                rawSlugPillIfNeeded
                Text("Scanning activity…")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
    }

    @ViewBuilder
    private var rawSlugPillIfNeeded: some View {
        if customAlias == nil {
            Text(profile.isSystemDefault ? "Default" : profile.name)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .background(Color.primary.opacity(0.065), in: Capsule())
        }
    }

    @ViewBuilder
    private func activityTelemetryDetail(for summary: AccountUsageSummary) -> some View {
        let primaryText = summary.primarySummaryText(for: usageDisplayMode, now: referenceDate)
        let secondaryText = summary.secondarySummaryText(for: usageDisplayMode, now: referenceDate)
        let isIdleReady = summary.turns24h == 0 && summary.tokens7d == 0

        HStack(spacing: 5) {
            if customAlias == nil && verifiedEmail != nil {
                Text(profile.isSystemDefault ? "Default" : profile.name)
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.horizontal, 4.5)
                    .padding(.vertical, 1.5)
                    .background(Color.primary.opacity(0.06), in: Capsule())
            }

            if let primaryText {
                HStack(spacing: 4) {
                    if isIdleReady {
                        Circle()
                            .fill(Color.green)
                            .frame(width: 5.5, height: 5.5)
                    }
                    Text(primaryText)
                        .font(.system(size: 10.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(isIdleReady ? Color.green : .secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .layoutPriority(1)
            }

            if let secondaryText, !secondaryText.isEmpty {
                Text(secondaryText)
                    .font(.system(size: 9, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(Color.primary.opacity(0.06), in: Capsule())
            }
        }
    }

    @ViewBuilder
    private func rolling5hUsageDetail(for usage: AccountUsageSummary) -> some View {
        if usage.turns5h == 0 {
            HStack(spacing: 4) {
                Circle()
                    .fill(Color.green)
                    .frame(width: 6, height: 6)
                Text(usage.primarySummaryText(for: .rolling5hWindow) ?? usage.compact5hSummary)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Color.green)
                    .lineLimit(1)
            }
            .layoutPriority(1)
        } else {
            HStack(spacing: 5) {
                usageGaugeBar(for: usage)
                Text(rolling5hRowText(for: usage))
                    .font(.system(size: 10.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .layoutPriority(1)
        }
    }

    private func rolling5hRowText(for summary: AccountUsageSummary) -> String {
        let unit = summary.turns5h == 1 ? "turn" : "turns"
        let tokensText = AccountUsageSummary.formatCompactCount(summary.tokens5h)
        if let countdown = summary.secondarySummaryText(for: .rolling5hWindow, now: referenceDate) {
            let compactCountdown = countdown.replacingOccurrences(of: "resets in ", with: "")
            return "\(summary.turns5h) \(unit) · \(tokensText) tok · \(compactCountdown)"
        }
        return summary.compact5hSummary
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

    // MARK: - Clickable Last Active Workspace & Branch Pill

    private func latestSessionResumePill(_ session: RecentClaudeSession) -> some View {
        Button {
            if let onResumeRecentSession {
                onResumeRecentSession(session)
            } else {
                onSwitchAndOpenTerminal()
            }
        } label: {
            HStack(spacing: 4.5) {
                Image(systemName: "folder.fill")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(isBreadcrumbHovered ? activeTintColor : .secondary)

                Text(session.compactBreadcrumb(now: referenceDate))
                    .font(.system(size: isCompact ? 9.5 : 10, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(isBreadcrumbHovered ? .primary : .secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Image(systemName: "arrow.uturn.forward")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(isBreadcrumbHovered ? activeTintColor : .secondary.opacity(0.75))
            }
            .padding(.horizontal, 6.5)
            .padding(.vertical, isCompact ? 2 : 3)
            .background(
                Capsule()
                    .fill(isBreadcrumbHovered ? activeTintColor.opacity(0.13) : Color.primary.opacity(0.05))
            )
            .overlay(
                Capsule()
                    .strokeBorder(
                        isBreadcrumbHovered ? activeTintColor.opacity(0.38) : Color.primary.opacity(0.08),
                        lineWidth: 0.75
                    )
            )
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isBreadcrumbHovered = hovering
        }
        .help("1-Click Resume session in \(session.projectName)\n\(session.workingDirectoryPath)")
        .accessibilityLabel("Resume recent session \(session.compactBreadcrumb())")
    }

    // MARK: - Right Trailing Stack & Split Launch Menu

    private var trailingActionStack: some View {
        VStack(alignment: .trailing, spacing: isCompact ? 3.5 : 5) {
            trailingTopBadge
                .frame(height: 15)

            splitOpenCTAButton
        }
    }

    @ViewBuilder
    private var trailingTopBadge: some View {
        if isSwitching {
            ProgressView()
                .controlSize(.mini)
        } else {
            switch availability {
            case .active:
                statusPill(text: "ACTIVE", tint: .green, dotColor: .green)
            case .activeCooldown(let until, _):
                if let remaining = ProfileAvailabilityState.formatCountdown(until: until, now: referenceDate) {
                    statusPill(text: "COOLDOWN · \(remaining)", tint: .orange, dotColor: .orange)
                } else {
                    statusPill(text: "ACTIVE", tint: .green, dotColor: .green)
                }
            case .cooldown(let until, _):
                if let remaining = ProfileAvailabilityState.formatCountdown(until: until, now: referenceDate) {
                    statusPill(text: "COOLDOWN · \(remaining)", tint: .orange, dotColor: .orange)
                } else {
                    availableTrailingStatus
                }
            case .disabled:
                statusPill(text: "DISABLED", tint: .secondary, dotColor: .gray)
            case .loggedOut:
                statusPill(text: "LOGGED OUT", tint: .orange, dotColor: .orange)
            case .authError:
                statusPill(text: "AUTH ERROR", tint: .red, dotColor: .red)
            case .available:
                availableTrailingStatus
            }
        }
    }

    private var availableTrailingStatus: some View {
        HStack(spacing: 4) {
            statusPill(text: "AVAILABLE", tint: .secondary, dotColor: .green.opacity(0.85), subtleFill: true)

            if profile.index >= 1 && profile.index <= 9 {
                Text("⌘\(profile.index)")
                    .font(.system(size: 9.5, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4.5)
                    .padding(.vertical, 1.5)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            }
        }
    }

    private func statusPill(
        text: String,
        tint: Color,
        dotColor: Color,
        subtleFill: Bool = false
    ) -> some View {
        HStack(spacing: 3.5) {
            Circle()
                .fill(dotColor)
                .frame(width: 5, height: 5)
            Text(text)
                .font(.system(size: 8.5, weight: .bold, design: .rounded))
                .monospacedDigit()
                .tracking(0.35)
                .lineLimit(1)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(
            (subtleFill ? Color.primary.opacity(0.055) : tint.opacity(0.14)),
            in: Capsule()
        )
        .fixedSize(horizontal: true, vertical: false)
    }

    private var splitOpenCTAButton: some View {
        let isProminent = profile.isActive || isHovered || isKeyboardSelected
        let baseFill: Color = isProminent ? activeTintColor : Color.primary.opacity(0.075)
        let hoverBoost: Color = isProminent ? Color.white.opacity(0.12) : Color.primary.opacity(0.065)
        let foreground: Color = isProminent ? .white : .primary
        let controlHeight: CGFloat = isCompact ? 26 : 30

        return HStack(spacing: 0) {
            Button {
                onSwitchAndOpenTerminal()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 8.5, weight: .semibold))
                    Text("Open")
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .foregroundStyle(foreground)
                .padding(.leading, 9)
                .padding(.trailing, 7)
                .frame(height: controlHeight)
                .background(isOpenHovered ? hoverBoost : Color.clear)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                isOpenHovered = hovering
            }
            .help("Switch & Open Claude Code in selected folder (⌥-Click card)")
            .accessibilityLabel("Open Claude Code for \(primaryDisplayLabel)")

            Rectangle()
                .fill(isProminent ? Color.white.opacity(0.28) : Color.primary.opacity(0.14))
                .frame(width: 0.75, height: controlHeight - 10)

            Menu {
                launchMenuItems
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(foreground.opacity(0.9))
                    .frame(width: 22, height: controlHeight)
                    .background(isChevronHovered ? hoverBoost : Color.clear)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .onHover { hovering in
                isChevronHovered = hovering
            }
            .help("More launch options (Continue, Recent Sessions, Workspaces, Presets, Desktop)")
            .accessibilityLabel("More launch options for \(primaryDisplayLabel)")
        }
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(baseFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(
                    isProminent ? activeTintColor.opacity(0.25) : Color.primary.opacity(0.14),
                    lineWidth: 0.75
                )
        )
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    @ViewBuilder
    private var launchMenuItems: some View {
        Button {
            if let onOpenNewSession {
                onOpenNewSession()
            } else {
                onSwitchAndOpenTerminal()
            }
        } label: {
            Label("Open New Session", systemImage: "plus.message")
        }

        if let onContinueLast {
            Button {
                onContinueLast()
            } label: {
                Label("Continue Last (--continue)", systemImage: "arrow.uturn.forward.circle")
            }
        }

        if let onOpenResumePicker {
            Button {
                onOpenResumePicker()
            } label: {
                Label("Open Resume Picker (-r)", systemImage: "clock.arrow.circlepath")
            }
        }

        Divider()

        Menu("Recent Sessions") {
            if let sessions = usage?.recentSessions, !sessions.isEmpty, let onResumeRecentSession {
                ForEach(sessions) { session in
                    Button {
                        onResumeRecentSession(session)
                    } label: {
                        Text(recentSessionMenuLabel(session))
                    }
                }
            } else {
                Text("No recent local sessions")
            }
        }

        Menu("Smart Workspaces") {
            if !pinnedFolders.isEmpty, let onOpenInPinnedFolder {
                ForEach(pinnedFolders, id: \.self) { folderPath in
                    Button {
                        onOpenInPinnedFolder(folderPath)
                    } label: {
                        Label(smartWorkspaceMenuLabel(for: folderPath), systemImage: "folder.fill")
                    }
                }
            } else {
                Text("No pinned workspaces")
            }
        }

        Menu("Launch With Preset") {
            if !presets.isEmpty, let onOpenWithPreset {
                ForEach(presets) { preset in
                    Button {
                        onOpenWithPreset(preset)
                    } label: {
                        Label(preset.name, systemImage: preset.iconSymbol)
                    }
                }
            } else {
                Text("No presets available")
            }
        }

        Divider()

        if let onOpenInDesktop {
            Button {
                onOpenInDesktop()
            } label: {
                Label("Open in Claude Desktop (--desktop)", systemImage: "macwindow")
            }
        }

        if let onOpenSafeMode {
            Button {
                onOpenSafeMode()
            } label: {
                Label("Open in Safe Mode (--safe-mode)", systemImage: "cross.case")
            }
        }

        Button {
            onChooseFolderAndLaunch()
        } label: {
            Label("Choose Folder & Open…", systemImage: "folder.badge.plus")
        }
    }

    @ViewBuilder
    private var accountContextMenuItems: some View {
        Button("Switch to \(primaryDisplayLabel)") {
            onSwitch()
        }
        Button("Switch & Open") {
            onSwitchAndOpenTerminal()
        }
        if let onOpenNewSession {
            Button("Open New Session") {
                onOpenNewSession()
            }
        }
        if let onContinueLast {
            Button("Continue Last (--continue)") {
                onContinueLast()
            }
        }
        if let onOpenResumePicker {
            Button("Open Resume Picker (-r)") {
                onOpenResumePicker()
            }
        }
        if let onOpenInDesktop {
            Button("Open in Claude Desktop (--desktop)") {
                onOpenInDesktop()
            }
        }
        if let onOpenSafeMode {
            Button("Open in Safe Mode") {
                onOpenSafeMode()
            }
        }
        Button("Choose Folder & Open…") {
            onChooseFolderAndLaunch()
        }

        if let sessions = usage?.recentSessions, !sessions.isEmpty, let onResumeRecentSession {
            Menu("Recent Sessions") {
                ForEach(sessions) { session in
                    Button(recentSessionMenuLabel(session)) {
                        onResumeRecentSession(session)
                    }
                }
            }
        }

        if !pinnedFolders.isEmpty, let onOpenInPinnedFolder {
            Menu("Smart Workspaces") {
                ForEach(pinnedFolders, id: \.self) { folderPath in
                    Button(smartWorkspaceMenuLabel(for: folderPath)) {
                        onOpenInPinnedFolder(folderPath)
                    }
                }
            }
        }

        if !presets.isEmpty, let onOpenWithPreset {
            Menu("Launch With Preset") {
                ForEach(presets) { preset in
                    Button(preset.name) {
                        onOpenWithPreset(preset)
                    }
                }
            }
        }

        Divider()

        if let onSwitchToNextAvailable {
            Button("Switch to Next Available") {
                onSwitchToNextAvailable()
            }
        }

        if !profile.isSystemDefault, let onMarkCooldown {
            Menu("Cooldown") {
                Button("Mark 1h") {
                    onMarkCooldown("1h")
                }
                Button("Mark 2h") {
                    onMarkCooldown("2h")
                }
                Button("Mark 5h") {
                    onMarkCooldown("5h")
                }
                if let onClearCooldown {
                    Divider()
                    Button("Clear Cooldown") {
                        onClearCooldown()
                    }
                    .disabled(!availability.isCooldown && profile.cooldown == nil)
                }
            }
        }

        Divider()

        if let onConfigureInPreferences {
            Button("Customize in Preferences…") {
                onConfigureInPreferences()
            }
        }
        Button("Refresh Identity & Activity") {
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
        customAlias ?? verifiedEmail ?? profile.displayTitle
    }

    private var avatarStatusDotColor: Color {
        switch availability {
        case .active:
            return .green
        case .activeCooldown, .cooldown, .loggedOut:
            return .orange
        case .disabled:
            return .gray
        case .authError:
            return .red
        case .available:
            if case .checking = verification {
                return .secondary
            }
            return .green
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

    private func smartWorkspaceMenuLabel(for path: String) -> String {
        if let rule = workspaceRules[path] {
            let short = shortenedPath(path)
            return rule.displayName == URL(fileURLWithPath: path, isDirectory: true).lastPathComponent
                ? "\(rule.displayName) (\(short))"
                : "\(rule.displayName) · \(short)"
        }
        let leaf = URL(fileURLWithPath: path, isDirectory: true).lastPathComponent
        let short = shortenedPath(path)
        return leaf.isEmpty ? short : "\(leaf) (\(short))"
    }

    private func recentSessionMenuLabel(_ session: RecentClaudeSession) -> String {
        let modelPart = RecentClaudeSession.formatModelDisplayName(session.modelName).map { " · \($0)" } ?? ""
        return "\(session.compactBreadcrumb())\(modelPart)"
    }

    private func shortenedPath(_ path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        if path == home {
            return "~"
        }
        return path.hasPrefix(home + "/") ? "~/" + String(path.dropFirst(home.count + 1)) : path
    }

    private var cardBackground: some View {
        let fillColor: Color
        if profile.isActive {
            fillColor = activeTintColor.opacity(isHovered ? 0.14 : 0.105)
        } else if isKeyboardSelected {
            fillColor = activeTintColor.opacity(0.08)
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
            strokeColor = activeTintColor.opacity(0.68)
            lineWidth = 1.5
        } else if isKeyboardSelected {
            strokeColor = activeTintColor.opacity(0.45)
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
        var headerParts: [String] = [primaryDisplayLabel]
        if customAlias != nil || verifiedEmail != nil {
            headerParts.append(profile.displayTitle)
        }
        if let email = verifiedEmail, email != primaryDisplayLabel {
            headerParts.append(email)
        }
        if let plan = planBadgeText {
            headerParts.append(plan)
        }
        if hasLaunchOverrides {
            headerParts.append("Custom launch overrides")
        }
        if let remaining = availability.formattedCooldownRemaining(now: referenceDate) {
            if let reason = availability.cooldownReason, !reason.isEmpty {
                headerParts.append("Cooldown (\(remaining) · \(reason))")
            } else {
                headerParts.append("Cooldown (resets in \(remaining))")
            }
        } else if case .disabled = availability {
            headerParts.append("Disabled")
        }
        let header = headerParts.joined(separator: " · ")

        if let usage {
            return "\(header)\n\n\(usage.tooltip(for: usageDisplayMode, now: referenceDate))"
        }
        return "\(header)\nClick to switch • ⌥-Click or ▶ Open to launch Claude Code"
    }

    private var accessibilityLabelText: String {
        let stateDescription: String = {
            switch availability {
            case .active:
                return ", active"
            case .activeCooldown(let until, _):
                if let remaining = ProfileAvailabilityState.formatCountdown(until: until, now: referenceDate) {
                    return ", active, in cooldown for \(remaining)"
                }
                return ", active, in cooldown"
            case .cooldown(let until, _):
                if let remaining = ProfileAvailabilityState.formatCountdown(until: until, now: referenceDate) {
                    return ", in cooldown for \(remaining)"
                }
                return ", in cooldown"
            case .disabled:
                return ", disabled"
            case .loggedOut:
                return ", logged out"
            case .authError:
                return ", authentication error"
            case .available:
                return ", available"
            }
        }()
        let identity = verifiedEmail.map { ", \($0)" } ?? ""
        return "Account \(profile.index), \(primaryDisplayLabel)\(identity)\(stateDescription)"
    }
}
