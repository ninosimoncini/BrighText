//
//  EditorModel.swift
//  BrighText
//
//  Created by Nino.
//  © 2026 Nino. All rights reserved.
//

import AVFoundation
import PhotosUI
import SwiftUI

enum EditableMedia {
    case photo(PhotoSource)
    case video(VideoPlayback)
}

/// A short, user-facing problem: a title and one line of detail.
struct Problem: Equatable {
    var title: String
    var message: String
}

enum ExportState: Equatable {
    case idle
    /// Real export progress, 0...1.
    case running(Double)
    case finished

    /// Coarse phase for animating the editor ⇄ card transition (ignores progress ticks).
    enum Phase { case editing, exporting, finished }

    var phase: Phase {
        switch self {
        case .idle: .editing
        case .running: .exporting
        case .finished: .finished
        }
    }
}

@Observable
final class EditorModel {
    var media: EditableMedia?
    var layers: [TextOverlay] = []
    var selectedID: TextOverlay.ID?
    /// The layer being typed into directly on the canvas (keyboard up).
    var editingID: TextOverlay.ID?
    var isLoading = false
    var exportState: ExportState = .idle
    var problem: Problem?

    var isExporting: Bool { exportState != .idle }

    var selectedLayer: TextOverlay? {
        get { layers.first { $0.id == selectedID } }
        set {
            guard let newValue, let index = layers.firstIndex(where: { $0.id == newValue.id }) else { return }
            layers[index] = newValue
        }
    }

    var hasVisibleText: Bool { layers.contains { !$0.isEmpty } }

    /// Layers as they were when the media opened; anything else counts as an edit.
    private var pristineLayers: [TextOverlay] = []

    /// True once the user typed, styled, moved or added anything worth confirming a discard for.
    var hasEdits: Bool { media != nil && layers != pristineLayers && (hasVisibleText || layers.count != pristineLayers.count) }

    /// Width ÷ shorter side of the full-resolution media (what exports render at).
    var mediaAspect: Double {
        switch media {
        case .photo(let photo): TextOverlay.aspect(of: photo.size)
        case .video(let playback): TextOverlay.aspect(of: playback.info.geometry.renderSize)
        case nil: 1
        }
    }

    var canvasSource: CanvasSource? {
        switch media {
        case .photo(let photo): .still(photo.preview)
        case .video(let playback): .video(playback)
        case nil: nil
        }
    }

    var mediaSize: CGSize { canvasSource?.size ?? .zero }

    var playback: VideoPlayback? {
        if case .video(let playback) = media { return playback }
        return nil
    }

    // MARK: Loading

    func load(_ item: PhotosPickerItem) async {
        isLoading = true
        defer { isLoading = false }
        do {
            if item.supportedContentTypes.contains(where: { $0.conforms(to: .movie) }) {
                guard let movie = try await item.loadTransferable(type: PickedMovie.self) else {
                    throw PhotoError.unreadable
                }
                let (info, _) = try await VideoInfo.load(AVURLAsset(url: movie.url))
                replaceMedia(with: .video(VideoPlayback(url: movie.url, info: info)))
            } else {
                guard let data = try await item.loadTransferable(type: Data.self) else {
                    throw PhotoError.unreadable
                }
                let photo = try await Self.decodePhoto(data)
                replaceMedia(with: .photo(photo))
            }
        } catch {
            problem = Problem(title: "Couldn't Open", message: error.localizedDescription)
        }
    }

    @concurrent
    private static func decodePhoto(_ data: Data) async throws -> PhotoSource {
        try PhotoSource(data: data)
    }

    private func replaceMedia(with newMedia: EditableMedia) {
        closeMedia()
        media = newMedia
        let first = TextOverlay(mediaAspect: mediaAspect)
        layers = [first]
        pristineLayers = layers
        selectedID = first.id
        playback?.play()
    }

    // MARK: Layers

    func update(_ id: TextOverlay.ID, _ change: (inout TextOverlay) -> Void) {
        guard let index = layers.firstIndex(where: { $0.id == id }) else { return }
        change(&layers[index])
    }

    func select(_ id: TextOverlay.ID?) {
        guard id != selectedID else { return }
        if editingID != id { editingID = nil }
        selectedID = id
        // Layers left empty are dropped once they lose focus.
        layers.removeAll { $0.isEmpty && $0.id != id }
    }

