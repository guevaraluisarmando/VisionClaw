/*
 * Copyright (c) Meta Platforms, Inc. and affiliates.
 * All rights reserved.
 *
 * This source code is licensed under the license found in the
 * LICENSE file in the root directory of this source tree.
 */

//
// StreamSessionView.swift
//
// The app's front door. Phone mode joins a LiveKit room on sight -- camera,
// mic and the assistant all come up together; everything intelligent lives
// server-side. Glasses mode keeps the DAT streaming flow (assistant voice for
// glasses returns when their frames publish into the room as a track).
//

import LiveKit
import MWDATCore
import SwiftUI
import UIKit

struct StreamSessionView: View {
  let wearables: WearablesInterface?
  private let wearablesViewModel: WearablesViewModel?
  @StateObject private var viewModel: StreamSessionViewModel
  @StateObject private var liveKit = LiveKitSession()
  @AppStorage(CaptureSource.defaultsKey) private var captureSourceRaw = CaptureSource.iPhoneCamera.rawValue
  @AppStorage("dualEngineV1") private var intelligenceRaw = "gemini"
  @AppStorage(SettingsManager.assistiveModeKey) private var assistiveMode = false
  @State private var glassesAutoStarted = false

  private var captureSource: CaptureSource {
    CaptureSource(rawValue: captureSourceRaw) ?? .iPhoneCamera
  }

  private var glassesPlaceholder: (title: String, caption: String) {
    switch viewModel.glassesIssue {
    case .sdkUnavailable:
      return ("Glasses unavailable", "The glasses SDK is not available on this device.")
    case .permissionNeeded:
      return ("Glasses permission needed", "Allow it in the Meta AI app.")
    case .hingesClosed:
      return ("Glasses folded", "Open the hinges to start streaming.")
    case .reconnecting:
      return ("Reconnecting to glasses", "Make sure your glasses are on and the hinges are open.")
    case nil:
      return ("Put on your glasses",
              "Open the hinges and put them on. The camera turns off when they're folded or off your face.")
    }
  }

  init(wearables: WearablesInterface?, wearablesVM: WearablesViewModel?) {
    self.wearables = wearables
    self.wearablesViewModel = wearablesVM
    self._viewModel = StateObject(wrappedValue: StreamSessionViewModel(wearables: wearables))
  }

