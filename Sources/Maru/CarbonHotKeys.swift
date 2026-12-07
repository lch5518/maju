import Carbon.HIToolbox
import Foundation

/// Carbon 전역 단축키 등록 (`RegisterEventHotKey`, `kEventHotKeyExclusive`).
///
/// - 프로세스에 하나뿐입니다(`shared`). 이벤트 처리기는 처음 등록할 때 한 번 설치하고, 조합은 한 번에 하나만 등록합니다.
/// - 단축키 이벤트는 앱이 활성화되지 않은 채로 전달됩니다. 여기서는 앱을 활성화하거나 창을 열지 않습니다.
/// - 실측(macOS 27.2): 독점 등록은 다른 앱의 *독점* 등록과만 충돌합니다(eventHotKeyExistsErr, -9878).
///   다른 앱이 독점이 아닌 방식으로 같은 조합을 등록해 두었으면 둘 다 등록되므로 macOS 가 알려 주지 않습니다.
@MainActor
final class CarbonHotKeyRegistrar: HotKeyRegistrar {
    static let shared = CarbonHotKeyRegistrar()
    /// 'MARU'
    nonisolated static let signature: OSType = 0x4D41_5255

    var onEvent: ((HotKeyEvent) -> Void)?

    private var handler: EventHandlerRef?
    private var current: (ref: EventHotKeyRef, id: UInt32)?
    private var nextID: UInt32 = 0

    private init() {}

    func register(_ combo: HotKeyCombo) -> HotKeyRegistration {
        unregister()
        if handler == nil {
            var types = [
                EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
            ]
            var ref: EventHandlerRef?
            let status = InstallEventHandler(GetApplicationEventTarget(), carbonHotKeyHandler, types.count, &types, nil, &ref)
            guard status == noErr, let ref else { return .failed(status) }
            handler = ref
        }
        nextID &+= 1
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(combo.keyCode, combo.modifiers,
                                         EventHotKeyID(signature: Self.signature, id: nextID),
                                         GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &ref)
        switch status {
        case noErr:
            guard let ref else { return .failed(status) }
            current = (ref, nextID)
            return .registered
        case OSStatus(eventHotKeyExistsErr):
            return .occupied
        default:
            return .failed(status)
        }
    }

    func unregister() {
        guard let current else { return }
        UnregisterEventHotKey(current.ref)
        self.current = nil
    }

    /// 앱 종료 때: 조합과 이벤트 처리기를 모두 풉니다.
    func removeHandler() {
        unregister()
        if let handler { RemoveEventHandler(handler) }
        handler = nil
    }

    fileprivate func deliver(id: UInt32, kind: UInt32) {
        // 지금 등록한 조합의 이벤트만 (바꾸기 직전 조합의 늦은 이벤트는 무시).
        guard let current, current.id == id else { return }
        switch kind {
        case UInt32(kEventHotKeyPressed): onEvent?(.pressed)
        case UInt32(kEventHotKeyReleased): onEvent?(.released)
        default: break
        }
    }
}

/// Carbon 이벤트 처리기. 응용 프로그램 이벤트 대상은 주 스레드의 이벤트 루프에서 불립니다.
private func carbonHotKeyHandler(_ call: EventHandlerCallRef?, _ event: EventRef?, _ data: UnsafeMutableRawPointer?) -> OSStatus {
    guard let event else { return OSStatus(eventNotHandledErr) }
    var hotKey = EventHotKeyID()
    let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                   nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKey)
    guard status == noErr, hotKey.signature == CarbonHotKeyRegistrar.signature else { return OSStatus(eventNotHandledErr) }
    let id = hotKey.id
    let kind = GetEventKind(event)
    if Thread.isMainThread {
        MainActor.assumeIsolated { CarbonHotKeyRegistrar.shared.deliver(id: id, kind: kind) }
    } else {
        DispatchQueue.main.async { CarbonHotKeyRegistrar.shared.deliver(id: id, kind: kind) }
    }
    return noErr
}
