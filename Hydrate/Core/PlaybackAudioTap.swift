//
//  PlaybackAudioTap.swift
//  Hydrate
//
//  Created by Closure on 12/14/26.
//

import os
import simd
import Accelerate
import AVFoundation
import Synchronization

// An AVPlayerItem has one audio mix. Both consumers share its post-effects tap.
final class PlaybackAudioTap {
    private weak var item: AVPlayerItem?
    
    init(item: AVPlayerItem) {
        self.item = item
    }
    
    private let analyzing = Atomic(false)
    private let history = OSAllocatedUnfairLock(initialState: History())
    private let receiver = OSAllocatedUnfairLock(initialState: Receiver())
    private var format = AudioStreamBasicDescription()
    private var filter: BandFilter?
    
    @MainActor
    func enableSpectrum(_ enabled: Bool) {
        analyzing.store(enabled, ordering: .relaxed)
        if enabled {
            installIfNeeded()
        } else {
            history.withLock { $0.clear() }
        }
    }
    
    @MainActor
    func setTranscriber(_ transcriber: LyricsTranscriber) {
        receiver.withLock { $0.transcriber = transcriber }
        installIfNeeded()
    }
    
    func spectrum() -> SIMD3<Float> {
        guard analyzing.load(ordering: .relaxed), let item else { return .zero }
        let time = item.currentTime().seconds
        return history.withLock { $0.power(at: time) }
    }
    
    @MainActor
    private func installIfNeeded() {
        guard let item, item.audioMix == nil else { return }
        Task { [weak self, weak item] in
            guard let track = try? await item?.asset.loadTracks(withMediaType: .audio).first,
                  let self, let item, item.audioMix == nil, let tap = self.makeTap() else { return }
            let input = AVMutableAudioMixInputParameters(track: track)
            input.audioTapProcessor = tap
            let mix = AVMutableAudioMix()
            mix.inputParameters = [input]
            item.audioMix = mix
        }
    }
    