  var body: some View {
    ZStack {
      if captureSource == .iPhoneCamera {
        LiveKitStreamView(session: liveKit)
      } else if viewModel.isStreaming {
        // Glasses are just another camera: same call screen, same agent, with
        // DAT frames bridged into the room via pushGlassesFrame.
        LiveKitStreamView(session: liveKit, glassesPlaceholder: glassesPlaceholder)
      } else if let wearablesViewModel {
        if wearablesViewModel.registrationState == .registered || wearablesViewModel.hasMockDevice {
          // No start-choice interstitial: registered glasses go straight to
          // the call screen, auto-starting the stream once per entry, then
          // re-attempting on a slow cadence while the glasses are asleep --
          // the placeholder is the only voice for the wait.
          LiveKitStreamView(session: liveKit, glassesPlaceholder: glassesPlaceholder)
            .task {
              guard !glassesAutoStarted else { return }
              glassesAutoStarted = true
              NSLog("[Stream] auto-start begin (waiting on glasses wake + BT handshake)")
              await viewModel.handleStartStreaming()
              // Poll fast so the loop reacts the instant the stream is up, and
              // re-attempt the start every ~10s while the glasses are still waking
              // (up to ~90s). The video itself is driven by the streamingStatus
              // onChange, so this loop only governs retries, not the reveal.
              for tick in 0..<180 {
                if viewModel.isStreaming || captureSource != .glasses { break }
                try? await Task.sleep(nanoseconds: 500_000_000)
                if tick > 0, tick % 20 == 0 { await viewModel.handleStartStreaming() }
              }
            }
        } else {
          HomeScreenView(viewModel: wearablesViewModel)
        }
      } else {
        Color.black.edgesIgnoringSafeArea(.all)
      }
    }
    .task {
      viewModel.onDecodedFrame = { [weak liveKit] pixelBuffer in
        liveKit?.pushGlassesFrame(pixelBuffer)
      }
      if captureSource == .iPhoneCamera {
        await liveKit.start()
      }
    }
    .onChange(of: viewModel.streamingStatus) { status in
      // Glasses mode: the call rides the DAT stream's lifecycle. Open the room
      // only once frames are actually flowing (.streaming), so the buffer-track
      // publish has a frame to settle its dimensions instead of timing out. A
      // transient .waiting (glasses briefly asleep) keeps the call alive; only
      // a real .stopped ends it. Gating on isStreaming (which is true during
      // .waiting) opened the room before any frame and made the publish race.
      guard captureSource == .glasses else { return }
      Task {
        if status == .streaming {
          await liveKit.start()
        } else if status == .stopped, liveKit.isActive {
          await liveKit.stop()
        }
      }
    }
    .onChange(of: intelligenceRaw) { _ in
      // The brain is chosen at session start (room-token metadata), so a live
      // call redials itself to apply the switch -- the user flips a toggle and
      // three seconds later the other model picks up.
      Task {
        if liveKit.isActive {
          await liveKit.stop()
          await liveKit.start()
        }
      }
    }
    .onChange(of: assistiveMode) { _ in
      // The prompt profile is fixed at session start too; redial like an
      // engine switch so the change is heard on the very next reply.
      Task {
        if liveKit.isActive {
          await liveKit.stop()
          await liveKit.start()
        }
      }
    }
    // Siri, Shortcuts and the Action Button (CallIntents.swift). Start never
    // hangs up a live call; in glasses mode it wakes the stream, whose
    // .streaming status opens the call as usual.
    .onReceive(CallCommands.shared.startRequests) { _ in
      Task {
        guard !liveKit.isActive else { return }
        if captureSource == .glasses, !viewModel.isStreaming {
          await viewModel.handleStartStreaming()
        } else {
          await liveKit.start()
        }
      }
    }
    .onReceive(CallCommands.shared.endRequests) { _ in
      Task {
        if liveKit.isActive { await liveKit.stop() }
      }
    }
    .onChange(of: captureSourceRaw) { newRaw in
      glassesAutoStarted = false
      Task {
        if CaptureSource(rawValue: newRaw) == .iPhoneCamera {
          if viewModel.isStreaming { await viewModel.stopSession() }
          await liveKit.start()
        } else {
          await liveKit.stop()
        }
      }
    }
    .onChange(of: viewModel.glassesIssue) { issue in
      // The placeholder is the app's only voice for a dropped glasses link, so
      // read it out -- otherwise losing the stream is silent.
      guard captureSource == .glasses,
            issue == StreamSessionViewModel.GlassesIssue.reconnecting else { return }
      let placeholder = glassesPlaceholder
      A11y.announce("\(placeholder.title). \(placeholder.caption)")
    }
    .alert("Error", isPresented: $viewModel.showError) {
      Button("OK") { viewModel.dismissError() }
    } message: {
      Text(viewModel.errorMessage)
    }
  }
}

@MainActor
struct EconomyCallView: View {
  @StateObject private var call = LiveKitSession()
  @StateObject private var camera: StreamSessionViewModel
  @AppStorage("dualEngineV1") private var engine = "gemini"
  @State private var armed = false
  @State private var closing = false
  @State private var deadline: Date?
  @State private var idleEnd = Date().addingTimeInterval(60)
  @State private var now = Date()
  @State private var route = ""
  @State private var cameraTask: Task<Void, Never>?
  @Environment(\.scenePhase) private var phase
  let supported: Bool
  let finish: () -> Void

  init(wearables: WearablesInterface?, finish: @escaping () -> Void) {
    _camera = StateObject(wrappedValue: StreamSessionViewModel(wearables: wearables))
    supported = wearables != nil
    self.finish = finish
  }

