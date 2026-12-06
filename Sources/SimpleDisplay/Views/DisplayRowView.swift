import SwiftUI

struct DisplayRowView: View {
    @Environment(DisplayManagerViewModel.self) private var viewModel
    @Environment(LocaleManager.self) private var locale
    let display: DisplayInfo
    @State private var showingShortcut = false

    private var isConfiguring: Bool {
        viewModel.navigationState == .configuringDisplay(display.id)
    }

    var body: some View {
        HStack(spacing: 12) {
            // Configure button (virtual displays only)
            if display.isVirtual {
                Button {
                    if isConfiguring {
                        viewModel.navigate(to: .displayList)
                    } else {
                        viewModel.navigate(to: .configuringDisplay(display.id))
                    }
                } label: {
                    Image(systemName: "gearshape.fill")
                        .font(.callout)
                        .foregroundStyle(isConfiguring ? .blue : .secondary)
                }
                .buttonStyle(.borderless)
                .disabled(viewModel.isBusy || viewModel.isNavigating)
            }

            Image(systemName: iconName)
                .font(.title2)
                .foregroundStyle(iconColor)
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    if display.isMain {
                        BadgeView(text: locale.t("badge_main"), color: .blue)
                    } else if display.isActive && !display.isVirtual && !display.isMirrored {
                        Button {
                            viewModel.setAsMainDisplay(display)
                        } label: {
                            BadgeView(text: locale.t("badge_set_main"), color: .secondary)
                        }
                        .buttonStyle(.borderless)
                        .disabled(viewModel.isBusy)
                    }
                    Text(verbatim: display.name)
                        .font(.callout)
                        .fontWeight(.medium)
                        .foregroundStyle(display.isActive ? .primary : .secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(Text(verbatim: display.name))
                    if display.isVirtual {
                        BadgeView(text: locale.t("badge_virtual"), color: .purple)
                    }
                    if !display.isActive {
                        BadgeView(text: locale.t("badge_disabled"), color: .orange)
                    }
                    if display.isMirrored {
                        BadgeView(
                            text: locale.t("badge_mirror_of_format", viewModel.displayName(for: display.mirroredToDisplayID)),
                            color: .teal
                        )
                    }
                }
                if !display.isPlaceholder {
                    modeMenu
                }
            }
            // The name column claims width before the spacer and the trailing
            // controls, so names only truncate when the row is truly full.
            .layoutPriority(1)

            Spacer(minLength: 4)

            // Global on/off shortcut. Needs a UUID: that is what it is saved under.
            if display.uuid != nil {
                Button {
                    showingShortcut.toggle()
                } label: {
                    if let hotKey = viewModel.hotKey(for: display) {
                        KeyHintView(text: hotKey.displayString)
                    } else {
                        Image(systemName: "keyboard")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.borderless)
                .fixedSize()
                .help(shortcutHelp)
                .popover(isPresented: $showingShortcut, arrowEdge: .bottom) {
                    DisplayShortcutView(display: display)
                        .environment(viewModel)
                        .environment(locale)
                }
            }

            // Mirror onto main / stop mirroring: a separate, reversible state
            // from on/off. Physical displays only: a virtual display as a mirror
            // slave crashes the window server. Needs another display to mirror onto.
            if display.isActive && !display.isVirtual {
                Button {
                    viewModel.toggleMirror(display)
                } label: {
                    Image(systemName: display.isMirrored ? "rectangle.on.rectangle.fill" : "rectangle.on.rectangle")
                        .font(.callout)
                        .foregroundStyle(display.isMirrored ? .teal : .secondary)
                }
                .buttonStyle(.borderless)
                .help(locale.t(display.isMirrored ? "unmirror_button_help" : "mirror_button_help"))
                .disabled(viewModel.isBusy || (!display.isMirrored && viewModel.activeDisplays.count < 2))
            }

            // Enable/Disable toggle
            Toggle("", isOn: Binding(
                get: { display.isActive },
                set: { _ in viewModel.toggleDisplay(display) }
            ))
            .toggleStyle(.switch)
            .controlSize(.mini)
            .labelsHidden()
            .disabled(viewModel.isBusy || (display.isActive && viewModel.activeDisplays.count <= 1))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color(nsColor: .controlBackgroundColor).opacity(display.isActive ? 0.5 : 0.25))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .padding(.horizontal, 8)
        .opacity(display.isActive ? 1.0 : 0.7)
    }

