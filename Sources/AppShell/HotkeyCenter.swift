import AppKit
import Carbon.HIToolbox

/// Registers global hotkeys with Carbon's `RegisterEventHotKey` (no permissions needed).
///
/// Carbon only reports duplicates within this process; another app can hold the
/// same combo. We register with `kEventHotKeyExclusive` so later apps can't take it.
@MainActor
public final class HotkeyCenter {
    public var onTrigger: ((HotkeyAction) -> Void)?

    private struct Entry {
        var hotkey: Hotkey
        var ref: EventHotKeyRef?
    }

    private static let signature: OSType = 0x534E_504C // "SNPL"
    private var entries: [HotkeyAction: Entry] = [:]
    /// Short-lived keys (Esc/Return during a scrolling capture), with IDs from 1000 up.
    private var temporary: [UInt32: (ref: EventHotKeyRef, action: @MainActor () -> Void)] = [:]
    private var nextTemporaryID: UInt32 = 1000
    private var handler: EventHandlerRef?
    private var paused = false

    public init() {}

    public var isPaused: Bool { paused }

    nonisolated public static func mapStatus(_ s: OSStatus) -> HotkeyError? {
        switch s {
        case noErr: nil
        case OSStatus(eventHotKeyExistsErr): .alreadyTaken
        default: .registrationFailed(s)
        }
    }

    /// Returns `nil` on success.
    public func register(_ hk: Hotkey, for action: HotkeyAction) -> HotkeyError? {
        if entries.contains(where: { $0.key != action && $0.value.hotkey == hk }) { return .alreadyTaken }
        unregister(action)
        installHandlerIfNeeded()
        var entry = Entry(hotkey: hk, ref: nil)
        if !paused {
            switch carbonRegister(hk, action: action) {
            case .success(let ref): entry.ref = ref
            case .failure(let error): return error
            }
        }
        entries[action] = entry
        return nil
    }

    public func unregister(_ action: HotkeyAction) {
        if let ref = entries[action]?.ref { UnregisterEventHotKey(ref) }
        entries[action] = nil
    }

    /// Grabs a key system-wide until `unregisterTemporary` (no permission needed). Returns
    /// its id, or nil if another app holds the key.
    public func registerTemporary(keyCode: UInt32, modifiers: UInt32 = 0, _ action: @escaping @MainActor () -> Void) -> UInt32? {
        installHandlerIfNeeded()
        let id = nextTemporaryID
        nextTemporaryID += 1
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(keyCode, modifiers, EventHotKeyID(signature: Self.signature, id: id), GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else { return nil }
        temporary[id] = (ref, action)
        return id
    }

    public func unregisterTemporary(_ id: UInt32) {
        if let t = temporary.removeValue(forKey: id) { UnregisterEventHotKey(t.ref) }
    }

    fileprivate func fireTemporary(_ id: UInt32) { temporary[id]?.action() }

    /// Releases every hotkey (e.g. while a shortcut recorder is listening).
    public func pauseAll() {
        guard !paused else { return }
        paused = true
        for (action, entry) in entries {
            if let ref = entry.ref { UnregisterEventHotKey(ref) }
            entries[action]?.ref = nil
        }
    }

    public func resumeAll() {
        guard paused else { return }
        paused = false
        for (action, entry) in entries {
            if case .success(let ref) = carbonRegister(entry.hotkey, action: action) {
                entries[action]?.ref = ref
            }
        }
    }

    private func carbonRegister(_ hk: Hotkey, action: HotkeyAction) -> Result<EventHotKeyRef, HotkeyError> {
        let id = EventHotKeyID(signature: Self.signature, id: Self.index(of: action))
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(hk.keyCode, hk.carbonModifiers, id, GetApplicationEventTarget(),
                                         OptionBits(kEventHotKeyExclusive), &ref)
        if let error = Self.mapStatus(status) { return .failure(error) }
        guard let ref else { return .failure(.registrationFailed(status)) }
        return .success(ref)
    }

    private static func index(of action: HotkeyAction) -> UInt32 {
        UInt32(HotkeyAction.allCases.firstIndex(of: action)!)
    }

    private func installHandlerIfNeeded() {
        guard handler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let me = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
            guard let event, let userData else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard status == noErr, id.signature == HotkeyCenter.signature else { return OSStatus(eventNotHandledErr) }
            if id.id >= 1000 {
                let tid = id.id
                MainActor.assumeIsolated { Unmanaged<HotkeyCenter>.fromOpaque(userData).takeUnretainedValue().fireTemporary(tid) }
                return noErr
            }
            guard Int(id.id) < HotkeyAction.allCases.count else { return OSStatus(eventNotHandledErr) }
            let action = HotkeyAction.allCases[Int(id.id)]
            // Carbon delivers application events on the main thread.
            MainActor.assumeIsolated {
                Unmanaged<HotkeyCenter>.fromOpaque(userData).takeUnretainedValue().onTrigger?(action)
            }
            return noErr
        }, 1, &spec, me, &handler)
    }
}

#if SNAPLINE_SELFTEST
extension HotkeyCenter {
    /// Self-test: sends the app a hot-key-pressed Carbon event for temporary key `id`, so it runs
    /// through the same installed handler as a real key press. In-process only; nothing is posted.
    func sendHotKeyEventForSelfTest(id: UInt32) -> OSStatus {
        var event: EventRef?
        var status = CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), 0,
                                 EventAttributes(kEventAttributeNone), &event)
        guard status == noErr, let event else { return status }
        defer { ReleaseEvent(event) }
        var key = EventHotKeyID(signature: Self.signature, id: id)
        status = SetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                   MemoryLayout<EventHotKeyID>.size, &key)
        guard status == noErr else { return status }
        return SendEventToEventTarget(event, GetApplicationEventTarget())
    }
}
#endif