  private var status: String {
    switch call.state {
    case .failed(let error): return error
    case .disconnected: return "Sin conexión"
    case .connecting: return "Conectando…"
    case .connected:
      switch call.agentStatus {
      case .listening: return "Escuchando"
      case .speaking: return "JARVIS está hablando"
      case .thinking: return "Pensando…"
      case .left: return "El agente se desconectó"
      default: return "Esperando al agente…"
      }
    }
  }

  var body: some View {
    ScrollView {
      VStack(spacing: 18) {
        Text("JARVIS").font(.title.bold())
        Text(status).font(.headline)
        DualEnginePicker().disabled(call.state == .connecting || closing)
        Text(route).font(.footnote)
        InboxButton()
        Button("Finalizar y volver", role: .destructive) { Task { await end() } }
          .buttonStyle(.bordered).disabled(closing)
        if call.state == .connected {
          Text("Cierre por inactividad en \(max(0, Int(ceil(idleEnd.timeIntervalSince(now))))) s")
            .font(.caption).foregroundStyle(.secondary)
          if let deadline {
            if let track = call.localVideoTrack, camera.streamingStatus == .streaming {
              SwiftUIVideoView(track, layoutMode: .fill).frame(height: 220).clipped()
            }
            Text("Visión solicitada · \(max(0, Int(ceil(deadline.timeIntervalSince(now))))) s")
            Button("Detener cámara", role: .destructive) { Task { await stopCamera() } }
          } else {
            Label("Solo voz", systemImage: "video.slash")
            if supported {
              Button("Mirar con Oakley · 15 s") { look() }.buttonStyle(.borderedProminent)
              Toggle("Permitir «Jarvis, mira esto»", isOn: $armed)
              Text("Con la app visible, la frase transcrita puede activar la cámara de los lentes. Otra persona también podría decirla. Primero vincula tus Oakley con la app.")
                .font(.footnote).foregroundStyle(.secondary)
            }
          }
          if camera.glassesIssue != nil {
            Text("Comprueba la conexión de los lentes y el permiso de cámara en Meta AI.")
          }
          if let caption = call.caption { Text(caption.text).italic() }
        }
      }.padding()
    }
    .task(id: engine) {
      call.economyMode = true
      if call.isActive {
        await stopCamera()
        await call.stop()
      }
      guard !closing, !Task.isCancelled else { return }
      await call.start()
      idleEnd = Date().addingTimeInterval(60)
      while !Task.isCancelled && !closing && call.state == .connected {
        now = Date()
        route = call.audioRoute
        if call.localSpeaking || call.agentStatus == .speaking {
          idleEnd = now.addingTimeInterval(60)
        }
        if let deadline, now >= deadline { await stopCamera() }
        if now >= idleEnd { await end(); return }
        try? await Task.sleep(nanoseconds: 250_000_000)
      }
    }
    .onChange(of: call.lookRequest) { _ in if armed { look() } }
    .onChange(of: call.state) { state in
      if state != .connected && deadline != nil { Task { await stopCamera() } }
    }
    .onChange(of: phase) { value in
      if value == .background && deadline != nil { Task { await stopCamera() } }
    }
    .onReceive(CallCommands.shared.endRequests) { _ in Task { await end() } }
    .onDisappear { Task { await end() } }
  }

  private func look() {
    guard supported, phase == .active, deadline == nil, !closing, call.state == .connected else { return }
    idleEnd = Date().addingTimeInterval(60)
    deadline = Date().addingTimeInterval(15)
    camera.onDecodedFrame = { [weak call] buffer in call?.pushGlassesFrame(buffer) }
    cameraTask = Task { await camera.handleStartStreaming() }
  }

  private func stopCamera() async {
    cameraTask?.cancel()
    cameraTask = nil
    camera.onDecodedFrame = nil
    await camera.stopSession()
    deadline = nil
  }

  private func end() async {
    guard !closing else { return }
    closing = true
    await stopCamera()
    await call.stop()
    finish()
  }
}
