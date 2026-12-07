//
//  BrighTextApp.swift
//  BrighText
//
//  Created by Nino.
//  © 2026 Nino. All rights reserved.
//

import SwiftUI

@main
struct BrighTextApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

struct ContentView: View {
    @State private var model = EditorModel()

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if model.media != nil {
                EditorView(model: model)
                    .transition(.opacity)
            } else {
                WelcomeView(model: model)
                    .transition(.opacity)
            }
        }
        .animation(.smooth(duration: 0.35), value: model.media != nil)
        .preferredColorScheme(.dark)
        #if DEBUG
        .task {
            // `-demoPhoto` opens a generated photo, handy for screenshots and UI checks.
            let arguments = ProcessInfo.processInfo.arguments
            if arguments.contains("-demoPhoto") { model.loadDemoPhoto() }
            // `-demoTyping "some text"` types into the first layer on the canvas.
            if let i = arguments.firstIndex(of: "-demoTyping"), i + 1 < arguments.count,
               let id = model.layers.first?.id {
                model.update(id) { $0.text = arguments[i + 1] }
                try? await Task.sleep(for: .seconds(0.5))
                model.beginTyping(id)
            }
            if arguments.contains("-demoSave") {
                try? await Task.sleep(for: .seconds(1.5))
                await model.save()
            }
        }
        #endif
        .alert(model.problem?.title ?? "", isPresented: problemBinding) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.problem?.message ?? "")
        }
    }

    private var problemBinding: Binding<Bool> {
        Binding(get: { model.problem != nil },
                set: { if !$0 { model.problem = nil } })
    }
}
