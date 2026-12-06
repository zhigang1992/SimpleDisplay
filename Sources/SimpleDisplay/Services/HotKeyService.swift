import AppKit
import Carbon.HIToolbox
import os

private let logger = Logger(subsystem: "app.simpledisplay", category: "HotKeys")

/// A global keyboard shortcut: a virtual key code plus Carbon modifier mask,
/// with the key's label captured when it was recorded (for display only).
struct DisplayHotKey: Codable, Equatable {
    let keyCode: UInt32
    let carbonModifiers: UInt32
    let keyLabel: String

    /// "⌃⌥⌘H", in the order macOS menus use.
    var displayString: String {
        var s = ""
        if carbonModifiers & UInt32(controlKey) != 0 { s += "⌃" }
        if carbonModifiers & UInt32(optionKey) != 0 { s += "⌥" }
        if carbonModifiers & UInt32(shiftKey) != 0 { s += "⇧" }
        if carbonModifiers & UInt32(cmdKey) != 0 { s += "⌘" }
        return s + keyLabel
    }

    /// Builds a shortcut from a key-down event, or nil when the combination is
    /// not usable as a global shortcut: it needs ⌘, ⌃ or ⌥ (⇧ alone would
    /// swallow ordinary typing), except for the function keys.
    init?(event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var mods: UInt32 = 0
        if flags.contains(.command) { mods |= UInt32(cmdKey) }
        if flags.contains(.option) { mods |= UInt32(optionKey) }
        if flags.contains(.control) { mods |= UInt32(controlKey) }
        if flags.contains(.shift) { mods |= UInt32(shiftKey) }
        let code = event.keyCode
        let isFunctionKey = Self.functionKeyLabels[code] != nil
        guard isFunctionKey || mods & UInt32(cmdKey | optionKey | controlKey) != 0 else { return nil }
        let label = Self.label(for: code, event: event)
        guard !label.isEmpty else { return nil }
        keyCode = UInt32(code)
        carbonModifiers = mods
        keyLabel = label
    }

    private static func label(for code: UInt16, event: NSEvent) -> String {
        if let special = functionKeyLabels[code] ?? specialKeyLabels[code] { return special }
        // The key's base character on the current layout, ignoring ⌥/⇧ which
        // would otherwise turn "h" into "˙" or "1" into "!".
        let chars = event.characters(byApplyingModifiers: []) ?? event.charactersIgnoringModifiers ?? ""
        return chars.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    private static let functionKeyLabels: [UInt16: String] = [
        UInt16(kVK_F1): "F1", UInt16(kVK_F2): "F2", UInt16(kVK_F3): "F3", UInt16(kVK_F4): "F4",
        UInt16(kVK_F5): "F5", UInt16(kVK_F6): "F6", UInt16(kVK_F7): "F7", UInt16(kVK_F8): "F8",
        UInt16(kVK_F9): "F9", UInt16(kVK_F10): "F10", UInt16(kVK_F11): "F11", UInt16(kVK_F12): "F12",
        UInt16(kVK_F13): "F13", UInt16(kVK_F14): "F14", UInt16(kVK_F15): "F15", UInt16(kVK_F16): "F16",
        UInt16(kVK_F17): "F17", UInt16(kVK_F18): "F18", UInt16(kVK_F19): "F19", UInt16(kVK_F20): "F20",
    ]

    private static let specialKeyLabels: [UInt16: String] = [
        UInt16(kVK_Space): "Space", UInt16(kVK_Return): "↩", UInt16(kVK_Tab): "⇥",
        UInt16(kVK_LeftArrow): "←", UInt16(kVK_RightArrow): "→",
        UInt16(kVK_UpArrow): "↑", UInt16(kVK_DownArrow): "↓",
        UInt16(kVK_Home): "↖", UInt16(kVK_End): "↘",
        UInt16(kVK_PageUp): "⇞", UInt16(kVK_PageDown): "⇟",
        UInt16(kVK_ForwardDelete): "⌦",
    ]
}

/// Per-display shortcuts, keyed by display UUID (CGDisplayCreateUUIDFromDisplayID,
/// stable per vendor/model/serial), the same identity the on/off state uses.
@MainActor
final class DisplayHotKeyStore {
    private let key = "com.simpledisplay.displayHotKeys"

