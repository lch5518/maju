import CoreAudio
import Foundation
import MajuCore

/// CoreAudio 입력 장치 정보.
public struct AudioInputDevice: Identifiable, Hashable, Sendable {
    public enum Transport: String, Sendable {
        case builtIn, usb, bluetooth, aggregate, virtual, continuity, other

        public var label: String { label(in: AppLanguage.active) }

        public func label(in lang: AppLanguage) -> String {
            switch self {
            case .builtIn: lang.t("내장", "Built-in")
            case .usb: "USB"
            case .bluetooth: "Bluetooth"
            case .aggregate: lang.t("통합 장치", "Aggregate")
            case .virtual: lang.t("가상 장치", "Virtual")
            case .continuity: lang.t("iPhone (연속성)", "iPhone (Continuity)")
            case .other: lang.t("기타", "Other")
            }
        }

        public var symbol: String {
            switch self {
            case .builtIn: "laptopcomputer"
            case .usb: "cable.connector"
            case .bluetooth: "airpodspro"
            case .aggregate: "square.stack.3d.up"
            case .virtual: "waveform.badge.magnifyingglass"
            case .continuity: "iphone"
            case .other: "mic"
            }
        }
    }

    /// 장치 UID (재부팅 후에도 유지되는 식별자) — 선택 저장에 사용.
    public let id: String
    public let objectID: AudioObjectID
    public let name: String
    public let transport: Transport
    public let sampleRate: Double
    public let channels: Int

    /// "USB · 48 kHz · 2채널" / "USB · 48 kHz · 2 ch"
    public var routeDescription: String { routeDescription(in: AppLanguage.active) }

    public func routeDescription(in lang: AppLanguage) -> String {
        let khz = sampleRate >= 1000 ? String(format: "%.1f kHz", sampleRate / 1000).replacingOccurrences(of: ".0 ", with: " ") : "? kHz"
        return "\(transport.label(in: lang)) · \(khz) · \(lang.t("\(channels)채널", "\(channels) ch"))"
    }
}

public enum AudioDeviceCatalog {
    public static func inputDevices() -> [AudioInputDevice] {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr,
              size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids) == noErr
        else { return [] }
        return ids.compactMap(device(for:)).sorted { lhs, rhs in
            if (lhs.transport == .builtIn) != (rhs.transport == .builtIn) { return lhs.transport == .builtIn }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    public static func defaultInputDevice() -> AudioInputDevice? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var id = AudioObjectID(0)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id) == noErr,
              id != 0 else { return nil }
        return device(for: id)
    }

    public static func device(uid: String) -> AudioInputDevice? {
        inputDevices().first { $0.id == uid }
    }

    static func device(for id: AudioObjectID) -> AudioInputDevice? {
        let channels = inputChannelCount(id)
        guard channels > 0, let uid = stringProperty(id, kAudioDevicePropertyDeviceUID) else { return nil }
        let name = stringProperty(id, kAudioObjectPropertyName) ?? L("알 수 없는 장치", "Unknown Device")
        return AudioInputDevice(id: uid, objectID: id, name: name, transport: transport(id),
                                sampleRate: nominalRate(id), channels: channels)
    }

    static func inputChannelCount(_ id: AudioObjectID) -> Int {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamConfiguration,
                                                 mScope: kAudioObjectPropertyScopeInput,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, raw) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    static func stringProperty(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr,
              let s = value?.takeRetainedValue() else { return nil }
        return s as String
    }

    static func nominalRate(_ id: AudioObjectID) -> Double {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyNominalSampleRate,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var rate = Float64(0)
        var size = UInt32(MemoryLayout<Float64>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &rate) == noErr else { return 0 }
        return rate
    }

    static func transport(_ id: AudioObjectID) -> AudioInputDevice.Transport {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyTransportType,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var type = UInt32(0)
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &type) == noErr else { return .other }
        switch type {
        case kAudioDeviceTransportTypeBuiltIn: return .builtIn
        case kAudioDeviceTransportTypeUSB: return .usb
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return .bluetooth
        case kAudioDeviceTransportTypeAggregate, kAudioDeviceTransportTypeAutoAggregate: return .aggregate
        case kAudioDeviceTransportTypeVirtual: return .virtual
        case kAudioDeviceTransportTypeContinuityCaptureWired, kAudioDeviceTransportTypeContinuityCaptureWireless:
            return .continuity
        default: return .other
        }
    }
}

/// 장치 목록/기본 입력 변경 감지. 해제(invalidate) 시 리스너를 제거합니다.
public final class AudioDeviceMonitor: @unchecked Sendable {
    private let queue = DispatchQueue(label: "app.maju.device-monitor")
    private var listeners: [(AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []

    public init(onChange: @escaping @Sendable () -> Void) {
        for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultInputDevice] {
            var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                     mElement: kAudioObjectPropertyElementMain)
            let block: AudioObjectPropertyListenerBlock = { _, _ in onChange() }
            if AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, queue, block) == noErr {
                listeners.append((address, block))
            }
        }
    }

    public func invalidate() {
        for (address, block) in listeners {
            var a = address
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &a, queue, block)
        }
        listeners.removeAll()
    }

    deinit { invalidate() }
}
