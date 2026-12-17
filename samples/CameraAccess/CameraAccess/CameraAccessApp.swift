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
  @AppStorage("allowOpenAISearch") private var allowSearch = false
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
          Text("LiveKit y el proveedor de voz elegido (Google u OpenAI) recibirán el audio de la llamada y las imágenes cuando actives una cámara.")
            .multilineTextAlignment(.center)
          DualEnginePicker()
          InboxButton()
          Toggle("Búsquedas por voz con OpenAI", isOn: $allowSearch)
          Text("Al pedir una búsqueda, el asistente enviará una consulta de texto a la API de OpenAI. Puede generar cargos. Las fuentes se guardan en este iPhone.")
            .font(.footnote).foregroundStyle(.secondary)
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
        Text("Al iniciar una llamada, LiveKit y el proveedor de voz elegido (Google u OpenAI) recibirán el audio y las imágenes de la cámara seleccionada.")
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


struct SearchSource: Codable, Hashable {
  let title: String
  let url: String
  var safeLink: URL? {
    guard url.utf8.count <= 2048, let link = URL(string: url),
          link.scheme?.lowercased() == "https", link.user == nil, link.password == nil,
          let host = link.host, host.contains("."), !host.hasSuffix(".local"),
          link.port == nil || link.port == 443 else { return nil }
    return link
  }
}

struct SearchResult: Codable, Identifiable {
  let id: UUID
  let query: String
  let summary: String
  let sources: [SearchSource]
  var favorite: Bool?
}

@MainActor
final class SearchInbox: ObservableObject {
  static let shared = SearchInbox()
  @Published var items: [SearchResult] = []
  @Published var unread = 0
  @Published var warning = ""
  private let path = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("JarvisInbox", isDirectory: true).appendingPathComponent("sources.json")

  private init() {
    if FileManager.default.fileExists(atPath: path.path) {
      do { items = try JSONDecoder().decode([SearchResult].self, from: Data(contentsOf: path)) }
      catch { warning = "No se pudo leer el historial del teléfono." }
    }
  }

  func accept(_ data: Data) -> Bool {
    guard data.count <= 32000, let result = try? JSONDecoder().decode(SearchResult.self, from: data),
          !result.sources.isEmpty, result.sources.count <= 8,
          result.sources.allSatisfy({ $0.safeLink != nil }),
          !items.contains(where: { $0.id == result.id }) else { return false }
    items.insert(result, at: 0)
    if items.count > 100, let i = items.lastIndex(where: { $0.favorite != true && $0.id != result.id }) {
      items.remove(at: i)
    }
    unread += 1
    save()
    return true
  }

  func save() {
    do {
      var folder = path.deletingLastPathComponent()
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      var values = URLResourceValues()
      values.isExcludedFromBackup = true
      try folder.setResourceValues(values)
      try JSONEncoder().encode(items).write(to: path, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
      warning = ""
    } catch { warning = "No se pudo guardar el historial en el iPhone." }
  }
}

struct InboxButton: View {
  @ObservedObject private var inbox = SearchInbox.shared
  @State private var open = false
  var body: some View {
    Button { open = true } label: {
      Label(inbox.unread == 0 ? "Enlaces" : "Enlaces (\(inbox.unread))", systemImage: "tray.full")
    }.sheet(isPresented: $open) { SearchInboxView() }
  }
}

private struct SearchInboxView: View {
  @Environment(\.dismiss) private var dismiss
  @ObservedObject private var inbox = SearchInbox.shared
  @State private var query = ""
  @State private var message = ""
  @State private var busy = false
  @State private var favorites = false
  var body: some View {
    NavigationStack {
      List {
        Section {
          TextField("¿Qué quieres buscar?", text: $query)
          Button(busy ? "Buscando…" : "Buscar con OpenAI") { Task { await search() } }
            .disabled(busy || query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || query.count > 400)
          Text("Solo se envía el texto al servidor y a OpenAI. La API se factura aparte.")
            .font(.caption).foregroundStyle(.secondary)
          if !message.isEmpty { Text(message).foregroundStyle(.secondary) }
          if !inbox.warning.isEmpty { Text(inbox.warning).foregroundStyle(.red) }
        }
        Toggle("Solo favoritos", isOn: $favorites)
        if inbox.items.isEmpty { Text("Tus búsquedas con fuentes aparecerán aquí.") }
        ForEach(inbox.items.filter { !favorites || $0.favorite == true }) { item in
          Section {
            Text(verbatim: item.query).font(.headline)
            Text(verbatim: item.summary).textSelection(.enabled)
            ForEach(item.sources, id: \.url) { source in
              if let link = source.safeLink {
                Link(destination: link) {
                  VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: source.title)
                    Text(verbatim: link.host ?? "").font(.caption).foregroundStyle(.secondary)
                  }
                }.buttonStyle(.borderless)
              }
            }
            HStack {
              Button(item.favorite == true ? "Quitar de favoritos" : "Guardar favorito") {
                if let i = inbox.items.firstIndex(where: { $0.id == item.id }) {
                  inbox.items[i].favorite = item.favorite != true
                  inbox.save()
                }
              }
              Spacer()
              Button("Eliminar", role: .destructive) {
                inbox.items.removeAll { $0.id == item.id }
                inbox.save()
              }
            }.buttonStyle(.borderless)
          }
        }
      }
      .navigationTitle("Enlaces de JARVIS")
      .toolbar { Button("Listo") { dismiss() } }
      .onAppear { inbox.unread = 0 }
      .onDisappear { inbox.unread = 0 }
    }
  }

  @MainActor private func search() async {
    guard !busy, let url = URL(string: "\(GeminiConfig.agentBaseURL)/search") else { return }
    busy = true
    defer { busy = false }
    message = ""
    favorites = false
    do {
      var request = URLRequest(url: url, timeoutInterval: 70)
      request.httpMethod = "POST"
      request.setValue("Bearer \(GeminiConfig.agentToken)", forHTTPHeaderField: "Authorization")
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
      request.httpBody = try JSONEncoder().encode(["query": query])
      let (data, response) = try await PrivateGateway.session.data(for: request)
      guard (response as? HTTPURLResponse)?.statusCode == 200, inbox.accept(data) else {
        message = (try? JSONDecoder().decode([String: String].self, from: data))?["error"] ?? "Comprueba el acceso y actualiza el servidor de Windows."
        return
      }
      query = ""
    } catch { message = "Comprueba la conexión a Tailscale y al servidor." }
  }
}
