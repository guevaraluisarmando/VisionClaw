import Foundation
import CryptoKit
import Security

/// Which action-agent backend the app talks to. Both speak the same protocol;
/// only the endpoint and token differ.
/// Order matters: `allCases` drives the picker, and the first segment reads as
/// the primary option. Cloud leads because it is the default.
enum AgentBackend: String, CaseIterable {
  case cloud = "Cloud"
  case selfHosted = "Self-hosted"
}


/// Which realtime model answers. The choice travels to the agent worker as
/// room-token metadata; the phone never talks to either provider directly.
// OpenAI is the default engine. The picker renders allCases in declaration
// order, so listing it first also makes it the left-hand segment.
enum IntelligenceEngine: String, CaseIterable {
  case openai = "openai"
  case gemini = "gemini"

  static let defaultsKey = "intelligenceEngine"

  var label: String {
    switch self {
    case .openai: return "OpenAI"
    case .gemini: return "Gemini"
    }
  }
}

/// Where video comes from. The app is a vision assistant first -- it opens
/// looking at the world through the phone -- and glasses are one capture
/// source, selected here, rather than a mode the user must decide about at
/// launch. Raw values are stored in UserDefaults under `captureSource`, which
/// views also observe via @AppStorage so a change applies without a relaunch.
enum CaptureSource: String, CaseIterable {
  case iPhoneCamera = "iphone"
  case glasses = "glasses"

  static let defaultsKey = "captureSource"

  var label: String {
    switch self {
    case .iPhoneCamera: return "iPhone Camera"
    case .glasses: return "Glasses"
    }
  }
}

final class SettingsManager {
  static let shared = SettingsManager()

  private let defaults = UserDefaults.standard

  private enum Key: String {
    case geminiAPIKey
    case agentBackend
    case openClawHost
    case openClawPort
    case openClawHookToken
    case openClawGatewayToken
    case cloudGatewayURL
    case cloudGatewayToken
    case accountEmail
    case accountStatus
    case geminiSystemPrompt
    case speakerOutputEnabled
    case videoStreamingEnabled
    case proactiveNotificationsEnabled
  }

  private init() {}

  // MARK: - Gemini

  var geminiAPIKey: String {
    get { defaults.string(forKey: Key.geminiAPIKey.rawValue) ?? Secrets.geminiAPIKey }
    set { defaults.set(newValue, forKey: Key.geminiAPIKey.rawValue) }
  }

  var geminiSystemPrompt: String {
    get { defaults.string(forKey: Key.geminiSystemPrompt.rawValue) ?? "" }
    set { defaults.set(newValue, forKey: Key.geminiSystemPrompt.rawValue) }
  }

  // MARK: - OpenClaw

  var openClawHost: String {
    get { defaults.string(forKey: Key.openClawHost.rawValue) ?? Secrets.openClawHost }
    set { defaults.set(newValue, forKey: Key.openClawHost.rawValue) }
  }

  var openClawPort: Int {
    get {
      let stored = defaults.integer(forKey: Key.openClawPort.rawValue)
      return stored != 0 ? stored : Secrets.openClawPort
    }
    set { defaults.set(newValue, forKey: Key.openClawPort.rawValue) }
  }

  var openClawHookToken: String {
    get { defaults.string(forKey: Key.openClawHookToken.rawValue) ?? Secrets.openClawHookToken }
    set { defaults.set(newValue, forKey: Key.openClawHookToken.rawValue) }
  }

  var openClawGatewayToken: String {
    get { defaults.string(forKey: Key.openClawGatewayToken.rawValue) ?? Secrets.openClawGatewayToken }
    set { defaults.set(newValue, forKey: Key.openClawGatewayToken.rawValue) }
  }

  // MARK: - Agent backend selection

  var intelligenceEngine: IntelligenceEngine {
    get {
      guard let raw = defaults.string(forKey: IntelligenceEngine.defaultsKey),
            let engine = IntelligenceEngine(rawValue: raw) else { return .openai }
      return engine
    }
    set { defaults.set(newValue.rawValue, forKey: IntelligenceEngine.defaultsKey) }
  }

  var captureSource: CaptureSource {
    get {
      guard let raw = defaults.string(forKey: CaptureSource.defaultsKey),
            let source = CaptureSource(rawValue: raw) else { return .iPhoneCamera }
      return source
    }
    set { defaults.set(newValue.rawValue, forKey: CaptureSource.defaultsKey) }
  }

  static let showCaptionsKey = "showCaptions"

  /// Assistive mode, for blind and low-vision users: the agent switches to a
  /// speech-first prompt (clock directions, verbatim reading, no safety claims)
  /// and the call plays short audio cues for state changes. Off by default, so
  /// everyone else's experience is unchanged. Views observe it via @AppStorage.
  static let assistiveModeKey = "assistiveMode"

