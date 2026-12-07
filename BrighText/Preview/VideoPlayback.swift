//
//  VideoPlayback.swift
//  BrighText
//
//  Created by Nino.
//  © 2026 Nino. All rights reserved.
//

import AVFoundation
import CoreImage
import QuartzCore

/// Looping playback that hands the live preview native (HDR-preserving) frames.
@Observable
final class VideoPlayback {
    let url: URL
    let info: VideoInfo
    let player: AVPlayer
    private(set) var isPlaying = false

    @ObservationIgnored private let output: AVPlayerItemVideoOutput
    @ObservationIgnored private var lastFrame: CIImage?
    @ObservationIgnored nonisolated(unsafe) private var loopObserver: NSObjectProtocol?

    init(url: URL, info: VideoInfo) {
        self.url = url
        self.info = info
        let item = AVPlayerItem(url: url)
        // No color properties: frames keep the source's own primaries/transfer (HLG stays HLG),
        // 10-bit when the source is 10-bit.
        output = AVPlayerItemVideoOutput(outputSettings: [
            AVVideoAllowWideColorKey: true,
            kCVPixelBufferPixelFormatTypeKey as String: [
                kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange,
                kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            ],
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: any Sendable](),
        ] as [String: any Sendable])
        item.add(output)
        player = AVPlayer(playerItem: item)
        player.actionAtItemEnd = .none
        loopObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main
        ) { [weak player] _ in
            MainActor.assumeIsolated {
                player?.seek(to: .zero)
            }
        }
    }

    deinit {
        if let loopObserver { NotificationCenter.default.removeObserver(loopObserver) }
    }

    func play() {
        player.play()
        isPlaying = true
    }

    func pause() {
        player.pause()
        isPlaying = false
    }

    func togglePlayback() { isPlaying ? pause() : play() }

    /// The newest decoded frame, upright, in the media's pixel space.
    func currentFrame() -> CIImage? {
        let time = output.itemTime(forHostTime: CACurrentMediaTime())
        if output.hasNewPixelBuffer(forItemTime: time),
           let buffer = output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil) {
            lastFrame = info.geometry.upright(CIImage(cvPixelBuffer: buffer))
        }
        return lastFrame
    }
}