    /// Resolution and zoom picker. The caption of the row is the menu: sizes
    /// grouped as Retina ("looks like", HiDPI) and native, largest first; a size
    /// with several refresh rates opens a submenu, otherwise it applies directly
    /// keeping the current rate when offered.
    @ViewBuilder
    private var modeMenu: some View {
        let groups = display.modeGroups
        let hidpi = groups.filter { $0.isHiDPI }
        let native = groups.filter { !$0.isHiDPI }
        Menu {
            if !hidpi.isEmpty {
                Section(locale.t("mode_section_hidpi")) {
                    ForEach(hidpi) { group in modeItem(group) }
                }
            }
            if !native.isEmpty {
                Section(locale.t("mode_section_native")) {
                    ForEach(native) { group in modeItem(group) }
                }
            }
        } label: {
            HStack(spacing: 3) {
                Text(verbatim: display.currentMode.localizedResolutionString(locale))
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 8, weight: .semibold))
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(viewModel.isBusy || !display.isActive || display.isMirrored || groups.isEmpty)
        .help(locale.t("mode_menu_help"))
    }

    @ViewBuilder
    private func modeItem(_ group: ModeGroup) -> some View {
        let isCurrent = group.width == display.currentMode.width
            && group.height == display.currentMode.height
            && group.isHiDPI == display.currentMode.isHiDPI
        if group.modes.count > 1 {
            Menu {
                ForEach(group.modes) { mode in
                    Button {
                        viewModel.changeResolution(of: display, to: mode)
                    } label: {
                        if mode == display.currentMode {
                            Label(mode.localizedRefreshRate(locale), systemImage: "checkmark")
                        } else {
                            Text(verbatim: mode.localizedRefreshRate(locale))
                        }
                    }
                }
            } label: {
                if isCurrent {
                    Label(group.sizeString, systemImage: "checkmark")
                } else {
                    Text(verbatim: group.sizeString)
                }
            }
        } else {
            Button {
                viewModel.changeResolution(of: display, to: group.preferredMode(near: display.currentMode))
            } label: {
                if isCurrent {
                    Label(group.sizeString, systemImage: "checkmark")
                } else {
                    Text(verbatim: group.sizeString)
                }
            }
        }
    }

    private var shortcutHelp: String {
        let help = locale.t("shortcut_button_help")
        guard let hotKey = viewModel.hotKey(for: display) else { return help }
        return "\(hotKey.displayString) — \(help)"
    }

    private var iconName: String {
        if display.isVirtual { return "rectangle.dashed" }
        if display.isBuiltIn { return "laptopcomputer" }
        return "display"
    }

    private var iconColor: Color {
        if !display.isActive { return .gray }
        if display.isVirtual { return .purple }
        return .blue
    }
}

struct BadgeView: View {
    let text: String
    let color: Color

    var body: some View {
        Text(verbatim: text)
            .font(.caption2)
            .fontWeight(.medium)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(color.opacity(0.15))
            .foregroundStyle(color)
            .clipShape(Capsule())
            .lineLimit(1)
            .fixedSize()
    }
}

/// A recorded shortcut drawn like a small keycap, so it sits in the row the
/// same way the keyboard icon does instead of as loose text.
struct KeyHintView: View {
    let text: String

    var body: some View {
        Text(verbatim: text)
            .font(.system(size: 10, weight: .medium, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.5)
            )
    }
}
