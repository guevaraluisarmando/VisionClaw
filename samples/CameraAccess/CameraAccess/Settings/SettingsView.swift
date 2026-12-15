import SwiftUI

/// Reachability of the hosted gateway, resolved by an actual authenticated
/// request. "Configured" and "working" are different things -- a wrong token
/// looks identical to a correct one until something calls the server.
enum GatewayStatus: Equatable {
  case checking
  case ready
  case notConfigured
  case unauthorized
  case unreachable(String)
}

private struct GatewayStatusLabel: View {
  let status: GatewayStatus

  var body: some View {
    switch status {
    case .checking:
      ProgressView()
    case .ready:
      Label("Connected", systemImage: "checkmark.circle.fill")
        .foregroundStyle(.green)
        .labelStyle(.titleAndIcon)
    case .notConfigured:
      Text("Not set up")
        .foregroundStyle(.secondary)
    case .unauthorized:
      Label("Token rejected", systemImage: "exclamationmark.triangle.fill")
        .foregroundStyle(.orange)
        .labelStyle(.titleAndIcon)
    case .unreachable(let why):
      Label(why, systemImage: "exclamationmark.triangle.fill")
        .foregroundStyle(.orange)
        .labelStyle(.titleAndIcon)
    }
  }
}

struct SettingsView: View {
  @Environment(\.dismiss) private var dismiss
  private let settings = SettingsManager.shared

  @State private var gatewayStatus: GatewayStatus = .checking
  // Applies immediately rather than on Save: the root view observes the same
  // key and swaps the capture pipeline live.
  @AppStorage(CaptureSource.defaultsKey) private var captureSourceRaw = CaptureSource.iPhoneCamera.rawValue
  @AppStorage(IntelligenceEngine.defaultsKey) private var intelligenceRaw = IntelligenceEngine.openai.rawValue
  @AppStorage(SettingsManager.showCaptionsKey) private var showCaptions = true
  @AppStorage(SettingsManager.assistiveModeKey) private var assistiveMode = false

  var body: some View {
    NavigationView {
      Form {
        Section(header: Text("Camera"), footer: Text(captureSourceRaw == CaptureSource.glasses.rawValue
          ? "Streams from your Meta glasses. Connecting them happens on the main screen."
          : "Uses this phone's camera. The app opens straight into it, with voice ready.")) {
          Picker("Source", selection: $captureSourceRaw) {
            ForEach(CaptureSource.allCases, id: \.rawValue) { source in
              Text(source.label).tag(source.rawValue)
            }
          }
          .pickerStyle(.segmented)
        }

        Section(header: Text("Gemini Live")) {
          Toggle("Mostrar subtítulos", isOn: $showCaptions)
          Toggle("Modo accesible", isOn: $assistiveMode)
          Text("Las llamadas usan LiveKit y Google Gemini.")
        }
        Section(header: Text("Servidor privado")) {
          GatewayStatusLabel(status: gatewayStatus)
          Button("Olvidar acceso", role: .destructive) {
            PrivateGateway.clear()
            gatewayStatus = .notConfigured
          }
          if gatewayStatus == .notConfigured {
            Text("Cierra y vuelve a abrir la app para conectar el servidor.")
          }
        }
      }
      .navigationTitle("Ajustes")
      .toolbar {
        ToolbarItem(placement: .navigationBarTrailing) {
          Button("Listo") { dismiss() }
        }
      }
      .task { await refreshGatewayStatus() }
    }
  }
  private func refreshGatewayStatus() async {
    
    gatewayStatus = .checking
    guard GeminiConfig.isAgentConfigured,
          let url = URL(string: "\(GeminiConfig.agentBaseURL)/apps") else {
      gatewayStatus = .notConfigured
      return
    }

    var request = URLRequest(url: url)
    request.timeoutInterval = 15
    request.setValue("Bearer \(GeminiConfig.agentToken)", forHTTPHeaderField: "Authorization")

    do {
      let (_, response) = try await PrivateGateway.session.data(for: request)
      let code = (response as? HTTPURLResponse)?.statusCode ?? 0
      switch code {
      case 200: gatewayStatus = .ready
      case 401, 403: gatewayStatus = .unauthorized
      default: gatewayStatus = .unreachable("Server error \(code)")
      }
    } catch {
      gatewayStatus = .unreachable("Unreachable")
    }
  }

}
