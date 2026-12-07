//
//  EditorView.swift
//  BrighText
//
//  Created by Nino.
//  © 2026 Nino. All rights reserved.
//

import SwiftUI

enum EditorTool: String, CaseIterable, Identifiable {
    case font, color, glow

    var id: String { rawValue }

    var title: String {
        switch self {
        case .font: "Font"
        case .color: "Color"
        case .glow: "Glow"
        }
    }

    var symbol: String {
        switch self {
        case .font: "textformat"
        case .color: "paintpalette"
        case .glow: "sun.max"
        }
    }
}

/// Transient state of the canvas gestures.
private struct GestureState {
    var dragStarted = false
    var dragLayer: TextOverlay.ID?
    var dragOrigin: CGPoint?
    var dragMoved = false
    /// The touched layer was already selected when the touch began (a second tap types).
    var touchedSelected = false
    var multiTouch = false
    var pinchOrigin: Double?
    var rotationOrigin: Double?
    var position = PositionSnapper()
    var angle = AngleSnapper()
}

struct EditorView: View {
    @Bindable var model: EditorModel
    @State private var tool: EditorTool? = {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-demoFont") { return .font }
        #endif
        return .glow
    }()
    @State private var gesture = GestureState()
    @State private var snapTick = 0
    @State private var confirmDiscard = false
    /// Height of the screen not covered by the keyboard (full height when it's down).
    @State private var visibleHeight: CGFloat = .infinity
    @FocusState private var textFocused: Bool

    private var phase: ExportState.Phase { model.exportState.phase }
    private var isEditing: Bool { phase == .editing }
    private var isTyping: Bool { model.editingID != nil }

