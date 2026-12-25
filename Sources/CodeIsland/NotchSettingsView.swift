import AppKit
import SwiftUI
import CodeIslandCore
import ServiceManagement

/// Full settings, embedded in the island. Replaces the floating window for
/// the daily path; the window stays for anything that needs a real text
/// field or file sheet at full size.
///
/// Layout: a horizontally scrollable icon tab bar (one per SettingsPage)
/// over a vertical ScrollView of compact rows sized for the notch's
/// ~560–700px expanded width. Every binding is the same @AppStorage the
/// window already writes, so the two surfaces never drift.
struct NotchSettingsView: View {
    @ObservedObject private var l10n = L10n.shared
    var appState: AppState?
    @State private var page: SettingsPage = .general

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().background(Color.white.opacity(0.08))
            // Every page stays mounted; only the active one is visible. A
            // `switch` rebuilt the whole subtree on each tab tap (and with
            // withAnimation, mid-flight) — that was the tab jank.
            ScrollView(.vertical, showsIndicators: false) {
                // One page mounted at a time: a `switch` was fine for
                // correctness but stacked every section's text when they
                // shared a ZStack with a no-op opacity.
                VStack(alignment: .leading, spacing: 14) {
                    if page == .general { GeneralSettingsSection() }
                    else if page == .behavior { BehaviorSettingsSection() }
                    else if page == .appearance { AppearanceSettingsSection() }
                    else if page == .mascots { MascotsSettingsSection() }
                    else if page == .sound { SoundSettingsSection() }
                    else if page == .shortcuts { ShortcutsSettingsSection() }
                    else if page == .remote { RemoteSettingsSection() }
                    else if page == .hooks { HooksSettingsSection() }
                    else if page == .buddy { BuddySettingsSection() }
                    else if page == .about { AboutSettingsSection() }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
        }
    }

    private var header: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                NotchIconButton(icon: "chevron.left", tooltip: l10n["back"]) {
                    appState?.surface = .sessionList
                }
                Text(l10n["settings"])
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Palette.ink(0.9))
                Spacer()
            }
            pageTabs
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 2)
    }

    /// Icon tabs: one tap switches the scroll content. Scrollable so ten
    /// fit without truncation on a narrow panel.
    private var pageTabs: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 2) {
                ForEach(SettingsPage.allCases) { p in
                    Button {
                        page = p
                    } label: {
                        VStack(spacing: 2) {
                            Image(systemName: p.icon)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(page == p ? p.color : Palette.ink(0.45))
                            Text(l10n[p.tabKey])
                                .font(.system(size: 8, weight: .medium))
                                .foregroundStyle(page == p ? Palette.ink(0.85) : Palette.ink(0.4))
                                .lineLimit(1)
                        }
                        .frame(minWidth: 44)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(page == p ? Palette.ink(0.12) : .clear)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
        }
        .frame(height: 40)
    }

}

// MARK: - Compact row primitives

/// One settings row: label left, control right, optional one-line hint.
struct NotchSettingRow<Control: View>: View {
    let title: String
    var hint: String? = nil
    @ViewBuilder let control: () -> Control

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Palette.ink(0.9))
                if let hint, !hint.isEmpty {
                    Text(hint)
                        .font(.system(size: 10))
                        .foregroundStyle(Palette.ink(0.45))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .layoutPriority(1)
            Spacer(minLength: 8)
            control()
                .fixedSize()
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 10)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Palette.ink(0.06))
        )
    }
}

/// Section header inside a settings page.
struct NotchSettingSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    init(_ title: String, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Palette.ink(0.4))
                .textCase(.uppercase)
                .padding(.leading, 4)
            content()
        }
    }
}



// MARK: - General

private struct GeneralSettingsSection: View {
    @ObservedObject private var l10n = L10n.shared
    @AppStorage(SettingsKey.displayChoice) private var displayChoice = SettingsDefaults.displayChoice
    @AppStorage(SettingsKey.allowHorizontalDrag) private var allowHorizontalDrag = SettingsDefaults.allowHorizontalDrag
    @AppStorage(SettingsKey.avoidMenuBarIcons) private var avoidMenuBarIcons = SettingsDefaults.avoidMenuBarIcons
    @State private var launchAtLogin: Bool

    init() {
        _launchAtLogin = State(initialValue: SettingsManager.shared.launchAtLogin)
    }

    private var displayChoiceSelection: Binding<String> {
        Binding(
            get: {
                DisplayChoice.pickerSelection(
                    displayChoice, displayUUIDs: NSScreen.screens.map(ScreenDetector.displayUUID(for:))
                )
            },
            set: { displayChoice = $0 }
        )
    }

