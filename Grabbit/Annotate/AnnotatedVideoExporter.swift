//
//  AnnotatedVideoExporter.swift
//  Grabbit
//

import AVFoundation
import CoreImage
import UIKit

enum AnnotatedVideoExporter {
    enum ExportError: LocalizedError {
        case noVideoTrack
        case exportFailed(String)

        var errorDescription: String? {
            switch self {
            case .noVideoTrack: return "The recording has no video track."
            case .exportFailed(let detail): return detail
            }
        }
    }

    static func export(sourceURL: URL, marks: [Markup]) async throws -> URL {
        if marks.isEmpty { return sourceURL }
        let asset = AVURLAsset(url: sourceURL)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw ExportError.noVideoTrack
        }
        let transform = try await track.load(.preferredTransform)
        let size = try await orientedSize(asset: asset, track: track, transform: transform)

        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw ExportError.exportFailed("Could not read the recording.") }
        reader.add(output)

        let outputURL = sourceURL.deletingLastPathComponent()
            .appendingPathComponent(sourceURL.deletingPathExtension().lastPathComponent + " (annotated).mp4")
        if FileManager.default.fileExists(atPath: outputURL.path) {
            try FileManager.default.removeItem(at: outputURL)
        }

        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width.rounded()),
            AVVideoHeightKey: Int(size.height.rounded()),
        ])
        videoInput.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: videoInput, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(size.width.rounded()),
            kCVPixelBufferHeightKey as String: Int(size.height.rounded()),
        ])
        guard writer.canAdd(videoInput) else { throw ExportError.exportFailed("Could not create the annotated video.") }
        writer.add(videoInput)

        var audioInput: AVAssetWriterInput?
        var audioOutput: AVAssetReaderTrackOutput?
        if let audioTrack = try await asset.loadTracks(withMediaType: .audio).first {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVNumberOfChannelsKey: 2,
                AVSampleRateKey: 44_100,
                AVEncoderBitRateKey: 128_000,
            ])
            input.expectsMediaDataInRealTime = false
            if writer.canAdd(input) {
                writer.add(input)
                audioInput = input
            }
            let output = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVNumberOfChannelsKey: 2,
                AVSampleRateKey: 44_100,
            ])
            if reader.canAdd(output) {
                reader.add(output)
                audioOutput = output
            }
        }

        guard reader.startReading() else {
            throw ExportError.exportFailed(reader.error?.localizedDescription ?? "Could not read the recording.")
        }
        guard writer.startWriting() else {
            throw ExportError.exportFailed(writer.error?.localizedDescription ?? "Could not create the annotated video.")
        }
        writer.startSession(atSourceTime: .zero)

        let context = CIContext()
        while let buffer = output.copyNextSampleBuffer() {
            guard let pixel = CMSampleBufferGetImageBuffer(buffer) else { continue }
            let time = CMSampleBufferGetPresentationTimeStamp(buffer)
            let image = oriented(CIImage(cvPixelBuffer: pixel), transform: transform)
            append(image, at: time, adaptor: adaptor, input: videoInput, context: context, marks: marks, size: size)
        }

        if let audioOutput, let audioInput {
            while let sample = audioOutput.copyNextSampleBuffer() {
                while !audioInput.isReadyForMoreMediaData {
                    try await Task.sleep(nanoseconds: 2_000_000)
                }
                audioInput.append(sample)
            }
            audioInput.markAsFinished()
        }

        videoInput.markAsFinished()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            writer.finishWriting { continuation.resume() }
        }
        if writer.status != .completed {
            throw ExportError.exportFailed(writer.error?.localizedDescription ?? "Export failed.")
        }
        return outputURL
    }

    private static func orientedSize(asset: AVURLAsset, track: AVAssetTrack, transform: CGAffineTransform) async throws -> CGSize {
        let natural = try await track.load(.naturalSize)
        let rect = CGRect(origin: .zero, size: natural).applying(transform)
        return CGSize(width: abs(rect.width), height: abs(rect.height))
    }

    private static func oriented(_ image: CIImage, transform: CGAffineTransform) -> CIImage {
        let turned = image.transformed(by: transform)
        return turned.transformed(by: CGAffineTransform(translationX: -turned.extent.origin.x, y: -turned.extent.origin.y))
    }

    private static func append(
        _ image: CIImage,
        at time: CMTime,
        adaptor: AVAssetWriterInputPixelBufferAdaptor,
        input: AVAssetWriterInput,
        context: CIContext,
        marks: [Markup],
        size: CGSize
    ) {
        let composited = compose(image, at: time.seconds, marks: marks, size: size)
        while !input.isReadyForMoreMediaData {
            Thread.sleep(forTimeInterval: 0.002)
        }
        guard let pool = adaptor.pixelBufferPool else { return }
        var pixel: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixel)
        guard let pixel else { return }
        context.render(composited, to: pixel)
        adaptor.append(pixel, withPresentationTime: time)
    }

    private static func compose(_ image: CIImage, at seconds: Double, marks: [Markup], size: CGSize) -> CIImage {
        var frame = image
        let active = marks.filter { $0.isVisible(at: seconds) }
        if let zoom = active.last(where: { $0.kind == .zoom }) {
            frame = zoomed(frame, mark: zoom, size: size)
        }
        for text in active where text.kind == .text && !text.text.isEmpty {
            if let overlay = textImage(text, size: size) {
                frame = overlay.composited(over: frame)
            }
        }
        return frame.cropped(to: CGRect(origin: .zero, size: size))
    }

    private static func zoomed(_ image: CIImage, mark: Markup, size: CGSize) -> CIImage {
        let scale = max(mark.zoomScale, 1)
        let focus = CGPoint(
            x: (mark.rect.midX) * size.width,
            y: (1 - mark.rect.midY) * size.height
        )
        let scaled = image.transformed(by: CGAffineTransform(translationX: -focus.x, y: -focus.y)
            .scaledBy(x: scale, y: scale)
            .translatedBy(x: focus.x, y: focus.y))
        let dx = size.width / 2 - focus.x
        let dy = size.height / 2 - focus.y
        return scaled.transformed(by: CGAffineTransform(translationX: dx, y: dy))
            .cropped(to: CGRect(origin: .zero, size: size))
    }

    private static func textImage(_ mark: Markup, size: CGSize) -> CIImage? {
        let renderer = UIGraphicsImageRenderer(size: size)
        let ui = renderer.image { context in
            let rect = MarkupRenderer.pixelRect(mark.rect, in: size)
            TextMarkupDrawing.drawFitting(mark, around: rect, canvasSize: size, context: context.cgContext)
        }
        guard let cg = ui.cgImage else { return nil }
        return CIImage(cgImage: cg).transformed(by: CGAffineTransform(scaleX: 1, y: -1).translatedBy(x: 0, y: -size.height))
    }
}