  var assistiveMode: Bool {
    get { defaults.bool(forKey: Self.assistiveModeKey) }
    set { defaults.set(newValue, forKey: Self.assistiveModeKey) }
  }

  var showCaptions: Bool {
    get { defaults.object(forKey: Self.showCaptionsKey) as? Bool ?? true }
    set { defaults.set(newValue, forKey: Self.showCaptionsKey) }
  }

  /// Cloud by default: the hosted gateway needs nothing installed and keeps
  /// working with the phone away from home, which self-hosting cannot do.
  var agentBackend: AgentBackend {
    get {
      guard let raw = defaults.string(forKey: Key.agentBackend.rawValue),
            let backend = AgentBackend(rawValue: raw) else { return .cloud }
      return backend
    }
    set { defaults.set(newValue.rawValue, forKey: Key.agentBackend.rawValue) }
  }

  /// Full base URL of the hosted gateway, scheme included (e.g. "https://gw.example.com" or "http://1.2.3.4:8788").
  var cloudGatewayURL: String { PrivateGateway.read()?.host ?? "" }
  var cloudGatewayToken: String { PrivateGateway.read()?.token ?? "" }

  // MARK: - Account (Google sign-in)

  /// Email of the Google account that created this app's gateway credential.
  var accountEmail: String? {
    get { defaults.string(forKey: Key.accountEmail.rawValue) }
    set { defaults.set(newValue, forKey: Key.accountEmail.rawValue) }
  }

  /// approved | pending | revoked, as last reported by the gateway.
  var accountStatus: String? {
    get { defaults.string(forKey: Key.accountStatus.rawValue) }
    set { defaults.set(newValue, forKey: Key.accountStatus.rawValue) }
  }

  // MARK: - Audio

  var speakerOutputEnabled: Bool {
    get { defaults.bool(forKey: Key.speakerOutputEnabled.rawValue) }
    set { defaults.set(newValue, forKey: Key.speakerOutputEnabled.rawValue) }
  }

  // MARK: - Video

  var videoStreamingEnabled: Bool {
    get { defaults.object(forKey: Key.videoStreamingEnabled.rawValue) as? Bool ?? true }
    set { defaults.set(newValue, forKey: Key.videoStreamingEnabled.rawValue) }
  }

  // MARK: - Notifications

  var proactiveNotificationsEnabled: Bool {
    get { defaults.object(forKey: Key.proactiveNotificationsEnabled.rawValue) as? Bool ?? true }
    set { defaults.set(newValue, forKey: Key.proactiveNotificationsEnabled.rawValue) }
  }

  // MARK: - Reset

  func resetAll() {
    PrivateGateway.clear()
    for key in [Key.geminiAPIKey, .geminiSystemPrompt, .agentBackend, .openClawHost, .openClawPort,
                .openClawHookToken, .openClawGatewayToken, .cloudGatewayURL, .cloudGatewayToken,
                .accountEmail, .accountStatus,
                .speakerOutputEnabled, .videoStreamingEnabled,
                .proactiveNotificationsEnabled] {
      defaults.removeObject(forKey: key.rawValue)
    }
    defaults.removeObject(forKey: Self.assistiveModeKey)
  }
}

enum PrivateGateway {
  struct Entry: Codable {
    let host: String
    let token: String
  }

  static func allowed(_ host: String) -> Bool {
    let hash = SHA256.hash(data: Data(host.utf8)).map { String(format: "%02x", $0) }.joined()
    return hash == "3b696096f7a475efd7ae6e63a3bf999e38fc197b815a2fd38690f96276bfad99"
  }

  private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
      completionHandler(nil)
    }
  }
  static let session = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)
  private static var query: [String: Any] {
    [kSecClass as String: kSecClassGenericPassword,
     kSecAttrService as String: "Jarvis.PrivateGateway.v1",
     kSecAttrAccount as String: "gateway"]
  }
  static func clear() {
    SecItemDelete(query as CFDictionary)
  }
  static func read() -> Entry? {
    UserDefaults.standard.removeObject(forKey: "cloudGatewayToken")
    UserDefaults.standard.removeObject(forKey: "cloudGatewayURL")
    var q = query
    q[kSecReturnData as String] = true
    var result: CFTypeRef?
    guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess,
          let data = result as? Data,
          let entry = try? JSONDecoder().decode(Entry.self, from: data),
          allowed(entry.host) else { return nil }
    return entry
  }
  static func save(_ host: String, _ token: String) -> Bool {
    guard allowed(host), let data = try? JSONEncoder().encode(Entry(host: host, token: token)) else { return false }
    var q = query
    q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
    q[kSecValueData as String] = data
    let status = SecItemAdd(q as CFDictionary, nil)
    if status == errSecDuplicateItem {
      return SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary) == errSecSuccess
    }
    return status == errSecSuccess
  }
}
