import Carbon
import ShotCore

/// グローバルショートカット。Carbon の RegisterEventHotKey を使うので、
/// 「入力監視」の許可は要らない。
final class HotKeyCenter {
    static let shared = HotKeyCenter()

    private struct Registration {
        var shortcut: KeyShortcut
        var handler: () -> Void
        var ref: EventHotKeyRef?
    }

    private var registrations: [UInt32: Registration] = [:]
    private var handlerInstalled = false
    private var suspended = false
    private let signature: OSType = 0x5348_4F54  // "SHOT"

    private init() {}

    func register(id: UInt32, shortcut: KeyShortcut, handler: @escaping () -> Void) {
        installHandlerIfNeeded()
        unregister(id: id)
        var registration = Registration(shortcut: shortcut, handler: handler, ref: nil)
        if !suspended {
            registration.ref = makeRef(id: id, shortcut: shortcut)
        }
        registrations[id] = registration
    }

    func unregister(id: UInt32) {
        if let ref = registrations[id]?.ref {
            UnregisterEventHotKey(ref)
        }
        registrations[id] = nil
    }

    func unregisterAll() {
        for id in Array(registrations.keys) {
            unregister(id: id)
        }
    }

    /// ショートカットを入力している間は、既存のショートカットを一時的に外す。
    func suspend() {
        guard !suspended else { return }
        suspended = true
        for (id, registration) in registrations {
            if let ref = registration.ref { UnregisterEventHotKey(ref) }
            registrations[id]?.ref = nil
        }
    }

    func resume() {
        guard suspended else { return }
        suspended = false
        for (id, registration) in registrations {
            registrations[id]?.ref = makeRef(id: id, shortcut: registration.shortcut)
        }
    }

    private func makeRef(id: UInt32, shortcut: KeyShortcut) -> EventHotKeyRef? {
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: signature, id: id)
        let status = RegisterEventHotKey(
            shortcut.keyCode,
            shortcut.carbonModifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        if status != noErr {
            NSLog("Shot: ショートカット \(shortcut.displayString) を登録できません (\(status))")
            return nil
        }
        return ref
    }

    fileprivate func fire(id: UInt32) {
        registrations[id]?.handler()
    }

    private func installHandlerIfNeeded() {
        guard !handlerInstalled else { return }
        handlerInstalled = true
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, _ -> OSStatus in
                var hotKeyID = EventHotKeyID()
                let status = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard status == noErr else { return status }
                let id = hotKeyID.id
                DispatchQueue.main.async {
                    HotKeyCenter.shared.fire(id: id)
                }
                return noErr
            },
            1,
            &eventType,
            nil,
            nil
        )
    }
}
