import AudioToolbox
import Darwin
import Foundation

struct DecodeError: Error {
    let operation: String
    let status: OSStatus
}

func check(_ status: OSStatus, _ operation: String) throws {
    guard status == noErr else { throw DecodeError(operation: operation, status: status) }
}

func decode(input: String, output: String, start: Double, duration: Double) throws {
    // Give AudioToolbox only the uploaded file's bytes. This also keeps
    // container references from becoming paths the decoder can open.
    let descriptor = open(input, O_RDONLY)
    guard descriptor >= 0 else { throw DecodeError(operation: "open input", status: errno) }
    defer { close(descriptor) }
    var sourceFile: AudioFileID?
    try withUnsafePointer(to: descriptor) { descriptorPointer in
        try check(AudioFileOpenWithCallbacks(
            UnsafeMutableRawPointer(mutating: descriptorPointer),
            { context, offset, length, buffer, actual in
                let fd = context.assumingMemoryBound(to: Int32.self).pointee
                var count: Int
                repeat { count = pread(fd, buffer, Int(length), offset) } while count < 0 && errno == EINTR
                actual.pointee = UInt32(max(0, count))
                return count >= 0 ? noErr : kAudioFileUnspecifiedError
            },
            nil,
            { context in
                let fd = context.assumingMemoryBound(to: Int32.self).pointee
                var info = stat()
                return fstat(fd, &info) == 0 ? info.st_size : 0
            },
            nil,
            0,
            &sourceFile
        ), "open audio container")
        guard let sourceFile else { throw DecodeError(operation: "open audio container", status: -1) }
        defer { AudioFileClose(sourceFile) }
        try writeWindow(sourceFile: sourceFile, output: output, start: start, duration: duration)
    }
}

func writeWindow(sourceFile: AudioFileID, output: String, start: Double, duration: Double) throws {
    var source: ExtAudioFileRef?
    try check(ExtAudioFileWrapAudioFileID(sourceFile, false, &source), "open audio decoder")
    guard let source else { throw DecodeError(operation: "open audio decoder", status: -1) }
    defer { ExtAudioFileDispose(source) }

    var sourceFormat = AudioStreamBasicDescription()
    var formatSize = UInt32(MemoryLayout.size(ofValue: sourceFormat))
    try check(ExtAudioFileGetProperty(source, kExtAudioFileProperty_FileDataFormat, &formatSize, &sourceFormat), "read format")
    var sourceFrames: Int64 = 0
    var lengthSize = UInt32(MemoryLayout.size(ofValue: sourceFrames))
    try check(ExtAudioFileGetProperty(source, kExtAudioFileProperty_FileLengthFrames, &lengthSize, &sourceFrames), "read duration")

    let sampleRate = 16_000.0
    var pcm = AudioStreamBasicDescription(
        mSampleRate: sampleRate,
        mFormatID: kAudioFormatLinearPCM,
        mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
        mBytesPerPacket: 2,
        mFramesPerPacket: 1,
        mBytesPerFrame: 2,
        mChannelsPerFrame: 1,
        mBitsPerChannel: 16,
        mReserved: 0
    )
    try check(ExtAudioFileSetProperty(source, kExtAudioFileProperty_ClientDataFormat, formatSize, &pcm), "configure PCM conversion")
    var destination: ExtAudioFileRef?
    try check(ExtAudioFileCreateWithURL(
        URL(fileURLWithPath: output) as CFURL,
        kAudioFileWAVEType, &pcm, nil, AudioFileFlags.eraseFile.rawValue, &destination
    ), "open WAV output")
    guard let destination else { throw DecodeError(operation: "open WAV output", status: -1) }
    defer { ExtAudioFileDispose(destination) }

    let position = start * sourceFormat.mSampleRate
    guard position.isFinite, position >= 0 else { throw DecodeError(operation: "seek to window", status: -1) }
    if position >= Double(sourceFrames) { return }
    try check(ExtAudioFileSeek(source, Int64(position)), "seek to window")
    var remaining = Int(duration * sampleRate)
    var samples = [Int16](repeating: 0, count: 4096)
    while remaining > 0 {
        var frames = UInt32(min(remaining, samples.count))
        try samples.withUnsafeMutableBytes { sampleBytes in
            var buffer = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(
                mNumberChannels: 1, mDataByteSize: frames * pcm.mBytesPerFrame, mData: sampleBytes.baseAddress
            ))
            try check(ExtAudioFileRead(source, &frames, &buffer), "decode audio")
            if frames > 0 {
                try check(ExtAudioFileWrite(destination, frames, &buffer), "write PCM")
            }
        }
        if frames == 0 { break }
        remaining -= Int(frames)
    }
}

let args = CommandLine.arguments
guard args.count == 5, let start = Double(args[3]), let duration = Double(args[4]),
      start.isFinite, start >= 0, duration.isFinite, duration > 0,
      duration < Double(Int32.max) / 16_000 else {
    exit(EX_USAGE)
}
do {
    try decode(input: args[1], output: args[2], start: start, duration: duration)
} catch let error as DecodeError {
    fputs("Audio window: \(error.operation) failed (OSStatus \(error.status)).\n", stderr)
    exit(EX_DATAERR)
}