    var body: some View {
        NotchSettingSection(l10n["general"]) {
            VStack(spacing: 4) {
                NotchSettingRow(title: l10n["language"]) {
                    Picker("", selection: $l10n.language) {
                        Text(l10n["system_language"]).tag("system")
                        Text("English").tag("en")
                        Text("简体中文").tag("zh")
                        Text("繁體中文").tag("zh-Hant")
                        Text("Deutsch").tag("de")
                        Text("日本語").tag("ja")
                        Text("한국어").tag("ko")
                        Text("Türkçe").tag("tr")
                    }
                    .labelsHidden().pickerStyle(.menu).frame(width: 100)
                }
                NotchSettingRow(title: l10n["launch_at_login"]) {
                    Toggle("", isOn: $launchAtLogin)
                        .labelsHidden()
                        .onChange(of: launchAtLogin) { _, v in
                            SettingsManager.shared.launchAtLogin = v
                        }
                }
                NotchSettingRow(title: l10n["allow_horizontal_drag"]) {
                    Toggle("", isOn: $allowHorizontalDrag)
                        .labelsHidden()
                        .onChange(of: allowHorizontalDrag) { _, enabled in
                            if !enabled { SettingsManager.shared.panelHorizontalOffset = 0 }
                        }
                }
                NotchSettingRow(title: l10n["avoid_menu_bar_icons"]) {
                    Toggle("", isOn: $avoidMenuBarIcons).labelsHidden()
                }
                NotchSettingRow(title: l10n["display"]) {
                    Picker("", selection: displayChoiceSelection) {
                        let uuids = NSScreen.screens.map(ScreenDetector.displayUUID(for:))
                        Text(l10n["auto"]).tag(DisplayChoice.auto)
                        ForEach(Array(NSScreen.screens.enumerated()), id: \.offset) { index, screen in
                            let name = screen.localizedName
                            let isBuiltin = name.contains("Built-in") || name.contains("内置")
                            Text(isBuiltin ? l10n["builtin_display"] : name)
                                .tag(DisplayChoice.tag(forDisplayAt: index, displayUUIDs: uuids))
                        }
                        if DisplayChoice.resolve(displayChoice, displayUUIDs: uuids) == .pinnedDisplayMissing {
                            Text(l10n["display_not_connected"]).tag(displayChoice)
                        }
                    }
                    .labelsHidden().pickerStyle(.menu).frame(width: 140)
                }
                // Card content toggles live here too (they were on the window's
                // Appearance page; one General bucket keeps the notch tab list short).
                NotchSettingRow(title: l10n["show_usage_stats"]) {
                    Toggle("", isOn: $showUsageStats).labelsHidden()
                }
                NotchSettingRow(title: l10n["show_claude_quota"]) {
                    Toggle("", isOn: $showClaudeQuota).labelsHidden()
                }
                NotchSettingRow(title: l10n["show_codex_limits"]) {
                    Toggle("", isOn: $showCodexLimits).labelsHidden()
                }
                NotchSettingRow(title: l10n["show_mimo_quota"]) {
                    Toggle("", isOn: $showMiMoQuota).labelsHidden()
                }
                NotchSettingRow(title: l10n["show_project_name"]) {
                    Toggle("", isOn: $showProjectName).labelsHidden()
                }
                NotchSettingRow(title: l10n["show_model_label"]) {
                    Toggle("", isOn: $showModelLabel).labelsHidden()
                }
                NotchSettingRow(title: l10n["show_git_branch"]) {
                    Toggle("", isOn: $showGitBranch).labelsHidden()
                }
                NotchSettingRow(title: l10n["show_session_recap"]) {
                    Toggle("", isOn: $showSessionRecap).labelsHidden()
                }
            }
        }
    }

    @AppStorage(SettingsKey.showUsageStats) private var showUsageStats = SettingsDefaults.showUsageStats
    @AppStorage(SettingsKey.showClaudeQuota) private var showClaudeQuota = SettingsDefaults.showClaudeQuota
    @AppStorage(SettingsKey.showCodexLimits) private var showCodexLimits = SettingsDefaults.showCodexLimits
    @AppStorage(SettingsKey.showMiMoQuota) private var showMiMoQuota = SettingsDefaults.showMiMoQuota
    @AppStorage(SettingsKey.showProjectName) private var showProjectName = SettingsDefaults.showProjectName
    @AppStorage(SettingsKey.showModelLabel) private var showModelLabel = SettingsDefaults.showModelLabel
    @AppStorage(SettingsKey.showGitBranch) private var showGitBranch = SettingsDefaults.showGitBranch
    @AppStorage(SettingsKey.showSessionRecap) private var showSessionRecap = SettingsDefaults.showSessionRecap
}

// MARK: - Behavior

private struct BehaviorSettingsSection: View {
    @ObservedObject private var l10n = L10n.shared
    @AppStorage(SettingsKey.hideInFullscreen) private var hideInFullscreen = SettingsDefaults.hideInFullscreen
    @AppStorage(SettingsKey.hideWhenNoSession) private var hideWhenNoSession = SettingsDefaults.hideWhenNoSession
    @AppStorage(SettingsKey.autoHideScope) private var autoHideScope = SettingsDefaults.autoHideScope
    @AppStorage(SettingsKey.autoHideIdleMinutes) private var autoHideIdleMinutes = SettingsDefaults.autoHideIdleMinutes
    @AppStorage(SettingsKey.autoCollapseAfterSessionJump) private var autoCollapse = SettingsDefaults.autoCollapseAfterSessionJump
    @AppStorage(SettingsKey.autoExpandOnPermission) private var autoExpandPermission = SettingsDefaults.autoExpandOnPermission
    @AppStorage(SettingsKey.autoExpandOnCompletion) private var autoExpandCompletion = SettingsDefaults.autoExpandOnCompletion
    @AppStorage(SettingsKey.autoExpandOnQuestion) private var autoExpandQuestion = SettingsDefaults.autoExpandOnQuestion
    @AppStorage(SettingsKey.collapseOnMouseLeave) private var collapseOnMouseLeave = SettingsDefaults.collapseOnMouseLeave
    @AppStorage(SettingsKey.hapticOnHover) private var hapticOnHover = SettingsDefaults.hapticOnHover
    @AppStorage(SettingsKey.hapticIntensity) private var hapticIntensity = SettingsDefaults.hapticIntensity
    @AppStorage(SettingsKey.hoverExpandDelay) private var hoverExpandDelay = SettingsDefaults.hoverExpandDelay
    @AppStorage(SettingsKey.notchAnimationSpeed) private var animationSpeed = SettingsDefaults.notchAnimationSpeed
    @AppStorage(SettingsKey.sessionTimeout) private var sessionTimeout = SettingsDefaults.sessionTimeout
    @AppStorage(SettingsKey.completionNotificationStyle) private var completionStyle = CompletionStyle.expand.rawValue
    @AppStorage(SettingsKey.followUpReminderMinutes) private var followUpReminder = SettingsDefaults.followUpReminderMinutes
    @AppStorage(SettingsKey.keepAwakeMode) private var keepAwakeMode = SettingsDefaults.keepAwakeMode
    @AppStorage(SettingsKey.smartSuppress) private var smartSuppress = SettingsDefaults.smartSuppress