    var body: some View {
        ZStack {
            // Measures the area above the keyboard, to lift the text being typed into view.
            Color.clear
                .ignoresSafeArea(.container)
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { visibleHeight = $0 }

            GeometryReader { geometry in
                let screen = CGRect(origin: .zero, size: geometry.size)
                let media = fittedRect(for: model.mediaSize, in: screen)
                let card = CardLayout(media: media, screen: screen)
                let lift = typingLift(media: media)
                ZStack {
                    canvas(media: media, card: card)
                    if isEditing {
                        guides(media: media)
                        selectionOutline(media: media)
                        gestureSurface(media: media)
                    } else {
                        ExportStatus(state: model.exportState)
                            .frame(width: min(max(card.rect.width * 0.7, 140), 220), height: 64)
                            .position(x: card.rect.midX, y: card.rect.maxY + 44)
                            // Appears once the card has mostly settled; leaves immediately.
                            .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.25).delay(0.35)),
                                                    removal: .opacity.animation(.easeOut(duration: 0.15))))
                    }
                }
                .frame(width: screen.width, height: screen.height)
                .offset(y: lift)
                .animation(.smooth(duration: 0.3), value: lift)
            }
            .ignoresSafeArea()

            hiddenTextField

            VStack(spacing: 0) {
                topBar
                Spacer(minLength: 0)
                if isEditing && !isTyping {
                    bottomControls
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                } else if phase == .finished {
                    homeButton
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        }
        .animation(.snappy(duration: 0.25), value: tool)
        .animation(.snappy(duration: 0.25), value: isTyping)
        .animation(.easeOut(duration: 0.15), value: gesture.position.snappedX)
        .animation(.easeOut(duration: 0.15), value: gesture.position.snappedY)
        .sensoryFeedback(.impact(weight: .light, intensity: 0.7), trigger: snapTick)
        .sensoryFeedback(trigger: phase) { _, new in new == .finished ? .success : nil }
        .onChange(of: model.editingID) { _, id in
            textFocused = id != nil
        }
        .onChange(of: textFocused) { _, focused in
            // Keyboard dismissed (Done, swipe, or another tap): leave typing mode.
            if !focused { model.endTyping() }
        }
        .onAppear { textFocused = model.editingID != nil }
        .alert("Discard this edit?", isPresented: $confirmDiscard) {
            Button("Discard", role: .destructive) { model.closeMedia() }
            Button("Keep Editing", role: .cancel) {}
        } message: {
            Text("Your text and changes will be lost.")
        }
    }

    // MARK: Typing

    /// Off-screen field that receives the keyboard; the text itself shows on the canvas.
    private var hiddenTextField: some View {
        TextField("", text: editingTextBinding, axis: .vertical)
            .focused($textFocused)
            .autocorrectionDisabled(false)
            .textInputAutocapitalization(.sentences)
            .frame(width: 1, height: 1)
            .opacity(0.02)
            .allowsHitTesting(false)
            .accessibilityLabel("Text")
            .position(x: -50, y: -50)
    }

    private var editingTextBinding: Binding<String> {
        Binding {
            model.layers.first { $0.id == model.editingID }?.text ?? ""
        } set: { newValue in
            guard let id = model.editingID else { return }
            model.update(id) { $0.text = newValue }
        }
    }

    /// While typing, slides the canvas up so the text sits above the keyboard.
    private func typingLift(media: CGRect) -> CGFloat {
        guard isEditing, let id = model.editingID, visibleHeight.isFinite,
              let layer = model.layers.first(where: { $0.id == id }) else { return 0 }
        let frame = LayerFrame(layer: layer, mediaRect: media)
        let bottom = frame.center.y + max(frame.size.height, layer.fontSize(for: media.size) * 1.2) / 2 + 24
        guard bottom > visibleHeight else { return 0 }
        return max(visibleHeight * 0.45 - frame.center.y, -media.height)
    }

    // MARK: Canvas

    /// The media; during export it shrinks into a rounded card above the progress bar.
    private func canvas(media: CGRect, card: CardLayout) -> some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !isTyping)) { timeline in
            HDRCanvas(source: model.canvasSource, layers: model.layers,
                      caret: isTyping && isEditing ? model.layers.first { $0.id == model.editingID } : nil,
                      caretOpacity: Self.caretBlink(at: timeline.date))
        }
            .mask {
                RoundedRectangle(cornerRadius: isEditing ? 0 : 14 / card.scale, style: .continuous)
                    .frame(width: media.width, height: media.height)
                    .position(x: media.midX, y: media.midY)
            }
            .scaleEffect(isEditing ? 1 : card.scale)
            .offset(isEditing ? .zero : card.offset)
            .allowsHitTesting(false)
    }

    /// iOS-style caret blink, with soft edges.
    private static func caretBlink(at date: Date) -> Double {
        let phase = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.06) / 1.06
        let x = 0.5 + 0.5 * cos(phase * 2 * .pi)
        return min(1, max(0, (x - 0.25) * 2.2))
    }

    @ViewBuilder
    private func guides(media: CGRect) -> some View {
        let color = Color.white.opacity(0.75)
        if gesture.dragMoved && gesture.position.snappedX {
            Rectangle().fill(color)
                .frame(width: 1, height: media.height)
                .position(x: media.midX, y: media.midY)
                .allowsHitTesting(false)
                .transition(.opacity)
        }
        if gesture.dragMoved && gesture.position.snappedY {
            Rectangle().fill(color)
                .frame(width: media.width, height: 1)
                .position(x: media.midX, y: media.midY)
                .allowsHitTesting(false)
                .transition(.opacity)
        }
    }

    @ViewBuilder
    private func selectionOutline(media: CGRect) -> some View {
        if let layer = model.selectedLayer {
            let frame = LayerFrame(layer: layer, mediaRect: media)
            let fontSize = layer.fontSize(for: media.size)
            SelectionOutline(size: CGSize(width: max(frame.size.width, fontSize * 0.8),
                                          height: max(frame.size.height, fontSize * 1.2)))
                .rotationEffect(.radians(frame.rotation))
                .position(frame.center)
                .id(layer.id)
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
        }
    }

    private func gestureSurface(media: CGRect) -> some View {
        Color.clear
            .contentShape(Rectangle())
            .gesture(dragGesture(media: media))
            .simultaneousGesture(pinchGesture)
            .simultaneousGesture(rotateGesture)
            .accessibilityElement()
            .accessibilityLabel("Canvas")
            .accessibilityHint("Tap a text to select it. Drag to move it, pinch to resize, rotate with two fingers.")
    }

    // MARK: Gestures

    /// One gesture for tap and drag, so selection happens on touch-down with no delay.
    private func dragGesture(media: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if !gesture.dragStarted {
                    gesture.dragStarted = true
                    let hit = model.layers.hitLayer(at: value.startLocation, mediaRect: media)
                        ?? editingLayerHit(at: value.startLocation, media: media)
                    gesture.dragLayer = hit
                    gesture.touchedSelected = hit != nil && hit == model.selectedID
                    if let hit {
                        withAnimation(.easeOut(duration: 0.18)) { model.select(hit) }
                        gesture.dragOrigin = model.selectedLayer?.center
                        if let origin = gesture.dragOrigin {
                            gesture.position.prime(origin, canvasSize: media.size)
                        }
                    }
                }
                guard let id = gesture.dragLayer, let origin = gesture.dragOrigin,
                      media.width > 0, media.height > 0 else { return }
                if !gesture.dragMoved {
                    guard hypot(value.translation.width, value.translation.height) > 3 else { return }
                    gesture.dragMoved = true
                }
                let proposed = CGPoint(x: origin.x + value.translation.width / media.width,
                                       y: origin.y + value.translation.height / media.height)
                let (snapped, didSnap) = gesture.position.apply(proposed, canvasSize: media.size)
                if didSnap { snapTick += 1 }
                model.update(id) {
                    $0.center = CGPoint(x: snapped.x.clamped(to: 0...1), y: snapped.y.clamped(to: 0...1))
                }
            }
            .onEnded { _ in
                if !gesture.dragMoved && !gesture.multiTouch {
                    handleTap(on: gesture.dragLayer)
                }
                gesture.dragStarted = false
                gesture.dragLayer = nil
                gesture.dragOrigin = nil
                gesture.dragMoved = false
                gesture.position.reset()
                if gesture.pinchOrigin == nil && gesture.rotationOrigin == nil { gesture.multiTouch = false }
            }
    }

    private func handleTap(on layer: TextOverlay.ID?) {
        guard let layer else {
            // Empty space ends typing and deselects.
            withAnimation(.easeOut(duration: 0.18)) {
                model.endTyping()
                model.select(nil)
            }
            return
        }
        // First tap selects; tapping the selected text again (or a double-tap) types into it.
        if gesture.touchedSelected && model.editingID != layer {
            model.beginTyping(layer)
        }
    }

    /// The layer being typed into is still hittable while it's empty.
    private func editingLayerHit(at point: CGPoint, media: CGRect) -> TextOverlay.ID? {
        guard let id = model.editingID, let layer = model.layers.first(where: { $0.id == id }) else { return nil }
        return LayerFrame(layer: layer, mediaRect: media).contains(point) ? id : nil
    }

    private var pinchGesture: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                guard let id = model.selectedID else { return }
                gesture.multiTouch = true
                // Pinch scales the whole block uniformly; the line breaks don't change.
                let origin = gesture.pinchOrigin ?? model.selectedLayer?.scale ?? 1
                gesture.pinchOrigin = origin
                model.update(id) { $0.scale = $0.clampedScale(origin * value.magnification) }
            }
            .onEnded { _ in
                gesture.pinchOrigin = nil
                if !gesture.dragStarted && gesture.rotationOrigin == nil { gesture.multiTouch = false }
            }
    }

    private var rotateGesture: some Gesture {
        RotateGesture(minimumAngleDelta: .degrees(1))
            .onChanged { value in
                guard let id = model.selectedID else { return }
                gesture.multiTouch = true
                if gesture.rotationOrigin == nil {
                    let start = model.selectedLayer?.rotation ?? 0
                    gesture.rotationOrigin = start
                    gesture.angle.prime(start)
                }
                let (angle, didSnap) = gesture.angle.apply((gesture.rotationOrigin ?? 0) + value.rotation.radians)
                if didSnap { snapTick += 1 }
                model.update(id) { $0.rotation = angle }
            }
            .onEnded { _ in
                gesture.rotationOrigin = nil
                gesture.angle.reset()
                if !gesture.dragStarted && gesture.pinchOrigin == nil { gesture.multiTouch = false }
            }
    }

    // MARK: Chrome

    private var topBar: some View {
        HStack(spacing: 12) {
            switch phase {
            case .editing:
                CircleIconButton(systemImage: "xmark", label: "Close") {
                    textFocused = false
                    if model.hasEdits { confirmDiscard = true } else { model.closeMedia() }
                }
                Spacer()
                if let playback = model.playback {
                    CircleIconButton(systemImage: playback.isPlaying ? "pause.fill" : "play.fill",
                                     label: playback.isPlaying ? "Pause" : "Play") {
                        playback.togglePlayback()
                    }
                }
                if model.selectedID != nil {
                    CircleIconButton(systemImage: "trash", label: "Delete Text") {
                        withAnimation(.easeOut(duration: 0.2)) { model.deleteSelected() }
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.8)))
                }
                if isTyping { doneButton } else { saveButton }
            case .exporting:
                Color.clear.frame(height: 44)
            case .finished:
                CircleIconButton(systemImage: "xmark", label: "Back to Editor") {
                    model.returnToEditor()
                }
                .transition(.opacity.combined(with: .scale(scale: 0.8)))
                Spacer()
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .animation(.easeOut(duration: 0.2), value: model.selectedID)
    }

    private var doneButton: some View {
        Button {
            textFocused = false
            model.endTyping()
        } label: {
            Text("Done")
                .font(.headline)
                .padding(.horizontal, 20)
                .frame(height: 44)
                .background(.white, in: Capsule())
                .foregroundStyle(.black)
        }
        .buttonStyle(.plain)
    }

    private var homeButton: some View {
        Button {
            model.goHome()
        } label: {
            Text("Back to Home")
                .font(.headline)
                .frame(maxWidth: .infinity)
                .frame(height: 54)
                .background(.white, in: Capsule())
                .foregroundStyle(.black)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 28)
        .padding(.bottom, 16)
    }

    private var saveButton: some View {
        Button {
            textFocused = false
            Task { await model.save() }
        } label: {
            Text("Save")
                .font(.headline)
                .padding(.horizontal, 20)
                .frame(height: 44)
                .background(.white, in: Capsule())
                .foregroundStyle(.black)
        }
        .buttonStyle(.plain)
        .disabled(!model.hasVisibleText)
        .opacity(model.hasVisibleText ? 1 : 0.5)
    }

    private var bottomControls: some View {
        VStack(spacing: 10) {
            if let tool, model.selectedID != nil {
                ToolPanel(tool: tool, layer: selectedLayerBinding)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .id(tool)
            }
            toolBar
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 4)
    }

    private var selectedLayerBinding: Binding<TextOverlay> {
        Binding(get: { model.selectedLayer ?? TextOverlay() },
                set: { model.selectedLayer = $0 })
    }

    /// Compact floating bar that hugs its four buttons, centered above the home indicator.
    private var toolBar: some View {
        HStack(spacing: 2) {
            toolButton(title: "Add", symbol: "plus", selected: false, enabled: true) {
                withAnimation(.easeOut(duration: 0.18)) { model.addLayer() }
            }
            ForEach(EditorTool.allCases) { item in
                toolButton(title: item.title, symbol: item.symbol, selected: tool == item,
                           enabled: model.selectedID != nil) {
                    tool = tool == item ? nil : item
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 3)
        .glassBackground(in: Capsule())
        .fixedSize()
        .frame(maxWidth: .infinity)
    }

    private func toolButton(title: String, symbol: String, selected: Bool, enabled: Bool,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 18, weight: .medium))
                    .frame(height: 22)
                Text(title)
                    .font(.caption2.weight(.medium))
            }
            .frame(width: 58, height: 52)
            .contentShape(Rectangle())
            .foregroundStyle(selected && enabled ? Color.white : Color.white.opacity(enabled ? 0.55 : 0.25))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(title == "Add" ? "Add Text" : title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Where the media card sits during export: centered, a little above the middle.
private struct CardLayout {
    let scale: CGFloat
    let offset: CGSize
    let rect: CGRect

    init(media: CGRect, screen: CGRect) {
        guard media.width > 0, media.height > 0 else {
            scale = 1; offset = .zero; rect = media
            return
        }
        let s = min(screen.width * 0.64 / media.width, screen.height * 0.52 / media.height, 1)
        let center = CGPoint(x: screen.midX, y: screen.midY - 30)
        // scaleEffect scales about the view's center (the screen center).
        let scaledCenter = CGPoint(x: screen.midX + (media.midX - screen.midX) * s,
                                   y: screen.midY + (media.midY - screen.midY) * s)
        scale = s
        offset = CGSize(width: center.x - scaledCenter.x, height: center.y - scaledCenter.y)
        rect = CGRect(x: center.x - media.width * s / 2, y: center.y - media.height * s / 2,
                      width: media.width * s, height: media.height * s)
    }
}

/// Thin, soft outline around the selected text. Never rendered into exports.
/// The welcome screen's typewriter uses the same outline.
struct SelectionOutline: View {
    let size: CGSize
    private let padding: CGFloat = 8

    var body: some View {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(Color.white.opacity(0.6), lineWidth: 1)
            .shadow(color: .black.opacity(0.25), radius: 1.5)
            .frame(width: size.width + 2 * padding, height: size.height + 2 * padding)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Progress bar that fills with the real export progress, then turns into a checkmark.
private struct ExportStatus: View {
    let state: ExportState

    var body: some View {
        ZStack {
            switch state {
            case .running(let progress):
                Capsule()
                    .fill(.white.opacity(0.18))
                    .frame(height: 4)
                    .overlay(alignment: .leading) {
                        GeometryReader { bar in
                            Capsule()
                                .fill(.white)
                                .frame(width: bar.size.width * progress)
                                .animation(.linear(duration: 0.2), value: progress)
                        }
                    }
                    .transition(.scale(scale: 0.2).combined(with: .opacity))
                    .accessibilityElement()
                    .accessibilityLabel("Saving")
                    .accessibilityValue("\(Int(progress * 100)) percent")
            case .finished:
                VStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 30, weight: .regular))
                        .foregroundStyle(.white)
                    Text("Saved to Photos")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .transition(.scale(scale: 0.4).combined(with: .opacity))
            case .idle:
                EmptyView()
            }
        }
    }
}

