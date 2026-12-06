import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Popover that records the global shortcut turning one display on and off.
struct DisplayShortcutView: View {
    @Environment(DisplayManagerViewModel.self) private var viewModel
    @Environment(LocaleManager.self) private var locale
    let display: DisplayInfo

    @State private var isRecording = false
    @State private var monitor: Any?
    @State private var message: String?

    var body: some View {
        let current = viewModel.hotKey(for: display)
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: locale.t("shortcut_title"))
                .font(.headline)
            Text(verbatim: locale.t("shortcut_description_format", display.name))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Button {
                    isRecording ? stopRecording() : startRecording()
                } label: {
                    Text(verbatim: isRecording
                         ? locale.t("shortcut_recording")
                         : (current?.displayString ?? locale.t("shortcut_record")))
                        .font(current != nil && !isRecording ? .body.monospaced() : .body)
                        .frame(minWidth: 150)
                }
                .controlSize(.large)

                if current != nil && !isRecording {
                    Button {
                        _ = viewModel.setHotKey(nil, for: display)
                        message = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .help(locale.t("shortcut_clear"))
                }
            }

            if let message {
                Text(verbatim: message)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            } else if isRecording {
                Text(verbatim: locale.t("shortcut_recording_hint"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(width: 260)
        .onDisappear { stopRecording() }
    }

    private func startRecording() {
        guard !isRecording else { return }
        message = nil
        isRecording = true
        viewModel.suspendHotKeys(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            handle(event)
            return nil
        }
    }

    private func stopRecording() {
        guard isRecording else { return }
        isRecording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        viewModel.suspendHotKeys(false)
    }

    private func handle(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if flags.isEmpty {
            switch Int(event.keyCode) {
            case kVK_Escape:
                stopRecording()
                return
            case kVK_Delete, kVK_ForwardDelete:
                stopRecording()
                _ = viewModel.setHotKey(nil, for: display)
                return
            default:
                break
            }
        }
        guard let hotKey = DisplayHotKey(event: event) else {
            message = locale.t("shortcut_needs_modifier")
            return
        }
        // Re-register the other displays' shortcuts before checking this one,
        // so a clash with another app is detected against the live set.
        stopRecording()
        switch viewModel.setHotKey(hotKey, for: display) {
        case .success:
            message = nil
        case .failure(.usedByDisplay(let name)):
            message = locale.t("shortcut_in_use_display_format", hotKey.displayString, name)
        case .failure(.unavailable):
            message = locale.t("shortcut_unavailable_format", hotKey.displayString)
        }
    }
}