    var body: some View {
        NotchSettingSection(l10n["behavior"]) {
            VStack(spacing: 4) {
                NotchSettingRow(title: l10n["hide_in_fullscreen"]) {
                    Toggle("", isOn: $hideInFullscreen).labelsHidden()
                }
                NotchSettingRow(title: l10n["hide_when_no_session"]) {
                    Toggle("", isOn: $hideWhenNoSession).labelsHidden()
                }
                NotchSettingRow(title: l10n["auto_hide_scope"]) {
                    Picker("", selection: $autoHideScope) {
                        Text(l10n["auto_hide_scope_active"]).tag(AutoHideScope.activeOnly.rawValue)
                        Text(l10n["auto_hide_scope_any"]).tag(AutoHideScope.anySession.rawValue)
                    }
                    .labelsHidden().pickerStyle(.menu).frame(width: 150)
                }
                if autoHideScope == AutoHideScope.anySession.rawValue {
                    NotchSettingRow(title: l10n["auto_hide_idle_timeout"]) {
                        Picker("", selection: $autoHideIdleMinutes) {
                            Text(l10n["auto_hide_idle_never"]).tag(0)
                            ForEach([1, 2, 5, 10, 15, 30], id: \.self) { m in
                                Text(String(format: l10n["auto_hide_idle_after_minutes"], m)).tag(m)
                            }
                        }
                        .labelsHidden().pickerStyle(.menu).frame(width: 120)
                    }
                }
                NotchSettingRow(title: l10n["auto_collapse_after_session_jump"]) {
                    Toggle("", isOn: $autoCollapse).labelsHidden()
                }
                NotchSettingRow(title: l10n["auto_expand_on_permission"]) {
                    Toggle("", isOn: $autoExpandPermission).labelsHidden()
                }
                NotchSettingRow(title: l10n["auto_expand_on_completion"]) {
                    Toggle("", isOn: $autoExpandCompletion).labelsHidden()
                }
                NotchSettingRow(title: l10n["auto_expand_on_question"]) {
                    Toggle("", isOn: $autoExpandQuestion).labelsHidden()
                }
                NotchSettingRow(title: l10n["completion_notification"]) {
                    Picker("", selection: $completionStyle) {
                        Text(l10n["completion_style_expand"]).tag(CompletionStyle.expand.rawValue)
                        Text(l10n["completion_style_glance"]).tag(CompletionStyle.glance.rawValue)
                        Text(l10n["completion_style_off"]).tag(CompletionStyle.off.rawValue)
                    }
                    .labelsHidden().pickerStyle(.menu).frame(width: 110)
                }
                NotchSettingRow(title: l10n["follow_up_reminders"]) {
                    Picker("", selection: $followUpReminder) {
                        Text(l10n["follow_up_off"]).tag(0)
                        Text("5m").tag(5)
                        Text("10m").tag(10)
                        Text("30m").tag(30)
                    }
                    .labelsHidden().pickerStyle(.menu).frame(width: 72)
                }
                NotchSettingRow(title: l10n["collapse_on_mouse_leave"]) {
                    Toggle("", isOn: $collapseOnMouseLeave).labelsHidden()
                }
                NotchSettingRow(title: l10n["haptic_on_hover"]) {
                    Toggle("", isOn: $hapticOnHover).labelsHidden()
                }
                if hapticOnHover {
                    NotchSettingRow(title: l10n["haptic_on_hover_desc"]) {
                        Picker("", selection: $hapticIntensity) {
                            Text(l10n["haptic_light"]).tag(1)
                            Text(l10n["haptic_medium"]).tag(2)
                            Text(l10n["haptic_strong"]).tag(3)
                        }
                        .labelsHidden().pickerStyle(.menu).frame(width: 80)
                    }
                }
                NotchSettingRow(title: l10n["hover_expand_delay"]) {
                    Picker("", selection: $hoverExpandDelay) {
                        ForEach([0.0, 0.1, 0.2, 0.3, 0.5, 0.7, 1.0], id: \.self) { v in
                            Text(String(format: "%.1fs", v)).tag(v)
                        }
                    }
                    .labelsHidden().pickerStyle(.menu).frame(width: 72)
                }
                NotchSettingRow(title: l10n["notch_animation_speed"]) {
                    Picker("", selection: $animationSpeed) {
                        Text("0.5×").tag(0.5)
                        Text("1.0×").tag(1.0)
                        Text("1.5×").tag(1.5)
                        Text("2.0×").tag(2.0)
                        Text("3.0×").tag(3.0)
                    }
                    .labelsHidden().pickerStyle(.menu).frame(width: 72)
                }
                NotchSettingRow(title: l10n["session_timeout_label"]) {
                    Picker("", selection: $sessionTimeout) {
                        Text(l10n["auto_hide_idle_never"]).tag(0)
                        Text("5m").tag(5)
                        Text("10m").tag(10)
                        Text("30m").tag(30)
                        Text("1h").tag(60)
                    }
                    .labelsHidden().pickerStyle(.menu).frame(width: 96)
                }
                NotchSettingRow(title: l10n["keep_awake"]) {
                    Picker("", selection: $keepAwakeMode) {
                        Text(l10n["keep_awake_off"]).tag(KeepAwakeMode.off.rawValue)
                        Text(l10n["keep_awake_system"]).tag(KeepAwakeMode.system.rawValue)
                        Text(l10n["keep_awake_system_display"]).tag(KeepAwakeMode.systemAndDisplay.rawValue)
                    }
                    .labelsHidden().pickerStyle(.menu).frame(width: 100)
                }
                NotchSettingRow(title: l10n["smart_suppress"]) {
                    Toggle("", isOn: $smartSuppress).labelsHidden()
                }
            }
        }
    }
}

