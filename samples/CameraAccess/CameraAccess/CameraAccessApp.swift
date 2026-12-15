/*
 * Copyright (c) Meta Platforms, Inc. and affiliates.
 * All rights reserved.
 *
 * This source code is licensed under the license found in the
 * LICENSE file in the root directory of this source tree.
 */

//
// CameraAccessApp.swift
//
// VisionClaw is a vision assistant first: the app opens looking at the world
// through the phone camera with voice already listening. Glasses are a capture
// source chosen in Settings, not a decision the user has to make at launch --
// the connect/registration flow appears only when that source is selected.
//

import AuthenticationServices
import Foundation
import MWDATCore
import Security
import SwiftUI

#if canImport(MWDATMockDevice)
import MWDATMockDevice
#endif

@main
struct CameraAccessApp: App {
  /// nil when the Wearables SDK could not start (no hardware, e.g. the
  /// simulator). Accessing `Wearables.shared` after a failed `configure()`
  /// traps, so nothing glasses-related may be built in that case. The camera
  /// experience does not depend on it.
  private let wearables: WearablesInterface?

  init() {
    var available: WearablesInterface?
    do {
      try Wearables.configure()
      available = Wearables.shared
    } catch {
      NSLog("[CameraAccess] Wearables SDK unavailable: \(error)")
    }
    self.wearables = available
  }

  var body: some Scene {
    WindowGroup {
      VisionRootView(wearables: wearables)
    }
  }
}

/// Camera-first root. The stream view is always the front door; what varies
/// with the Wearables SDK is only whether the glasses affordances exist.
struct VisionRootView: View {
  let wearables: WearablesInterface?
  /// `-openSettings` presents Settings at launch, so screens can be captured
  /// on a simulator with no GUI to tap through.
  @State private var showSettings = ProcessInfo.processInfo.arguments.contains("-openSettings")
  @State private var economy = false
  @State private var paired = false
  @State private var linking = false
  @State private var linkError = false
  @State private var started = false
  @AppStorage(CaptureSource.defaultsKey) private var source = CaptureSource.iPhoneCamera.rawValue
  @State private var needsAccessCode = !GeminiConfig.isAgentConfigured

  var body: some View {
    Group {
      if needsAccessCode {
        AccessCodeView(onUnlocked: { needsAccessCode = false })
      } else if economy {
        EconomyCallView(wearables: paired ? wearables : nil) { economy = false }
      } else if !started {
        ScrollView {
        VStack(spacing: 22) {
          Text("JARVIS").font(.largeTitle.bold())
          Text("LiveKit y Google Gemini recibirán el audio de la llamada y las imágenes cuando actives una cámara.")
            .multilineTextAlignment(.center)
          if let wearables {
            if paired {
              Label("App vinculada a Meta", systemImage: "checkmark.circle")
            } else {
              Button(linking ? "Vinculando…" : "Vincular Oakley en Meta AI") {
                linking = true
                linkError = false
                Task {
                  do { try await wearables.startRegistration() }
                  catch { linkError = true }
                  linking = false
                }
              }.disabled(linking)
              if linkError { Text("No se completó la vinculación. Revisa Meta AI.").font(.footnote) }
            }
          }
          Button("Solo voz · ahorro") {
            source = CaptureSource.glasses.rawValue
            economy = true
          }.buttonStyle(.borderedProminent)
          Text("Cámara apagada. Vincula los lentes antes de llamar si quieres usar la visión por 15 segundos. Cierre tras 60 segundos de inactividad.")
            .font(.footnote).multilineTextAlignment(.center)
          Divider()
          Text("Video continuo").font(.headline)
          Button("Iniciar con Oakley Meta") {
            source = CaptureSource.glasses.rawValue
            started = true
          }
          .buttonStyle(.borderedProminent)
          .disabled(wearables == nil)
          Button("Iniciar con iPhone") {
            source = CaptureSource.iPhoneCamera.rawValue
            started = true
          }
          .buttonStyle(.bordered)
          Button("Olvidar acceso", role: .destructive) {
            PrivateGateway.clear()
            needsAccessCode = true
          }
        }.padding()
        }
      } else if let wearables {
        GlassesCapableRootView(wearables: wearables)
      } else {
        StreamSessionView(wearables: nil, wearablesVM: nil)
      }
    }
    .task {
      guard let wearables else { return }
      paired = wearables.registrationState == .registered
      for await value in wearables.registrationStateStream() {
        if Task.isCancelled { break }
        paired = value == .registered
      }
    }
    // Meta AI redirects back here to complete glasses registration. Handle the
    // callback at the ROOT so it fires no matter which screen is showing --
    // including the access-code gate. When it lived only inside the unlocked
    // glasses screen, a callback that arrived while that screen was not mounted
    // was dropped, so the DAT grant never completed and connecting looped back
    // to Meta AI forever.
    .onOpenURL { url in
      guard wearables != nil,
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
        components.queryItems?.contains(where: { $0.name == "metaWearablesAction" }) == true
      else { return }
      Task {
        do {
          _ = try await Wearables.shared.handleUrl(url)
          NSLog("[CameraAccess] handleUrl completed")
        } catch {
          NSLog("[CameraAccess] handleUrl failed: \(error.localizedDescription)")
        }
      }
    }
    .sheet(isPresented: $showSettings) { SettingsView() }
  }
}

