import AppKit
import Carbon.HIToolbox

struct ShortcutDefinition: Identifiable, Codable, Hashable {
    let id: UUID
    var keyCode: UInt32?
    var modifiers: UInt32
    var prefill: String

    init(id: UUID = UUID(), keyCode: UInt32? = nil, modifiers: UInt32 = 0, prefill: String = "") {
        self.id = id
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.prefill = prefill
    }

    static let defaultLauncher = ShortcutDefinition(keyCode: UInt32(kVK_Space), modifiers: UInt32(cmdKey))
    static let defaultScripts = ShortcutDefinition(keyCode: UInt32(kVK_ANSI_S), modifiers: UInt32(optionKey), prefill: "scripts")
    static let defaultWhiteboard = ShortcutDefinition(keyCode: UInt32(kVK_ANSI_B), modifiers: UInt32(optionKey), prefill: "board")
    static let defaultScreenshot = ShortcutDefinition(keyCode: UInt32(kVK_ANSI_A), modifiers: UInt32(optionKey), prefill: "shot")

    var displayText: String {
        guard let keyCode else { return "录制快捷键" }
        return Self.modifierText(modifiers) + Self.keyText(keyCode)
    }

    var isRegisterable: Bool {
        keyCode != nil && !prefill.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    static func carbonModifiers(for flags: NSEvent.ModifierFlags) -> UInt32 {
        var result: UInt32 = 0
        if flags.contains(.command) { result |= UInt32(cmdKey) }
        if flags.contains(.shift) { result |= UInt32(shiftKey) }
        if flags.contains(.option) { result |= UInt32(optionKey) }
        if flags.contains(.control) { result |= UInt32(controlKey) }
        return result
    }

    static func hasGlobalModifier(_ modifiers: UInt32) -> Bool {
        modifiers & UInt32(cmdKey | optionKey | controlKey) != 0
    }

    private static func modifierText(_ modifiers: UInt32) -> String {
        var text = ""
        if modifiers & UInt32(controlKey) != 0 { text += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { text += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { text += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { text += "⌘" }
        return text
    }

    private static func keyText(_ keyCode: UInt32) -> String {
        let labels: [UInt32: String] = [
            UInt32(kVK_Space): "Space", UInt32(kVK_Return): "↩", UInt32(kVK_Tab): "⇥",
            UInt32(kVK_Delete): "⌫", UInt32(kVK_Escape): "Esc",
            UInt32(kVK_ANSI_A): "A", UInt32(kVK_ANSI_B): "B", UInt32(kVK_ANSI_C): "C",
            UInt32(kVK_ANSI_D): "D", UInt32(kVK_ANSI_E): "E", UInt32(kVK_ANSI_F): "F",
            UInt32(kVK_ANSI_G): "G", UInt32(kVK_ANSI_H): "H", UInt32(kVK_ANSI_I): "I",
            UInt32(kVK_ANSI_J): "J", UInt32(kVK_ANSI_K): "K", UInt32(kVK_ANSI_L): "L",
            UInt32(kVK_ANSI_M): "M", UInt32(kVK_ANSI_N): "N", UInt32(kVK_ANSI_O): "O",
            UInt32(kVK_ANSI_P): "P", UInt32(kVK_ANSI_Q): "Q", UInt32(kVK_ANSI_R): "R",
            UInt32(kVK_ANSI_S): "S", UInt32(kVK_ANSI_T): "T", UInt32(kVK_ANSI_U): "U",
            UInt32(kVK_ANSI_V): "V", UInt32(kVK_ANSI_W): "W", UInt32(kVK_ANSI_X): "X",
            UInt32(kVK_ANSI_Y): "Y", UInt32(kVK_ANSI_Z): "Z",
            UInt32(kVK_ANSI_0): "0", UInt32(kVK_ANSI_1): "1", UInt32(kVK_ANSI_2): "2",
            UInt32(kVK_ANSI_3): "3", UInt32(kVK_ANSI_4): "4", UInt32(kVK_ANSI_5): "5",
            UInt32(kVK_ANSI_6): "6", UInt32(kVK_ANSI_7): "7", UInt32(kVK_ANSI_8): "8", UInt32(kVK_ANSI_9): "9"
        ]
        return labels[keyCode] ?? "键 \(keyCode)"
    }
}

struct GlobalShortcutRegistration {
    let id: UInt32
    let keyCode: UInt32
    let modifiers: UInt32
}

final class GlobalShortcut {
    var onPress: ((UInt32) -> Void)?
    private var hotKeyRefs: [UInt32: EventHotKeyRef] = [:]
    private let handler: EventHandlerUPP
    private var handlerRef: EventHandlerRef?

    init() {
        handler = { _, event, userData in
            guard let event, let userData else { return noErr }
            var hotKeyID = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            let shortcut = Unmanaged<GlobalShortcut>.fromOpaque(userData).takeUnretainedValue()
            shortcut.onPress?(hotKeyID.id)
            return noErr
        }
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), handler, 1, &eventType,
                            Unmanaged.passUnretained(self).toOpaque(), &handlerRef)
    }

    @discardableResult
    func register(_ registrations: [GlobalShortcutRegistration]) -> Set<UInt32> {
        unregisterAll()
        var failed = Set<UInt32>()
        for registration in registrations {
            let eventID = EventHotKeyID(signature: OSType(0x50415353), id: registration.id) // PASS
            var reference: EventHotKeyRef?
            if RegisterEventHotKey(registration.keyCode, registration.modifiers, eventID,
                                   GetApplicationEventTarget(), 0, &reference) == noErr,
               let reference {
                hotKeyRefs[registration.id] = reference
            } else {
                failed.insert(registration.id)
            }
        }
        return failed
    }

    private func unregisterAll() {
        for reference in hotKeyRefs.values { UnregisterEventHotKey(reference) }
        hotKeyRefs.removeAll()
    }

    deinit {
        unregisterAll()
        if let handlerRef { RemoveEventHandler(handlerRef) }
    }
}