// MARK: - Appearance

private struct AppearanceSettingsSection: View {
    @ObservedObject private var l10n = L10n.shared
    @AppStorage(SettingsKey.islandTheme) private var islandTheme = SettingsDefaults.islandTheme
    @AppStorage(SettingsKey.contentFontSize) private var contentFontSize = SettingsDefaults.contentFontSize
    @AppStorage(SettingsKey.aiMessageLines) private var aiMessageLines = SettingsDefaults.aiMessageLines
    @AppStorage(SettingsKey.sessionListDensity) private var densityRaw = SettingsDefaults.sessionListDensity
    @AppStorage(SettingsKey.maxVisibleSessions) private var maxVisibleSessions = SettingsDefaults.maxVisibleSessions
    @AppStorage(SettingsKey.listOnlyClaudeDesktopSessions) private var listOnlyClaudeDesktop = SettingsDefaults.listOnlyClaudeDesktopSessions
    @AppStorage(SettingsKey.collapsedWidthScale) private var collapsedWidthScale = SettingsDefaults.collapsedWidthScale
    @AppStorage(SettingsKey.notchHeightMode) private var notchHeightMode = SettingsDefaults.notchHeightMode
    @AppStorage(SettingsKey.customNotchHeight) private var customNotchHeight = SettingsDefaults.customNotchHeight
    @AppStorage(SettingsKey.showAgentDetails) private var showAgentDetails = SettingsDefaults.showAgentDetails
    @AppStorage(SettingsKey.showToolStatus) private var showToolStatus = SettingsDefaults.showToolStatus
    @AppStorage(SettingsKey.showSessionDots) private var showSessionDots = SettingsDefaults.showSessionDots
    @AppStorage(SettingsKey.showTaskProgress) private var showTaskProgress = SettingsDefaults.showTaskProgress
    @AppStorage(SettingsKey.mimoQuotaChip) private var mimoQuotaChip = SettingsDefaults.mimoQuotaChip
    @AppStorage(SettingsKey.claudeQuotaChip) private var claudeQuotaChip = SettingsDefaults.claudeQuotaChip

    private var widthScaleBinding: Binding<Double> {
        Binding(get: { Double(collapsedWidthScale) }, set: { collapsedWidthScale = Int($0.rounded()) })
    }

    private var density: Binding<SessionListDensity> {
        Binding(
            get: { SessionListDensity(storedValue: densityRaw) },
            set: { densityRaw = $0.rawValue }
        )
    }

