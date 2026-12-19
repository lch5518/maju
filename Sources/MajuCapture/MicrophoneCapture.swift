import AudioToolbox
import AVFoundation
import Foundation
import MajuCore

/// 선택한 마이크에서 오디오를 받아 16 kHz 모노 Float32 100 ms 조각으로 순서대로 내보냅니다.
/// 오디오는 메모리에서만 흐르며 파일로 저장하지 않습니다.
@MainActor
public final class MicrophoneCapture: AudioInput {
    public nonisolated static let targetSampleRate: Double = 16_000
    public nonisolated static let chunkFrames = 1_600 // 100 ms

    /// 실제로 열린 장치 (경로 표시용).
    public private(set) var activeDevice: AudioInputDevice?
    /// 장치 분리·전환 등 사용자에게 알릴 상태 문구.
    public var onEvent: (@MainActor (String) -> Void)?

    private var engine: AVAudioEngine?
    private var processor: ChunkProcessor?
    private var continuation: AsyncStream<AudioChunk>.Continuation?
    private var configObserver: NSObjectProtocol?
    private var requestedUID: String?
    private var restarting = false

    public init() {}

    public static var permission: AVAuthorizationStatus {
        AVCaptureDevice.authorizationStatus(for: .audio)
    }

    public static func requestPermission() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio)
        default: return false
        }
    }

    public func start(deviceUID: String?) async throws -> AsyncStream<AudioChunk> {
        stop()
        guard await Self.requestPermission() else { throw SessionError.microphoneDenied }
        // 최대 약 60초 분량만 버퍼링 (엔진이 멈춰도 메모리가 무한히 늘지 않음).
        let (stream, continuation) = AsyncStream<AudioChunk>.makeStream(bufferingPolicy: .bufferingNewest(600))
        self.continuation = continuation
        requestedUID = deviceUID
        do {
            try startEngine(continuation: continuation)
        } catch {
            stop()
            throw error
        }
        return stream
    }

    public func stop() {
        tearDownEngine()
        processor?.flush()
        processor = nil
        continuation?.finish()
        continuation = nil
        requestedUID = nil
    }

    // MARK: - 내부

    private func startEngine(continuation: AsyncStream<AudioChunk>.Continuation) throws {
        let engine = AVAudioEngine()
        let input = engine.inputNode

        var device: AudioInputDevice?
        if let uid = requestedUID {
            if let d = AudioDeviceCatalog.device(uid: uid) {
                try Self.select(d, on: input)
                device = d
            } else {
                device = AudioDeviceCatalog.defaultInputDevice()
                if let d = device {
                    onEvent?(L("선택한 마이크를 찾을 수 없어 기본 마이크(\(d.name))를 사용합니다.",
                               "Selected microphone not found; using default microphone (\(d.name))."))
                }
            }
        } else {
            device = AudioDeviceCatalog.defaultInputDevice()
        }
        guard let device else { throw SessionError.noInputDevice }

        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw SessionError.noInputDevice }

        let processor = try processor ?? ChunkProcessor(continuation: continuation)
        try processor.configure(inputFormat: format)
        self.processor = processor

        Self.installTap(on: input, format: format, processor: processor)
        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleConfigurationChange() }
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw SessionError.engine(L("마이크를 시작하지 못했습니다: \(error.localizedDescription)",
                                        "Failed to start microphone: \(error.localizedDescription)"))
        }
        self.engine = engine
        activeDevice = device
    }

    static func installTap(on node: AVAudioNode, format: AVAudioFormat, processor: ChunkProcessor) {
        // AVFAudio가 오디오 큐에서 부르므로 이 콜백은 MainActor를 상속하지 않습니다.
        node.installTap(onBus: 0, bufferSize: 4_096, format: format) { @Sendable buffer, _ in
            processor.process(buffer)
        }
    }

    private static func select(_ device: AudioInputDevice, on input: AVAudioInputNode) throws {
        guard let unit = input.audioUnit else { throw SessionError.noInputDevice }
        var id = device.objectID
        let status = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                          &id, UInt32(MemoryLayout<AudioObjectID>.size))
        guard status == noErr else {
            throw SessionError.engine(L("마이크(\(device.name))를 선택하지 못했습니다 (\(status)).",
                                        "Could not select microphone (\(device.name)) (\(status))."))
        }
    }

    private func tearDownEngine() {
        if let configObserver { NotificationCenter.default.removeObserver(configObserver) }
        configObserver = nil
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            engine.reset()
        }
        engine = nil
        activeDevice = nil
    }

    /// 장치가 분리되거나 형식이 바뀌면 같은 스트림을 유지한 채 다시 연결합니다.
    private func handleConfigurationChange() {
        guard let continuation, !restarting else { return }
        restarting = true
        defer { restarting = false }
        let previous = activeDevice?.name
        tearDownEngine()
        do {
            try startEngine(continuation: continuation)
            if let now = activeDevice?.name, now != previous {
                onEvent?(L("입력 경로가 바뀌었습니다: \(now)", "Audio input changed: \(now)"))
            }
        } catch {
            onEvent?(L("마이크 연결이 끊겼습니다. 장치를 확인한 뒤 다시 시작하세요.",
                       "Microphone disconnected. Check your device and start again."))
            stop()
        }
    }
}

