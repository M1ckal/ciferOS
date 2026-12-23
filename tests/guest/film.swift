// Makes film.mp4: two seconds, eight grey steps and a tone too quiet to hear, in H.264 and AAC, the pair most of the web uses.
//   swift tests/guest/film.swift tests/guest/film.mp4
import AVFoundation
let out = URL(fileURLWithPath: CommandLine.arguments[1]); try? FileManager.default.removeItem(at: out)
let w = try AVAssetWriter(outputURL: out, fileType: .mp4); w.shouldOptimizeForNetworkUse = true
let v = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 160, AVVideoHeightKey: 96,
    AVVideoCompressionPropertiesKey: [AVVideoProfileLevelKey: AVVideoProfileLevelH264MainAutoLevel]])
let a = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 64000])
let px = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: v, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 160, kCVPixelBufferHeightKey as String: 96])
w.add(v); w.add(a); w.startWriting(); w.startSession(atSourceTime: .zero)
let q = DispatchQueue(label: "x"), g = DispatchGroup()
g.enter(); var f = 0
v.requestMediaDataWhenReady(on: q) {
    while v.isReadyForMoreMediaData {
        if f == 48 { v.markAsFinished(); g.leave(); return }
        var b: CVPixelBuffer?; CVPixelBufferCreate(nil, 160, 96, kCVPixelFormatType_32BGRA, nil, &b)
        CVPixelBufferLockBaseAddress(b!, []); memset(CVPixelBufferGetBaseAddress(b!), Int32(20 + f / 6 * 28), CVPixelBufferGetDataSize(b!)); CVPixelBufferUnlockBaseAddress(b!, [])
        px.append(b!, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: 24)); f += 1
    }
}
g.enter(); var n = 0
let fmt = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 44100, channels: 1, interleaved: true)!
a.requestMediaDataWhenReady(on: DispatchQueue(label: "y")) {
    while a.isReadyForMoreMediaData {
        if n >= 88200 { a.markAsFinished(); g.leave(); return }
        let b = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 4410)!; b.frameLength = 4410
        for i in 0..<4410 { b.int16ChannelData![0][i] = Int16(9 * sin(Double(n + i) * 2 * .pi * 440 / 44100)) }
        var s: CMSampleBuffer?; var t = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 44100), presentationTimeStamp: CMTime(value: CMTimeValue(n), timescale: 44100), decodeTimeStamp: .invalid)
        CMSampleBufferCreate(allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil, formatDescription: fmt.formatDescription, sampleCount: 4410, sampleTimingEntryCount: 1, sampleTimingArray: &t, sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &s)
        CMSampleBufferSetDataBufferFromAudioBufferList(s!, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, bufferList: b.audioBufferList)
        a.append(s!); n += 4410
    }
}
g.wait(); let d = DispatchSemaphore(value: 0); w.finishWriting { d.signal() }; d.wait(); print(w.status.rawValue, w.error as Any)