    var body: some View {
        NotchSettingSection(l10n["appearance"]) {
            VStack(spacing: 4) {
                NotchSettingRow(title: l10n["theme"]) {
                    Picker("", selection: $islandTheme) {
                        Text(l10n["theme_default"]).tag(IslandTheme.standard.rawValue)
                        Text(l10n["theme_warm"]).tag(IslandTheme.warm.rawValue)
                        Text(l10n["theme_mono"]).tag(IslandTheme.mono.rawValue)
                        Text(l10n["theme_high_contrast"]).tag(IslandTheme.highContrast.rawValue)
                    }
                    .labelsHidden().pickerStyle(.menu).frame(width: 120)
                }
                NotchSettingRow(title: l10n["collapsed_width_scale"]) {
                    Slider(value: widthScaleBinding, in: 70...130).frame(width: 110)
                }
                NotchSettingRow(title: l10n["notch_height_mode"]) {
                    Picker("", selection: $notchHeightMode) {
                        Text(l10n["notch_height_match_notch"]).tag(NotchHeightMode.matchNotch.rawValue)
                        Text(l10n["notch_height_match_menubar"]).tag(NotchHeightMode.matchMenuBar.rawValue)
                        Text(l10n["notch_height_custom"]).tag(NotchHeightMode.custom.rawValue)
                    }
                    .labelsHidden().pickerStyle(.menu).frame(width: 140)
                }
                if notchHeightMode == NotchHeightMode.custom.rawValue {
                    NotchSettingRow(title: l10n["custom_notch_height"]) {
                        Slider(value: $customNotchHeight, in: 15...60, step: 1).frame(width: 110)
                    }
                }
                NotchSettingRow(title: l10n["max_visible_sessions"]) {
                    Picker("", selection: $maxVisibleSessions) {
                        ForEach(1...12, id: \.self) { Text("\($0)").tag($0) }
                        Text(l10n["unlimited"]).tag(99)
                    }
                    .labelsHidden().pickerStyle(.menu).frame(width: 64)
                }
                NotchSettingRow(title: l10n["list_only_claude_desktop_sessions"]) {
                    Toggle("", isOn: $listOnlyClaudeDesktop).labelsHidden()
                }
                NotchSettingRow(title: l10n["session_list_density"]) {
                    Picker("", selection: density) {
                        Text(l10n["density_compact"]).tag(SessionListDensity.compact)
                        Text(l10n["density_comfortable"]).tag(SessionListDensity.comfortable)
                    }
                    .labelsHidden().pickerStyle(.menu).frame(width: 110)
                }
                NotchSettingRow(title: l10n["content_font_size"]) {
                    Picker("", selection: $contentFontSize) {
                        ForEach(ContentFontSize.choices, id: \.self) { size in
                            Text("\(size)pt").tag(size)
                        }
                    }
                    .labelsHidden().pickerStyle(.menu).frame(width: 64)
                }
                NotchSettingRow(title: l10n["ai_message_lines_label"]) {
                    Picker("", selection: $aiMessageLines) {
                        Text("1").tag(1)
                        Text("2").tag(2)
                        Text("3").tag(3)
                        Text("5").tag(5)
                        Text(l10n["unlimited"]).tag(0)
                    }
                    .labelsHidden().pickerStyle(.menu).frame(width: 72)
                }
                NotchSettingRow(title: l10n["show_agent_details"]) {
                    Toggle("", isOn: $showAgentDetails).labelsHidden()
                }
                NotchSettingRow(title: l10n["show_tool_status"]) {
                    Toggle("", isOn: $showToolStatus).labelsHidden()
                }
                NotchSettingRow(title: l10n["show_session_dots"]) {
                    Toggle("", isOn: $showSessionDots).labelsHidden()
                }
                NotchSettingRow(title: l10n["show_task_progress"]) {
                    Toggle("", isOn: $showTaskProgress).labelsHidden()
                }
                NotchSettingRow(title: l10n["mimo_quota_chip"]) {
                    Toggle("", isOn: $mimoQuotaChip).labelsHidden()
                }
                NotchSettingRow(title: l10n["claude_quota_chip"]) {
                    Picker("", selection: $claudeQuotaChip) {
                        Text(l10n["quota_chip_off"]).tag(ClaudeQuotaChipMode.off.rawValue)
                        Text(l10n["quota_chip_auto"]).tag(ClaudeQuotaChipMode.auto.rawValue)
                        Text(l10n["quota_chip_session"]).tag(ClaudeQuotaChipMode.session.rawValue)
                        Text(l10n["quota_chip_weekly"]).tag(ClaudeQuotaChipMode.weeklyAll.rawValue)
                        Text(l10n["quota_chip_weekly_model"]).tag(ClaudeQuotaChipMode.weeklyScoped.rawValue)
                    }
                    .labelsHidden().pickerStyle(.menu).frame(width: 130)
                }
            }
        }
    }
}

// MARK: - Mascots

private struct MascotsSettingsSection: View {
    @ObservedObject private var l10n = L10n.shared
    @AppStorage(SettingsKey.mascotStyle) private var mascotStyle = SettingsDefaults.mascotStyle
    @AppStorage(SettingsKey.defaultSource) private var defaultSource = SettingsDefaults.defaultSource

    var body: some View {
        NotchSettingSection(l10n["mascots"]) {
            VStack(spacing: 4) {
                NotchSettingRow(title: l10n["mascot_style"]) {
                    Picker("", selection: $mascotStyle) {
                        Text(l10n["mascot_style_classic"]).tag(MascotStyle.classic.rawValue)
                        Text(l10n["mascot_style_critter"]).tag(MascotStyle.critter.rawValue)
                    }
                    .labelsHidden().pickerStyle(.menu).frame(width: 110)
                }
                NotchSettingRow(title: l10n["default_mascot"], hint: l10n["default_mascot_desc"]) {
                    Picker("", selection: $defaultSource) {
                        ForEach(Self.sources, id: \.self) { Text(Self.label($0)).tag($0) }
                    }
                    .labelsHidden().pickerStyle(.menu).frame(width: 130)
                }
            }
        }
    }

    private static let sources = ["mimo", "claude", "codex", "gemini", "cursor", "opencode", "kimi", "grok", "pi"]
    private static func label(_ s: String) -> String {
        switch s {
        case "mimo": return "MiMo"
        case "claude": return "Claude"
        case "codex": return "Codex"
        case "gemini": return "Gemini"
        case "cursor": return "Cursor"
        case "opencode": return "OpenCode"
        case "kimi": return "Kimi"
        case "grok": return "Grok"
        case "pi": return "Pi"
        default: return s
        }
    }
}

// MARK: - Sound

