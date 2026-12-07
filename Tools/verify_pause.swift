#!/usr/bin/env swift
//
// Empirical proof of the pause/resume "cannot save" bug and its fix.
//
// Before the fix, the first frame after a resume was stamped with the SAME
// presentation time as the last frame before the pause (a duplicate). This
// drives a real AVAssetWriter with that exact sequence and shows it ends up
// `.failed` — i.e. the recording can't be saved. With the fix (strict
// per-input monotonic timestamps, as MediaWriter now enforces), it completes.
//
//   swift Tools/verify_pause.swift
//
import AVFoundation
import CoreVideo

let fps = 30
let scale: CMTimeScale = 600
func ft(_ frame: Double) -> CMTime { CMTime(value: Int64(frame * Double(scale) / Double(fps)), timescale: scale) }

func statusName(_ s: AVAssetWriter.Status) -> String {
    switch s {
    case .completed: return "completed ✅"
    case .failed:    return "FAILED ❌ (recording cannot be saved)"
    default:         return "\(s.rawValue)"
    }
}

func makePB() -> CVPixelBuffer {
    var pb: CVPixelBuffer?
    CVPixelBufferCreate(kCFAllocatorDefault, 320, 240, kCVPixelFormatType_32BGRA,
                        [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pb)
    return pb!
}

@discardableResult
func run(_ label: String, _ pts: [CMTime], enforceMonotonic: Bool) -> Bool {
    let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("verify_\(label).mp4")
    try? FileManager.default.removeItem(at: url)
    let writer = try! AVAssetWriter(outputURL: url, fileType: .mp4)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 240])
    input.expectsMediaDataInRealTime = false
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input,
        sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
    writer.add(input)
    writer.startWriting()
    writer.startSession(atSourceTime: pts[0])
    let pb = makePB()
    var appended = 0, skipped = 0
    var last = CMTime.negativeInfinity
    for t in pts {
        if enforceMonotonic && !(t > last) { skipped += 1; continue }   // the fix
        while !input.isReadyForMoreMediaData { usleep(500) }
        if writer.status == .failed { break }
        if adaptor.append(pb, withPresentationTime: t) { appended += 1; last = t }
    }
    input.markAsFinished()
    let sem = DispatchSemaphore(value: 0)
    writer.finishWriting { sem.signal() }; sem.wait()
    print("  \(label): \(statusName(writer.status))  (appended \(appended), skipped \(skipped))")
    return writer.status == .completed
}

// Record 15 frames, pause, then resume. The resume reproduces the duplicate
// timestamp at frame 15 that the old code produced.
var pauseResume: [CMTime] = (0...15).map { ft(Double($0)) }
pauseResume.append(ft(15))                                  // duplicate on resume
pauseResume.append(contentsOf: (16...30).map { ft(Double($0)) })

print("Pause/resume timeline fed to a real AVAssetWriter:\n")
print("OLD behavior (append timestamps verbatim):")
let oldOK = run("old", pauseResume, enforceMonotonic: false)
print("\nNEW behavior (MediaWriter's strict monotonic skip):")
let newOK = run("new", pauseResume, enforceMonotonic: true)

print("\nVerdict: old saves = \(oldOK), new saves = \(newOK)")
print(oldOK ? "  (unexpected)" : "  → the bug is reproduced; the fix resolves it.")
exit(newOK && !oldOK ? 0 : 1)
