import AppKit
import Carbon
import os

public enum HotKeyAction: Sendable, Equatable {
    case switchToIndex(Int)
    case cycleNext
}

@MainActor
public final class GlobalHotKeyManager {
    private final class CallbackBox: @unchecked Sendable {
        private let active = OSAllocatedUnfairLock(initialState: true)
        nonisolated(unsafe) weak var manager: GlobalHotKeyManager?

        init(manager: GlobalHotKeyManager) {
            self.manager = manager
        }

        var isActive: Bool {
            active.withLock { $0 }
        }

        func invalidate() {
            active.withLock { $0 = false }
            manager = nil
        }
    }

    private static let hotKeySignature: OSType = 0x43414252 // "CABR"
    private static let cycleNextHotKeyID: UInt32 = 10
    private static let numberKeyCodes: [UInt32] = [
        UInt32(kVK_ANSI_1),
        UInt32(kVK_ANSI_2),
        UInt32(kVK_ANSI_3),
        UInt32(kVK_ANSI_4),
        UInt32(kVK_ANSI_5),
        UInt32(kVK_ANSI_6),
        UInt32(kVK_ANSI_7),
        UInt32(kVK_ANSI_8),
        UInt32(kVK_ANSI_9)
    ]

    public var onAction: ((HotKeyAction) -> Void)?
    public private(set) var isRegistered: Bool = false

    nonisolated(unsafe) private var eventHandlerRef: EventHandlerRef?
    nonisolated(unsafe) private var hotKeyRefs: [EventHotKeyRef] = []
    nonisolated(unsafe) private var callbackContextPtr: UnsafeMutableRawPointer?

    public init(onAction: ((HotKeyAction) -> Void)? = nil) {
        self.onAction = onAction
    }

    deinit {
        tearDownCarbonRegistration()
    }

    public func setEnabled(_ enabled: Bool) {
        if enabled {
            registerDefaultHotKeys()
        } else {
            unregisterAll()
        }
    }

    public func registerDefaultHotKeys() {
        unregisterAll()

        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let box = CallbackBox(manager: self)
        let unmanaged = Unmanaged.passRetained(box)
        let userData = unmanaged.toOpaque()

        var installedHandler: EventHandlerRef?
        let installStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            Self.carbonHotKeyCallback,
            1,
            &eventSpec,
            userData,
            &installedHandler
        )

        guard installStatus == noErr, let installedHandler else {
            unmanaged.release()
            isRegistered = false
            return
        }

        eventHandlerRef = installedHandler
        callbackContextPtr = userData

        let modifiers = UInt32(controlKey | optionKey | cmdKey)
        var registeredRefs: [EventHotKeyRef] = []

        for (offset, keyCode) in Self.numberKeyCodes.enumerated() {
            let indexID = UInt32(offset + 1)
            let hotKeyID = EventHotKeyID(signature: Self.hotKeySignature, id: indexID)
            var hotKeyRef: EventHotKeyRef?
            let status = RegisterEventHotKey(
                keyCode,
                modifiers,
                hotKeyID,
                GetApplicationEventTarget(),
                0,
                &hotKeyRef
            )
            if status == noErr, let hotKeyRef {
                registeredRefs.append(hotKeyRef)
            }
        }

        let cycleID = EventHotKeyID(signature: Self.hotKeySignature, id: Self.cycleNextHotKeyID)
        var cycleRef: EventHotKeyRef?
        let cycleStatus = RegisterEventHotKey(
            UInt32(kVK_ANSI_N),
            modifiers,
            cycleID,
            GetApplicationEventTarget(),
            0,
            &cycleRef
        )
        if cycleStatus == noErr, let cycleRef {
            registeredRefs.append(cycleRef)
        }

        hotKeyRefs = registeredRefs
        isRegistered = !registeredRefs.isEmpty
        if !isRegistered {
            tearDownCarbonRegistration()
        }
    }

    public func unregisterAll() {
        tearDownCarbonRegistration()
        isRegistered = false
    }

    private func dispatchAction(_ action: HotKeyAction) {
        onAction?(action)
    }

    nonisolated private func tearDownCarbonRegistration() {
        for hotKeyRef in hotKeyRefs {
            UnregisterEventHotKey(hotKeyRef)
        }
        hotKeyRefs.removeAll()

        if let handlerRef = eventHandlerRef {
            RemoveEventHandler(handlerRef)
            eventHandlerRef = nil
        }

        if let ptr = callbackContextPtr {
            callbackContextPtr = nil
            let box = Unmanaged<CallbackBox>.fromOpaque(ptr).takeRetainedValue()
            box.invalidate()
            DispatchQueue.main.async {
                withExtendedLifetime(box) {}
            }
        }
    }

    private static let carbonHotKeyCallback: EventHandlerUPP = { _, eventRef, userData in
        guard let eventRef, let userData else {
            return OSStatus(eventNotHandledErr)
        }

        let box = Unmanaged<CallbackBox>.fromOpaque(userData).takeUnretainedValue()
        guard box.isActive else {
            return OSStatus(eventNotHandledErr)
        }

        var hotKeyID = EventHotKeyID()
        let status = GetEventParameter(
            eventRef,
            EventParamName(kEventParamDirectObject),
            EventParamType(typeEventHotKeyID),
            nil,
            MemoryLayout<EventHotKeyID>.size,
            nil,
            &hotKeyID
        )
        guard status == noErr, hotKeyID.signature == GlobalHotKeyManager.hotKeySignature else {
            return OSStatus(eventNotHandledErr)
        }

        let action: HotKeyAction
        switch hotKeyID.id {
        case 1...9:
            action = .switchToIndex(Int(hotKeyID.id))
        case GlobalHotKeyManager.cycleNextHotKeyID:
            action = .cycleNext
        default:
            return OSStatus(eventNotHandledErr)
        }

        Task { @MainActor in
            guard box.isActive else { return }
            box.manager?.dispatchAction(action)
        }
        return noErr
    }
}