private struct SoundSettingsSection: View {
    @ObservedObject private var l10n = L10n.shared
    @AppStorage(SettingsKey.soundEnabled) private var soundEnabled = SettingsDefaults.soundEnabled
    @AppStorage(SettingsKey.soundVolume) private var soundVolume = SettingsDefaults.soundVolume
    @AppStorage(SettingsKey.soundSessionStart) private var soundSessionStart = SettingsDefaults.soundSessionStart
    @AppStorage(SettingsKey.soundTaskComplete) private var soundTaskComplete = SettingsDefaults.soundTaskComplete
    @AppStorage(SettingsKey.soundTaskError) private var soundTaskError = SettingsDefaults.soundTaskError
    @AppStorage(SettingsKey.soundApprovalNeeded) private var soundApprovalNeeded = SettingsDefaults.soundApprovalNeeded
    @AppStorage(SettingsKey.soundPromptSubmit) private var soundPromptSubmit = SettingsDefaults.soundPromptSubmit
    @AppStorage(SettingsKey.soundBoot) private var soundBoot = SettingsDefaults.soundBoot
    @AppStorage(SettingsKey.quietHoursEnabled) private var quietHours = SettingsDefaults.quietHoursEnabled
    @AppStorage(SettingsKey.quietHoursStart) private var quietStart = SettingsDefaults.quietHoursStart
    @AppStorage(SettingsKey.quietHoursEnd) private var quietEnd = SettingsDefaults.quietHoursEnd
    @AppStorage(SettingsKey.autoMuteWhenAway) private var autoMuteWhenAway = SettingsDefaults.autoMuteWhenAway
    @State private var customPath = UserDefaults.standard.string(forKey: SettingsKey.soundCustomPath("complete")) ?? ""

    private var volumeBinding: Binding<Double> {
        Binding(get: { Double(soundVolume) }, set: { soundVolume = Int($0.rounded()) })
    }

    var body: some View {
        NotchSettingSection(l10n["sound"]) {
            VStack(spacing: 4) {
                NotchSettingRow(title: l10n["enable_sound"]) {
                    Toggle("", isOn: $soundEnabled).labelsHidden()
                }
                NotchSettingRow(title: l10n["volume"]) {
                    Slider(value: volumeBinding, in: 0...100).frame(width: 120)
                }
                NotchSettingRow(title: l10n["session_start"]) {
                    Toggle("", isOn: $soundSessionStart).labelsHidden()
                }
                NotchSettingRow(title: l10n["task_complete"]) {
                    Toggle("", isOn: $soundTaskComplete).labelsHidden()
                }
                NotchSettingRow(title: l10n["task_error"]) {
                    Toggle("", isOn: $soundTaskError).labelsHidden()
                }
                NotchSettingRow(title: l10n["approval_needed"]) {
                    Toggle("", isOn: $soundApprovalNeeded).labelsHidden()
                }
                NotchSettingRow(title: l10n["task_confirmation"]) {
                    Toggle("", isOn: $soundPromptSubmit).labelsHidden()
                }
                NotchSettingRow(title: l10n["boot_sound"]) {
                    Toggle("", isOn: $soundBoot).labelsHidden()
                }
                NotchSettingRow(title: l10n["quiet_hours"]) {
                    Toggle("", isOn: $quietHours).labelsHidden()
                }
                if quietHours {
                    NotchSettingRow(title: l10n["quiet_hours_start"]) {
                        Text(String(format: "%02d:%02d", quietStart / 60, quietStart % 60))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Palette.ink(0.7))
                    }
                    NotchSettingRow(title: l10n["quiet_hours_end"]) {
                        Text(String(format: "%02d:%02d", quietEnd / 60, quietEnd % 60))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Palette.ink(0.7))
                    }
                }
                NotchSettingRow(title: l10n["auto_mute_when_away"]) {
                    Toggle("", isOn: $autoMuteWhenAway).labelsHidden()
                }
                NotchSettingRow(
                    title: customPath.isEmpty ? l10n["choose_sound_file"] : String(format: l10n["custom_sound_set"], (customPath as NSString).lastPathComponent)
                ) {
                    HStack(spacing: 4) {
                        Button(action: chooseSound) { Image(systemName: "folder") }
                            .buttonStyle(.bordered).controlSize(.small)
                        if !customPath.isEmpty {
                            Button { clearSound() } label: {
                                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private func chooseSound() {
        let panel = NSOpenPanel()
        panel.title = l10n["choose_sound_file"]
        panel.allowedContentTypes = [.audio]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        customPath = url.path
        UserDefaults.standard.set(url.path, forKey: SettingsKey.soundCustomPath("complete"))
    }

    private func clearSound() {
        customPath = ""
        UserDefaults.standard.removeObject(forKey: SettingsKey.soundCustomPath("complete"))
    }
}

// MARK: - Shortcuts

private struct ShortcutsSettingsSection: View {
    @ObservedObject private var l10n = L10n.shared
    @State private var recordingAction: ShortcutAction?
    @State private var eventMonitor: Any?
    @State private var refreshKey = 0

    var body: some View {
        NotchSettingSection(l10n["shortcuts"]) {
            VStack(spacing: 4) {
                ForEach(ShortcutAction.allCases) { action in
                    NotchShortcutRow(
                        action: action,
                        isRecording: recordingAction == action,
                        onStartRecording: { startRecording(action) },
                        onClear: { clearBinding(action) }
                    )
                    .id("\(action.rawValue)-\(refreshKey)")
                }
            }
        }
        .onDisappear { stopRecording() }
    }

    private func startRecording(_ action: ShortcutAction) {
        stopRecording()
        recordingAction = action
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { self.stopRecording(); return nil }
            let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard mods.contains(.command) || mods.contains(.control) || mods.contains(.option) else { return nil }
            action.setBinding(keyCode: event.keyCode, modifiers: mods)
            if !action.isEnabled { action.setEnabled(true) }
            self.stopRecording()
            self.refreshKey += 1
            self.notifyChange()
            return nil
        }
    }

    private func clearBinding(_ action: ShortcutAction) {
        action.setEnabled(false)
        refreshKey += 1
        notifyChange()
    }

    private func stopRecording() {
        if let m = eventMonitor { NSEvent.removeMonitor(m); eventMonitor = nil }
        recordingAction = nil
    }

    private func notifyChange() {
        (NSApp.delegate as? AppDelegate)?.setupGlobalShortcut()
    }
}

private struct NotchShortcutRow: View {
    let action: ShortcutAction
    let isRecording: Bool
    let onStartRecording: () -> Void
    let onClear: () -> Void
    @ObservedObject private var l10n = L10n.shared

    var body: some View {
        HStack(spacing: 8) {
            Text(l10n["shortcut_\(action.rawValue)"])
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Palette.ink(0.9))
                .lineLimit(1)
            Spacer(minLength: 6)
            if isRecording {
                Text(l10n["shortcut_recording"])
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 5).stroke(.orange, lineWidth: 1))
            } else if action.isEnabled {
                HStack(spacing: 4) {
                    Text(action.binding.displayString)
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: 5).fill(Palette.ink(0.12)))
                        .onTapGesture { onStartRecording() }
                    Button(action: onClear) {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Palette.ink(0.4)).font(.system(size: 12))
                    }.buttonStyle(.plain)
                }
            } else {
                Text(l10n["shortcut_none"])
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(Palette.ink(0.35))
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 5).strokeBorder(Palette.ink(0.2)))
                    .onTapGesture { onStartRecording() }
            }
        }
        .padding(.vertical, 4).padding(.horizontal, 10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Palette.ink(0.06)))
    }
}