    /// New layer in the style of the current one, nudged so it doesn't hide under it.
    func addLayer() {
        var layer = TextOverlay(text: "", mediaAspect: mediaAspect) // empty: typing fills it
        if let style = selectedLayer ?? layers.last {
            layer.weight = style.weight
            layer.italic = style.italic
            layer.color = style.color
            layer.brightness = style.brightness
            layer.relativeSize = style.relativeSize
            layer.scale = style.scale
        }
        let taken = Set(layers.map { Int(($0.center.y * 100).rounded()) })
        var y = 0.5
        while taken.contains(Int((y * 100).rounded())), y < 0.85 { y += 0.12 }
        layer.center = CGPoint(x: 0.5, y: y)
        layers.append(layer)
        select(layer.id)
        editingID = layer.id
    }

    /// Second tap (or double-tap) on a text: type into it on the canvas.
    func beginTyping(_ id: TextOverlay.ID) {
        select(id)
        editingID = id
    }

    func endTyping() {
        guard let id = editingID else { return }
        editingID = nil
        if layers.first(where: { $0.id == id })?.isEmpty == true {
            layers.removeAll { $0.id == id }
            if selectedID == id { selectedID = nil }
        }
    }

    func deleteSelected() {
        guard let selectedID else { return }
        layers.removeAll { $0.id == selectedID }
        if editingID == selectedID { editingID = nil }
        self.selectedID = nil
    }

    #if DEBUG
    func loadDemoPhoto() {
        let rect = CGRect(x: 0, y: 0, width: 1170, height: 2080)
        let gradient = CIFilter(name: "CILinearGradient", parameters: [
            "inputPoint0": CIVector(x: 0, y: 0),
            "inputPoint1": CIVector(x: rect.width, y: rect.height),
            "inputColor0": CIColor(red: 0.05, green: 0.08, blue: 0.25),
            "inputColor1": CIColor(red: 0.85, green: 0.45, blue: 0.25),
        ])!.outputImage!.cropped(to: rect)
        if let photo = try? PhotoSource(image: gradient) { replaceMedia(with: .photo(photo)) }
    }
    #endif

    func closeMedia() {
        if let playback {
            playback.pause()
            try? FileManager.default.removeItem(at: playback.url)
        }
        media = nil
        layers = []
        pristineLayers = []
        selectedID = nil
        editingID = nil
    }

    // MARK: Export

    func save() async {
        guard let media, !isExporting, hasVisibleText else { return }
        endTyping()
        let layers = layers.filter { !$0.isEmpty }
        playback?.pause()
        withAnimation(.spring(duration: 0.55, bounce: 0.12)) { exportState = .running(0) }

        // Let the card finish shrinking even when the export is instant.
        async let settle: Void = (try? await Task.sleep(for: .milliseconds(600))) ?? ()
        do {
            switch media {
            case .photo(let photo):
                report(0.1)
                let data = try await PhotoExporter.heicData(for: photo, layers: layers)
                report(0.85)
                try await PhotoLibrary.saveImage(data)
            case .video(let playback):
                let destination = FileManager.default.temporaryDirectory
                    .appendingPathComponent("BrighText-\(UUID().uuidString).mov")
                try await VideoExporter.export(source: playback.url, layers: layers, to: destination) { [weak self] value in
                    Task { @MainActor in self?.report(value * 0.95) }
                }
                try await PhotoLibrary.saveVideo(at: destination)
            }
            report(1)
            await settle
            try? await Task.sleep(for: .milliseconds(250)) // let the full bar register
            withAnimation(.spring(duration: 0.45, bounce: 0.25)) { exportState = .finished }
        } catch {
            await settle
            problem = Problem(title: "Couldn't Save", message: error.localizedDescription)
            withAnimation(.spring(duration: 0.5, bounce: 0.1)) { exportState = .idle }
        }
    }

    /// Only moves forward, and only while running.
    private func report(_ progress: Double) {
        if case .running(let current) = exportState, progress > current {
            exportState = .running(min(1, progress))
        }
    }

    /// ✕ after export: back to the editor with every layer intact.
    func returnToEditor() {
        withAnimation(.spring(duration: 0.5, bounce: 0.1)) { exportState = .idle }
    }

    /// "Back to Home" after export: close the media for a new edit.
    func goHome() {
        exportState = .idle
        closeMedia()
    }
}