struct AccessCodeView: View {
  let onUnlocked: () -> Void
  @State private var address = ""
  @State private var code = ""
  @State private var busy = false
  @State private var message = ""

  var body: some View {
    NavigationView {
      Form {
        Section(header: Text("Servidor privado")) {
          TextField("https://equipo.red.ts.net", text: $address)
            .autocapitalization(.none).disableAutocorrection(true).keyboardType(.URL)
          SecureField("Código de VerCodigo.cmd", text: $code)
            .autocapitalization(.none).disableAutocorrection(true)
        }
        Text("Al iniciar una llamada, LiveKit y Google Gemini recibirán el audio y las imágenes de la cámara seleccionada.")
        Button(busy ? "Comprobando…" : "Conectar") {
          busy = true
          Task { await connect() }
        }.disabled(busy)
        if !message.isEmpty { Text(message).foregroundColor(.red) }
      }.navigationTitle("JARVIS")
    }
  }

  @MainActor private func connect() async {
    defer { busy = false }
    let host = address.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    let secret = code.trimmingCharacters(in: .whitespacesAndNewlines)
    guard PrivateGateway.allowed(host), let url = URL(string: host + "/apps") else {
      message = "Usa la dirección HTTPS de tu PC en Tailscale, sin /health."
      return
    }
    guard secret.range(of: "^[0-9a-f]{32}$", options: .regularExpression) != nil else {
      message = "Revisa el código de 32 caracteres de VerCodigo.cmd."
      return
    }
    var request = URLRequest(url: url, timeoutInterval: 15)
    request.setValue("Bearer " + secret, forHTTPHeaderField: "Authorization")
    do {
      let (_, response) = try await PrivateGateway.session.data(for: request)
      guard (response as? HTTPURLResponse)?.statusCode == 200 else {
        message = "Acceso rechazado. Revisa el código de JARVIS."
        return
      }
      guard PrivateGateway.save(host, secret) else {
        message = "No se pudo guardar el acceso en el llavero del iPhone."
        return
      }
      SettingsManager.shared.intelligenceEngine = .gemini
      code = ""
      onUnlocked()
    } catch {
      message = "No se pudo conectar. Comprueba Tailscale y JARVIS."
    }
  }
}

/// The full app when the glasses SDK is present: the same camera-first stream
/// view, plus the registration overlay and mock-device debug menu that only
/// make sense with the SDK available.
private struct GlassesCapableRootView: View {
  let wearables: WearablesInterface
  @StateObject private var viewModel: WearablesViewModel

  #if canImport(MWDATMockDevice)
  // Debug menu for simulating device connections during development
  @StateObject private var debugMenuViewModel = DebugMenuViewModel(mockDeviceKit: MockDeviceKit.shared)
  #endif

  init(wearables: WearablesInterface) {
    self.wearables = wearables
    self._viewModel = StateObject(wrappedValue: WearablesViewModel(wearables: wearables))
  }

  var body: some View {
    StreamSessionView(wearables: wearables, wearablesVM: viewModel)
      // Show error alerts for view model failures
      .alert("Error", isPresented: $viewModel.showError) {
        Button("OK") { viewModel.dismissError() }
      } message: {
        Text(viewModel.errorMessage)
      }
      #if canImport(MWDATMockDevice)
      .sheet(isPresented: $debugMenuViewModel.showDebugMenu) {
        MockDeviceKitView(viewModel: debugMenuViewModel.mockDeviceKitViewModel)
      }
      .overlay {
        DebugMenuView(debugMenuViewModel: debugMenuViewModel)
      }
      #endif

    // The Meta AI callback is handled at the app root (see .onOpenURL there) so
    // it works even while the access-code gate is showing.
  }
}