// MARK: - Remote hosts

private struct RemoteSettingsSection: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var remoteManager = RemoteManager.shared
    @State private var showAddForm = false
    @State private var name = ""
    @State private var host = ""
    @State private var user = ""
    @State private var port = ""
    @State private var identityFile = ""
    @State private var authSocket = ""
    @State private var cwdFilter = ""
    @State private var autoConnect = false
    @State private var agentsRunAsOtherUsers = false

    var body: some View {
        NotchSettingSection(l10n["remote_hosts"]) {
            VStack(spacing: 4) {
                if remoteManager.hosts.isEmpty {
                    Text(l10n["remote_hosts_empty"])
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.ink(0.45))
                        .padding(.horizontal, 4)
                } else {
                    ForEach(remoteManager.hosts) { h in NotchRemoteHostRow(host: h) }
                }
                NotchSettingRow(title: l10n["remote_add_button"]) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) { showAddForm.toggle() }
                    } label: {
                        Image(systemName: showAddForm ? "minus.circle" : "plus.circle")
                    }.buttonStyle(.borderless)
                }
                if showAddForm { addForm }
                NotchSettingRow(title: l10n["remote_hint"], hint: nil) { EmptyView() }
            }
        }
    }

    private var addForm: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField(l10n["remote_name"], text: $name).textFieldStyle(.roundedBorder)
            TextField(l10n["remote_host"], text: $host).textFieldStyle(.roundedBorder)
            HStack(spacing: 6) {
                TextField(l10n["remote_user"], text: $user).textFieldStyle(.roundedBorder)
                TextField(l10n["remote_port"], text: $port).textFieldStyle(.roundedBorder).frame(width: 64)
            }
            TextField(l10n["remote_identity"], text: $identityFile).textFieldStyle(.roundedBorder)
            TextField(l10n["remote_cwd_filter"], text: $cwdFilter).textFieldStyle(.roundedBorder)
            Toggle(l10n["remote_auto_connect"], isOn: $autoConnect).font(.system(size: 11))
            Toggle(l10n["remote_other_users"], isOn: $agentsRunAsOtherUsers).font(.system(size: 11))
            Button(l10n["remote_add_button"]) { addHost() }
                .buttonStyle(.borderedProminent).controlSize(.small)
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Palette.ink(0.08)))
    }

    private func addHost() {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let h = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty, !h.isEmpty else { return }
        remoteManager.addHost(RemoteHost(
            name: n, host: h,
            user: user.trimmingCharacters(in: .whitespacesAndNewlines),
            port: Int(port.trimmingCharacters(in: .whitespacesAndNewlines)),
            identityFile: identityFile.trimmingCharacters(in: .whitespacesAndNewlines),
            autoConnect: autoConnect,
            authSocket: authSocket.trimmingCharacters(in: .whitespacesAndNewlines),
            cwdFilter: cwdFilter.trimmingCharacters(in: .whitespacesAndNewlines),
            agentsRunAsOtherUsers: agentsRunAsOtherUsers
        ))
        name = ""; host = ""; user = ""; port = ""
        identityFile = ""; authSocket = ""; cwdFilter = ""
        autoConnect = false; agentsRunAsOtherUsers = false
        showAddForm = false
    }
}

