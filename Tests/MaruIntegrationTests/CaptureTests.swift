import AVFoundation
import Foundation
@testable import MaruCapture
import MaruCore
import Testing

// 마이크 캡처 경로 (실제 마이크 없이): 오디오 탭 → 다운믹스 → 16 kHz 리샘플 → 100 ms 조각.

@Suite("캡처 변환과 장치 목록")
struct CaptureTests {
    func buffer(rate: Double, channels: AVAudioChannelCount, frames: Int, interleaved: Bool = false,
                fill: (Int, Int) -> Float) -> AVAudioPCMBuffer {
        let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: channels, interleaved: interleaved)!
        let b = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(frames))!
        b.frameLength = AVAudioFrameCount(frames)
        let data = b.floatChannelData!
        for f in 0..<frames {
            for c in 0..<Int(channels) {
                if interleaved { data[0][f * Int(channels) + c] = fill(f, c) } else { data[c][f] = fill(f, c) }
            }
        }
        return b
    }

    @Test("AVAudioEngine 탭에서 메인 스레드 밖으로 전달된 오디오를 100 ms 조각으로 수신")
    @MainActor
    func audioEngineTap() async throws {
        let (stream, continuation) = AsyncStream<AudioChunk>.makeStream()
        let processor = try ChunkProcessor(continuation: continuation)
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        try processor.configure(inputFormat: format)

        // 합성 버퍼를 오프라인으로 렌더링해 마이크 권한 없이 실제 AVFAudio 탭을 구동합니다.
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4_096)
        MicrophoneCapture.installTap(on: player, format: format, processor: processor)
        defer {
            player.stop()
            engine.stop()
            player.removeTap(onBus: 0)
            continuation.finish()
        }

        let input = buffer(rate: 48_000, channels: 1, frames: 16_384) { _, _ in 0.25 }
        let output = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4_096))
        player.scheduleBuffer(input, completionHandler: nil)
        try engine.start()
        player.play()
        for _ in 0..<4 {
            let status = try engine.renderOffline(4_096, to: output)
            try #require(status == .success)
        }

        let timeout = Task {
            try? await Task.sleep(for: .seconds(3))
            continuation.finish()
        }
        defer { timeout.cancel() }
        var iterator = stream.makeAsyncIterator()
        let chunk = try #require(await iterator.next())
        #expect(chunk.samples.count == MicrophoneCapture.chunkFrames)
        #expect(chunk.samples.contains { $0 > 0.2 })
    }

    @Test("48 kHz 스테레오 → 16 kHz 모노 1600샘플 조각, 길이·다운믹스 정확", arguments: [false, true])
    func stereo48k(interleaved: Bool) throws {
        let (stream, c) = AsyncStream<AudioChunk>.makeStream()
        let p = try ChunkProcessor(continuation: c)
        let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: interleaved)!
        try p.configure(inputFormat: fmt)
        // 1초 분량을 4096 프레임씩: 왼쪽 0.5, 오른쪽 -0.1 → 평균 0.2
        var sent = 0
        while sent < 48_000 {
            let n = min(4_096, 48_000 - sent)
            p.process(buffer(rate: 48_000, channels: 2, frames: n, interleaved: interleaved) { _, ch in ch == 0 ? 0.5 : -0.1 })
            sent += n
        }
        p.flush()
        c.finish()
        var chunks: [AudioChunk] = []
        let sem = DispatchSemaphore(value: 0)
        let box = UnsafeSendableBox()
        Task.detached { for await x in stream { box.append(x) }; sem.signal() }
        sem.wait()
        chunks = box.items
        let total = chunks.reduce(0) { $0 + $1.samples.count }
        #expect(abs(total - 16_000) <= 64) // 리샘플러 지연 허용
        #expect(chunks.dropLast().allSatisfy { $0.samples.count == 1_600 })
        let mid = chunks[chunks.count / 2].samples
        let mean = mid.reduce(0, +) / Float(mid.count)
        #expect(abs(mean - 0.2) < 0.01)
    }

    @Test("16-bit 정수 입력도 Float 로 다운믹스")
    func int16Downmix() {
        let fmt = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 44_100, channels: 2, interleaved: false)!
        let b = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 10)!
        b.frameLength = 10
        for f in 0..<10 { b.int16ChannelData![0][f] = 16_384; b.int16ChannelData![1][f] = 0 }
        let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 44_100, channels: 1, interleaved: false)!
        let out = ChunkProcessor.downmix(b, to: mono)!
        #expect(abs(out.floatChannelData![0][3] - 0.25) < 0.001)
    }

    @Test("CoreAudio 입력 장치 목록: UID·이름·경로가 있고 기본 장치가 목록에 있음")
    func devices() {
        let list = AudioDeviceCatalog.inputDevices()
        guard let def = AudioDeviceCatalog.defaultInputDevice() else { return } // 입력 장치가 없는 CI
        #expect(list.contains { $0.id == def.id })
        #expect(list.allSatisfy { !$0.id.isEmpty && !$0.name.isEmpty && $0.channels > 0 })
        #expect(def.routeDescription.contains("kHz"))
        #expect(AudioDeviceCatalog.device(uid: def.id)?.name == def.name)
        #expect(AudioDeviceCatalog.device(uid: "없는-장치") == nil)
    }
}

final class UnsafeSendableBox: @unchecked Sendable {
    private let lock = NSLock()
    private var _items: [AudioChunk] = []
    func append(_ x: AudioChunk) { lock.withLock { _items.append(x) } }
    var items: [AudioChunk] { lock.withLock { _items } }
}
