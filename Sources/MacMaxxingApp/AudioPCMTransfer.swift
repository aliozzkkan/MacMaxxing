import AudioToolbox
import Foundation

/// Maps a stereo tap to the output, ignoring hardware input streams ahead of the tap.
/// A separate pure operation permits regression tests without audio permissions.
enum AudioPCMTransfer {
    static func copy(input: UnsafePointer<AudioBufferList>, output: UnsafeMutablePointer<AudioBufferList>, gain: Float, planar: Bool) {
        let sources = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        let tapBufferCount = planar ? min(2, max(1, sources.count)) : 1
        let destinations = UnsafeMutableAudioBufferListPointer(output)
        for buffer in destinations { if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) } }
        guard sources.count >= tapBufferCount else { return }
        let start = sources.count - tapBufferCount
        var channel = 0
        for buffer in destinations {
            guard let target = buffer.mData?.assumingMemoryBound(to: Float.self), buffer.mNumberChannels > 0 else { continue }
            let channels = Int(buffer.mNumberChannels)
            let frames = Int(buffer.mDataByteSize) / (4 * channels)
            for localChannel in 0..<channels {
                let sourceChannel = channel + localChannel
                guard sourceChannel < 2 else { continue }
                let source = sources[start + (planar ? min(sourceChannel, tapBufferCount - 1) : 0)]
                guard let data = source.mData?.assumingMemoryBound(to: Float.self) else { continue }
                let stride = planar ? 1 : 2
                let sourceFrames = Int(source.mDataByteSize) / (4 * stride)
                for frame in 0..<min(frames, sourceFrames) {
                    target[frame * channels + localChannel] = MixerGain.scaled(data[frame * stride + (planar ? 0 : sourceChannel)], gain: gain)
                }
            }
            channel += channels
        }
    }
}