private struct NotchRemoteHostRow: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var remoteManager = RemoteManager.shared
    let host: RemoteHost

    private var status: SSHForwarder.Status {
        remoteManager.connectionStatus[host.id] ?? .disconnected
    }

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(host.name)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Palette.ink(0.9)).lineLimit(1)
                Text(host.displayAddress)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(Palette.ink(0.45))
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 4)
            Circle().fill(statusColor).frame(width: 7, height: 7)
            if status == .disconnected {
                Button(l10n["remote_connect"]) { remoteManager.connect(id: host.id) }
                    .buttonStyle(.bordered).controlSize(.mini)
            } else {
                Button(l10n["remote_disconnect"]) { remoteManager.disconnect(id: host.id) }
                    .buttonStyle(.bordered).controlSize(.mini)
            }
            Button { remoteManager.removeHost(id: host.id) } label: {
                Image(systemName: "trash").font(.system(size: 10))
            }.buttonStyle(.plain).foregroundStyle(Palette.ink(0.4))
        }
        .padding(.vertical, 5).padding(.horizontal, 10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Palette.ink(0.06)))
    }

    private var statusColor: Color {
        switch status {
        case .connected: return .green
        case .connecting: return .orange
        case .disconnected: return Palette.ink(0.3)
        case .failed: return .red
        }
    }
}

// MARK: - Hooks

private struct HooksSettingsSection: View {
    @ObservedObject private var l10n = L10n.shared
    @AppStorage("webhookEnabled") private var webhookEnabled = false
    @AppStorage("webhookURL") private var webhookURL = ""
    @AppStorage("webhookFilter") private var webhookFilter = ""

    var body: some View {
        NotchSettingSection(l10n["hooks"]) {
            VStack(spacing: 4) {
                NotchSettingRow(title: l10n["webhook_title"]) {
                    Toggle("", isOn: $webhookEnabled).labelsHidden()
                }
                if webhookEnabled {
                    NotchSettingRow(title: l10n["webhook_url_placeholder"]) {
                        TextField("", text: $webhookURL)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 200)
                    }
                    NotchSettingRow(title: l10n["webhook_filter_placeholder"]) {
                        TextField("", text: $webhookFilter)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 200)
                    }
                }
                NotchSettingRow(title: l10n["webhook_desc"]) { EmptyView() }
            }
        }
    }
}

// MARK: - Buddy

private struct BuddySettingsSection: View {
    @ObservedObject private var l10n = L10n.shared
    @AppStorage(SettingsKey.esp32BridgeEnabled) private var enabled = SettingsDefaults.esp32BridgeEnabled
    @AppStorage(SettingsKey.esp32HeartbeatSeconds) private var heartbeat = SettingsDefaults.esp32HeartbeatSeconds
    @AppStorage(SettingsKey.buddyScreenBrightnessPercent) private var brightness = SettingsDefaults.buddyScreenBrightnessPercent
    @AppStorage(SettingsKey.buddyScreenOrientation) private var screenOrientation = SettingsDefaults.buddyScreenOrientation
    @AppStorage(SettingsKey.appleCompanionEnabled) private var appleCompanion = SettingsDefaults.appleCompanionEnabled

    var body: some View {
        NotchSettingSection(l10n["buddy"]) {
            VStack(spacing: 4) {
                NotchSettingRow(title: l10n["buddy_enable_bluetooth"]) {
                    Toggle("", isOn: $enabled).labelsHidden()
                }
                if enabled {
                    NotchSettingRow(title: String(format: l10n["buddy_seconds_format"], heartbeat)) {
                        Slider(value: $heartbeat, in: 1...30, step: 1).frame(width: 110)
                    }
                    NotchSettingRow(title: l10n["buddy_brightness"]) {
                        Slider(value: $brightness, in: 0...100, step: 1).frame(width: 110)
                    }
                    NotchSettingRow(title: l10n["buddy_screen_orientation"]) {
                        Picker("", selection: $screenOrientation) {
                            Text(l10n["buddy_orientation_up"]).tag("portrait")
                            Text(l10n["buddy_orientation_down"]).tag("landscape")
                        }
                        .labelsHidden().pickerStyle(.menu).frame(width: 100)
                    }
                }
                NotchSettingRow(title: l10n["apple_companion_enable"]) {
                    Toggle("", isOn: $appleCompanion).labelsHidden()
                }
            }
        }
    }
}

// MARK: - About

private struct AboutSettingsSection: View {
    @ObservedObject private var l10n = L10n.shared

    var body: some View {
        NotchSettingSection(l10n["about"]) {
            VStack(alignment: .leading, spacing: 8) {
                Text("CodeIsland")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Palette.ink(0.95))
                Text(l10n["about_desc"])
                    .font(.system(size: 10))
                    .foregroundStyle(Palette.ink(0.5))
                HStack(spacing: 8) {
                    Button(l10n["check_updates_label"]) {
                        UpdateChecker.shared.checkForUpdates()
                    }.buttonStyle(.bordered).controlSize(.small)
                    Link(destination: URL(string: "https://github.com/galaxrin/CodeIsland")!) {
                        Text("GitHub").font(.system(size: 11, weight: .medium))
                    }
                }
            }
            .padding(.horizontal, 4)
        }
    }
}
