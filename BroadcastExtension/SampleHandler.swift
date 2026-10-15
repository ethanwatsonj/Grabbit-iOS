//
//  SampleHandler.swift
//  BroadcastExtension
//

import AVFoundation
import ReplayKit

final class SampleHandler: RPBroadcastSampleHandler {
    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var micInput: AVAssetWriterInput?
    private var appAudioInput: AVAssetWriterInput?
    private var started = false
    private var outputURL: URL?

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        let url = AppGroupInbox.makePartialRecordingURL()
        outputURL = url
        writer = try? AVAssetWriter(outputURL: url, fileType: .mp4)
    }

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
        switch sampleBufferType {
        case .video:
            appendVideo(sampleBuffer)
        case .audioMic:
            guard AppGroupInbox.recordMicrophone else { return }
            appendAudio(sampleBuffer, appAudio: false)
        case .audioApp:
            appendAudio(sampleBuffer, appAudio: true)
        @unknown default:
            break
        }
    }

    override func broadcastFinished() {
        videoInput?.markAsFinished()
        micInput?.markAsFinished()
        appAudioInput?.markAsFinished()
        let url = outputURL
        writer?.finishWriting { [writer] in
            guard writer?.status == .completed, let url else { return }
            AppGroupInbox.finalizeRecording(at: url)
        }
    }

    private func appendVideo(_ sampleBuffer: CMSampleBuffer) {
        guard let writer else { return }
        if videoInput == nil {
            guard let format = CMSampleBufferGetFormatDescription(sampleBuffer) else { return }
            let dimensions = CMVideoFormatDescriptionGetDimensions(format)
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: Int(dimensions.width),
                AVVideoHeightKey: Int(dimensions.height),
            ])
            input.expectsMediaDataInRealTime = true
            guard writer.canAdd(input) else { return }
            writer.add(input)
            videoInput = input
            addAudioInputsIfPossible(to: writer)
            writer.startWriting()
            writer.startSession(atSourceTime: CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
            started = true
        }
        if started, videoInput?.isReadyForMoreMediaData == true {
            videoInput?.append(sampleBuffer)
        }
    }

    private func addAudioInputsIfPossible(to writer: AVAssetWriter) {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVNumberOfChannelsKey: 1,
            AVSampleRateKey: 44_100,
            AVEncoderBitRateKey: 64_000,
        ]
        if AppGroupInbox.recordMicrophone {
            let mic = AVAssetWriterInput(mediaType: .audio, outputSettings: settings)
            mic.expectsMediaDataInRealTime = true
            if writer.canAdd(mic) {
                writer.add(mic)
                micInput = mic
            }
        }
        let app = AVAssetWriterInput(mediaType: .audio, outputSettings: settings)
        app.expectsMediaDataInRealTime = true
        if writer.canAdd(app) {
            writer.add(app)
            appAudioInput = app
        }
    }

    private func appendAudio(_ sampleBuffer: CMSampleBuffer, appAudio: Bool) {
        guard started else { return }
        let input = appAudio ? appAudioInput : micInput
        if input?.isReadyForMoreMediaData == true {
            input?.append(sampleBuffer)
        }
    }
}