    func load() -> [String: DisplayHotKey] {
        guard let data = UserDefaults.standard.data(forKey: key) else { return [:] }
        do {
            return try JSONDecoder().decode([String: DisplayHotKey].self, from: data)
        } catch {
            logger.error("Failed to decode display shortcuts: \(error.localizedDescription)")
            return [:]
        }
    }

    func save(_ hotKeys: [String: DisplayHotKey]) {
        do {
            UserDefaults.standard.set(try JSONEncoder().encode(hotKeys), forKey: key)
        } catch {
            logger.error("Failed to encode display shortcuts: \(error.localizedDescription)")
        }
    }
}

/// Registers system-wide hotkeys through Carbon's `RegisterEventHotKey`, which
/// works while the app is in the background and needs no Accessibility
/// permission. Each registration carries an opaque tag (here a display UUID)
/// that `onPress` receives.
@MainActor
final class HotKeyCenter {
    static let shared = HotKeyCenter()

    var onPress: ((String) -> Void)?

    private var refs: [String: EventHotKeyRef] = [:]
    private var tagsByID: [UInt32: String] = [:]
    private var nextID: UInt32 = 1
    private var handlerInstalled = false

    private init() {}

    /// Registers `hotKey` under `tag`, replacing any previous one for that tag.
    /// Returns false when macOS refuses it, typically because another app
    /// already owns the combination.
    @discardableResult
    func register(_ hotKey: DisplayHotKey, tag: String) -> Bool {
        installHandlerIfNeeded()
        unregister(tag: tag)
        let id = nextID
        nextID += 1
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            hotKey.keyCode, hotKey.carbonModifiers,
            EventHotKeyID(signature: hotKeySignature, id: id),
            GetApplicationEventTarget(), 0, &ref
        )
        guard status == noErr, let ref else {
            logger.warning("Could not register shortcut \(hotKey.displayString, privacy: .public) (status \(status))")
            return false
        }
        refs[tag] = ref
        tagsByID[id] = tag
        logger.info("Registered shortcut \(hotKey.displayString, privacy: .public) for display \(tag, privacy: .public)")
        return true
    }

    func unregister(tag: String) {
        guard let ref = refs.removeValue(forKey: tag) else { return }
        UnregisterEventHotKey(ref)
        tagsByID = tagsByID.filter { $0.value != tag }
    }

    func unregisterAll() {
        for tag in Array(refs.keys) { unregister(tag: tag) }
    }

    fileprivate func fire(id: UInt32) {
        guard let tag = tagsByID[id] else { return }
        onPress?(tag)
    }

    private func installHandlerIfNeeded() {
        guard !handlerInstalled else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(), hotKeyEventHandler, 1, &spec, nil, nil)
        if status == noErr {
            handlerInstalled = true
        } else {
            logger.error("InstallEventHandler failed (status \(status))")
        }
    }
}

/// 'SDHK', tags our registrations in the shared Carbon event stream.
private let hotKeySignature: OSType = 0x5344_484B

private func hotKeyEventHandler(_: EventHandlerCallRef?, _ event: EventRef?, _: UnsafeMutableRawPointer?) -> OSStatus {
    guard let event else { return OSStatus(eventNotHandledErr) }
    var hotKeyID = EventHotKeyID()
    let status = GetEventParameter(
        event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
        nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID
    )
    guard status == noErr, hotKeyID.signature == hotKeySignature else {
        return OSStatus(eventNotHandledErr)
    }
    let id = hotKeyID.id
    // Run the action on the next main-loop turn, outside the Carbon dispatch.
    Task { @MainActor in HotKeyCenter.shared.fire(id: id) }
    return noErr
}