    private func makeTap() -> MTAudioProcessingTap? {
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: Unmanaged.passUnretained(self).toOpaque(),
            init: { _, info, storage in
                storage.pointee = Unmanaged<PlaybackAudioTap>.fromOpaque(info!).retain().toOpaque()
            },
            finalize: { tap in
                Unmanaged<PlaybackAudioTap>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release()
            },
            prepare: { tap, maxFrames, format in
                let owner = Unmanaged<PlaybackAudioTap>.fromOpaque(MTAudioProcessingTapGetStorage(tap))
                    .takeUnretainedValue()
                owner.format = format.pointee
                owner.filter = .init(sampleRate: format.pointee.mSampleRate, maxFrames: maxFrames)
            },
            unprepare: { _ in },
            process: { tap, count, _, buffers, outputCount, flags in
                var range = CMTimeRange.invalid
                let status = MTAudioProcessingTapGetSourceAudio(tap, count, buffers, flags, &range, outputCount)
                guard status == noErr, outputCount.pointee > 0 else { return }
                let owner = Unmanaged<PlaybackAudioTap>.fromOpaque(MTAudioProcessingTapGetStorage(tap))
                    .takeUnretainedValue()
                owner.process(buffers, frames: outputCount.pointee, time: range.start.seconds)
            }
        )
        var tap: MTAudioProcessingTap?
        MTAudioProcessingTapCreate(nil, &callbacks, kMTAudioProcessingTapCreationFlag_PostEffects, &tap)
        return tap
    }
    
    private func process(_ buffers: UnsafeMutablePointer<AudioBufferList>, frames: Int, time: Double) {
        if analyzing.load(ordering: .relaxed), time.isFinite, format.mFormatID == kAudioFormatLinearPCM,
           let filter {
            let power = filter.measure(UnsafeMutableAudioBufferListPointer(buffers), frames: frames, format: format)
            _ = history.withLockIfAvailable { $0.append(power, at: time) }
        }
        let subscriber = receiver.withLockIfAvailable { $0.transcriber } ?? nil
        subscriber?.appendBufferStream(bufferList: buffers, format: format)
    }
    
    private struct Receiver {
        weak var transcriber: LyricsTranscriber?
    }
    
    // The tap can run ahead of playback. Read the latest sample at the playhead.
    private struct History {
        var values = Array(repeating: (time: -Double.infinity, power: SIMD3<Float>.zero), count: 128)
        var count = 0
        var next = 0
        
        mutating func clear() {
            count = 0
            next = 0
        }
        
        mutating func append(_ power: SIMD3<Float>, at time: Double) {
            if count > 0, values[(next + values.count - 1) % values.count].time > time { clear() }
            values[next] = (time, power)
            next = (next + 1) % values.count
            count = min(count + 1, values.count)
        }
        
        func power(at time: Double) -> SIMD3<Float> {
            for offset in 0..<count {
                let sample = values[(next + values.count - offset - 1) % values.count]
                if sample.time <= time { return time - sample.time < 0.25 ? sample.power : .zero }
            }
            return .zero
        }
    }
    
    // Prepare all working storage before the real-time tap starts delivering buffers.
    private final class BandFilter {
        private let bass: [Float]
        private let mid: [Float]
        private let capacity: Int
        private var scratch: [Float]
        
        init(sampleRate: Double, maxFrames: Int) {
            func lowPass(_ frequency: Double) -> [Float] {
                let decay = Float(exp(-2 * Double.pi * frequency / max(1, sampleRate)))
                return [1 - decay, 0, 0, -decay, 0]
            }
            bass = lowPass(160)
            mid = lowPass(2500)
            capacity = maxFrames + 2
            scratch = .init(repeating: 0, count: capacity * 3)
        }
        
        private var left = SIMD2<Float>.zero
        private var right = SIMD2<Float>.zero
        
        func measure(
            _ buffers: UnsafeMutableAudioBufferListPointer,
            frames: Int,
            format: AudioStreamBasicDescription
        ) -> SIMD3<Float> {
            let floats = format.mFormatFlags & kAudioFormatFlagIsFloat != 0 && format.mBitsPerChannel == 32
            let int16 = format.mFormatFlags & kAudioFormatFlagIsSignedInteger != 0 && format.mBitsPerChannel == 16
            guard floats || int16, frames <= capacity - 2 else { return .zero }
            let n = vDSP_Length(frames)
            var energy = SIMD3<Float>.zero
            var channels = 0
            scratch.withUnsafeMutableBufferPointer { storage in
                guard let input = storage.baseAddress else { return }
                let low = input + capacity
                let upper = low + capacity
                for buffer in buffers {
                    guard let data = buffer.mData else { continue }
                    let stride = Int(buffer.mNumberChannels)
                    guard stride > 0, frames * stride <= Int(buffer.mDataByteSize) / (floats ? 4 : 2) else { continue }
                    for channel in 0..<min(stride, 2 - channels) {
                        var scale: Float = floats ? 1 : 1 / 32768
                        if floats {
                            let source = data.assumingMemoryBound(to: Float.self) + channel
                            vDSP_vsmul(source, stride, &scale, input + 2, 1, n)
                        } else {
                            let source = data.assumingMemoryBound(to: Int16.self) + channel
                            vDSP_vflt16(source, stride, input + 2, 1, n)
                            vDSP_vsmul(input + 2, 1, &scale, input + 2, 1, n)
                        }
                        
                        // deq22 reserves two leading samples. These first-order filters
                        // need only the last output of each channel across callbacks.
                        let state = channels == 0 ? left : right
                        low[1] = state.x
                        upper[1] = state.y
                        vDSP_deq22(input, 1, bass, low, 1, n)
                        vDSP_deq22(input, 1, mid, upper, 1, n)
                        let next = SIMD2(low[frames + 1], upper[frames + 1])
                        if channels == 0 { left = next } else { right = next }
                        
                        vDSP_vsub(upper + 2, 1, input + 2, 1, input + 2, 1, n)
                        vDSP_vsub(low + 2, 1, upper + 2, 1, upper + 2, 1, n)
                        var sum: Float = 0
                        vDSP_svesq(low + 2, 1, &sum, n)
                        energy.x += sum
                        vDSP_svesq(upper + 2, 1, &sum, n)
                        energy.y += sum
                        vDSP_svesq(input + 2, 1, &sum, n)
                        energy.z += sum
                        channels += 1
                    }
                    if channels == 2 { break }
                }
            }
            guard channels > 0 else { return .zero }
            let rms = (energy / Float(frames * channels)).squareRoot()
            return simd_clamp(rms * SIMD3<Float>(5, 5, 10), .zero, SIMD3<Float>(repeating: 1))
        }
    }
}