/// 탭 스레드에서만 사용되는 변환기 (다운믹스 → 16 kHz 리샘플 → 100 ms 조각).
final class ChunkProcessor: @unchecked Sendable {
    private let lock = NSLock()
    private let continuation: AsyncStream<AudioChunk>.Continuation
    private let target: AVAudioFormat
    private var monoFormat: AVAudioFormat?
    private var converter: AVAudioConverter?
    private var pending: [Float] = []

    init(continuation: AsyncStream<AudioChunk>.Continuation) throws {
        guard let target = AVAudioFormat(commonFormat: .pcmFormatFloat32,
                                         sampleRate: MicrophoneCapture.targetSampleRate,
                                         channels: 1, interleaved: false) else {
            throw SessionError.engine(L("오디오 형식을 만들 수 없습니다.", "Could not create audio format."))
        }
        self.target = target
        self.continuation = continuation
        pending.reserveCapacity(MicrophoneCapture.chunkFrames * 2)
    }

    func configure(inputFormat: AVAudioFormat) throws {
        lock.lock(); defer { lock.unlock() }
        guard let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: inputFormat.sampleRate,
                                       channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: mono, to: target) else {
            throw SessionError.engine(L("오디오 변환기를 만들 수 없습니다.", "Could not create audio converter."))
        }
        self.monoFormat = mono
        self.converter = converter
    }

    func process(_ buffer: AVAudioPCMBuffer) {
        lock.lock(); defer { lock.unlock() }
        guard let monoFormat, let converter, buffer.frameLength > 0,
              let mono = Self.downmix(buffer, to: monoFormat) else { return }

        let ratio = target.sampleRate / monoFormat.sampleRate
        let capacity = AVAudioFrameCount(Double(mono.frameLength) * ratio + 64)
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }
        var supplied = false
        var error: NSError?
        let status = converter.convert(to: out, error: &error) { _, inputStatus in
            if supplied {
                inputStatus.pointee = .noDataNow
                return nil
            }
            supplied = true
            inputStatus.pointee = .haveData
            return mono
        }
        guard status != .error, let data = out.floatChannelData?[0], out.frameLength > 0 else { return }
        pending.append(contentsOf: UnsafeBufferPointer(start: data, count: Int(out.frameLength)))
        let size = MicrophoneCapture.chunkFrames
        while pending.count >= size {
            let chunk = Array(pending.prefix(size))
            pending.removeFirst(size)
            continuation.yield(AudioChunk(samples: chunk))
        }
    }

    /// 남은 짧은 꼬리를 내보냅니다 (정지 시).
    func flush() {
        lock.lock(); defer { lock.unlock() }
        if !pending.isEmpty {
            continuation.yield(AudioChunk(samples: pending))
            pending.removeAll()
        }
    }

    static func downmix(_ buffer: AVAudioPCMBuffer, to mono: AVAudioFormat) -> AVAudioPCMBuffer? {
        let frames = Int(buffer.frameLength)
        let channels = Int(buffer.format.channelCount)
        guard let out = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: AVAudioFrameCount(frames)),
              let dst = out.floatChannelData?[0] else { return nil }
        out.frameLength = AVAudioFrameCount(frames)
        let scale = 1 / Float(max(1, channels))

        if let src = buffer.floatChannelData {
            if buffer.format.isInterleaved {
                let p = src[0]
                for f in 0..<frames {
                    var s: Float = 0
                    for c in 0..<channels { s += p[f * channels + c] }
                    dst[f] = s * scale
                }
            } else {
                for f in 0..<frames { dst[f] = src[0][f] }
                if channels > 1 {
                    for c in 1..<channels { for f in 0..<frames { dst[f] += src[c][f] } }
                    for f in 0..<frames { dst[f] *= scale }
                }
            }
            return out
        }
        if let src = buffer.int16ChannelData {
            let k: Float = 1 / 32_768
            if buffer.format.isInterleaved {
                for f in 0..<frames {
                    var s: Float = 0
                    for c in 0..<channels { s += Float(src[0][f * channels + c]) }
                    dst[f] = s * scale * k
                }
            } else {
                for f in 0..<frames {
                    var s: Float = 0
                    for c in 0..<channels { s += Float(src[c][f]) }
                    dst[f] = s * scale * k
                }
            }
            return out
        }
        if let src = buffer.int32ChannelData {
            let k: Float = 1 / 2_147_483_648
            for f in 0..<frames {
                var s: Float = 0
                for c in 0..<channels {
                    s += Float(buffer.format.isInterleaved ? src[0][f * channels + c] : src[c][f])
                }
                dst[f] = s * scale * k
            }
            return out
        }
        return nil
    }
}
