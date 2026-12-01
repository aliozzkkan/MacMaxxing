import AVFoundation
@testable import MacMaxxingApp
import Speech
import XCTest

final class TeleprompterRecognitionRequestSinkTests: XCTestCase {
    func testReplaceAndClearTrackCurrentRequest() {
        let sink = TeleprompterRecognitionRequestSink()
        XCTAssertNil(sink.current)

        let request = SFSpeechAudioBufferRecognitionRequest()
        sink.replace(with: request)
        XCTAssertTrue(sink.current === request)

        sink.endAudioAndClear()
        XCTAssertNil(sink.current)
    }

    func testAppendWithoutRequestIsNoOp() throws {
        let sink = TeleprompterRecognitionRequestSink()
        let buffer = try XCTUnwrap(Self.makeBuffer())
        sink.append(buffer)
        XCTAssertNil(sink.current)
    }

    func testConcurrentAppendsWhileSwappingRequestsAreSafe() throws {
        let sink = TeleprompterRecognitionRequestSink()
        sink.replace(with: SFSpeechAudioBufferRecognitionRequest())
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))

        DispatchQueue.concurrentPerform(iterations: 64) { index in
            if index.isMultiple(of: 8) {
                sink.endAudioAndClear()
                sink.replace(with: SFSpeechAudioBufferRecognitionRequest())
            } else if let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 160) {
                buffer.frameLength = 160
                sink.append(buffer)
            }
        }

        XCTAssertNotNil(sink.current)
        sink.endAudioAndClear()
        XCTAssertNil(sink.current)
    }

    private static func makeBuffer() -> AVAudioPCMBuffer? {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 160) else { return nil }
        buffer.frameLength = 160
        return buffer
    }
}
