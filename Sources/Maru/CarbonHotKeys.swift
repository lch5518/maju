import Carbon.HIToolbox
import Foundation

/// Carbon 전역 단축키 등록 (`RegisterEventHotKey`, `kEventHotKeyExclusive`).
///
/// - 입력 모니터링·이벤트 탭·손쉬운 사용 권한이 필요 없습니다.
/// - 프로세스에 하나뿐입니다(`shared`). 이벤트 처리기는 처음 등록할 때 한 번 설치합니다.
/// - 조합을 바꿀 때 새 조합을 먼저 등록하고 성공한 뒤에 이전 조합을 풀 수 있도록, 등록 여러 개를 번호로 구분합니다.
/// - 단축키 이벤트는 앱이 활성화되지 않은 채로 전달됩니다. 여기서는 앱을 활성화하거나 창을 열지 않습니다.
/// - 실측(macOS 27.2): 독점 등록은 다른 앱의 *독점* 등록과만 충돌합니다(eventHotKeyExistsErr, -9878).
@MainActor
final class CarbonHotKeyRegistrar: HotKeyRegistrar {
    static let shared = CarbonHotKeyRegistrar()
    /// 'MARU'
    nonisolated static let signature: OSType = 0x4D41_5255

    var onEvent: ((UInt32, HotKeyEvent) -> Void)?

    private var handler: EventHandlerRef?
    private var refs: [UInt32: EventHotKeyRef] = [:]
    private var nextID: UInt32 = 0

    private init() {}

    func register(_ combo: HotKeyCombo) -> HotKeyRegistration {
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
            refs[nextID] = ref
            return .registered(nextID)
        case OSStatus(eventHotKeyExistsErr):
            return .occupied
        default:
            return .failed(status)
        }
    }

    func unregister(_ id: UInt32) {
        guard let ref = refs.removeValue(forKey: id) else { return }
        UnregisterEventHotKey(ref)
    }

    /// 앱 종료 때: 모든 조합과 이벤트 처리기를 풉니다.
    func removeAll() {
        for id in Array(refs.keys) { unregister(id) }
        if let handler { RemoveEventHandler(handler) }
        handler = nil
    }

    fileprivate func deliver(id: UInt32, kind: UInt32) {
        // 지금 등록되어 있는 번호의 이벤트만 (이미 푼 조합의 늦은 이벤트는 무시).
        guard refs[id] != nil else { return }
        switch kind {
        case UInt32(kEventHotKeyPressed): onEvent?(id, .pressed)
        case UInt32(kEventHotKeyReleased): onEvent?(id, .released)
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
