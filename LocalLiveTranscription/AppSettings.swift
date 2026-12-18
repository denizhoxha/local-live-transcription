import AppKit
import Foundation
import ServiceManagement

/// The two things the user chooses: the transcription language and the folder
/// transcripts are written to.
@MainActor
final class AppSettings: ObservableObject {

  static let defaultLocale = "en-US"

  /// BCP 47 identifier of the language to transcribe.
  @Published var locale: String {
    didSet { UserDefaults.standard.set(locale, forKey: Keys.locale) }
  }

  /// When on, the microphone is not opened and nothing is transcribed as "Me".
  @Published var muteMe: Bool {
    didSet { UserDefaults.standard.set(muteMe, forKey: Keys.muteMe) }
  }

  /// Microphone sound below this point on the level meter (0…1) is ignored,
  /// so a voice in another room is not written down as "Me". Zero is off.
  static let loudnessRange = 0.0...0.5
  @Published var minimumLoudness: Double {
    didSet { UserDefaults.standard.set(minimumLoudness, forKey: Keys.minimumLoudness) }
  }

  /// Whether macOS opens the app when the user logs in. The system keeps
  /// this, not the settings file; it also appears under System Settings ›
  /// General › Login Items, where it can be switched off as well.
  @Published private(set) var openAtLogin = SMAppService.mainApp.status == .enabled
  @Published private(set) var loginProblem: String?

  func setOpenAtLogin(_ on: Bool) {
    do {
      if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
      loginProblem = nil
    } catch {
      loginProblem = "macOS did not accept the change: \(error.localizedDescription)"
    }
    openAtLogin = SMAppService.mainApp.status == .enabled
  }

  /// UID of the microphone to use for "Me". Empty means automatic: whichever
  /// input the call app has open.
  @Published var microphoneUID: String {
    didSet { UserDefaults.standard.set(microphoneUID, forKey: Keys.microphoneUID) }
  }

  // The optional model connection, used only to suggest names for calls.
  // Empty base URL means there is no connection and nothing is ever sent.
  @Published var modelBaseURL: String {
    didSet { UserDefaults.standard.set(modelBaseURL, forKey: Keys.modelBaseURL) }
  }
  @Published var modelID: String {
    didSet { UserDefaults.standard.set(modelID, forKey: Keys.modelID) }
  }
  /// Kept in the keychain, not in the settings file.
  @Published var modelAPIKey: String {
    didSet { if modelAPIKey != oldValue { keySaved = KeyStore.write(modelAPIKey) } }
  }
  @Published private(set) var keySaved = true
  /// A script that supplies the key (and optionally the base URL) instead.
  @Published var modelKeyHelper: String {
    didSet { UserDefaults.standard.set(modelKeyHelper, forKey: Keys.modelKeyHelper) }
  }
  @Published var modelAllowRemote: Bool {
    didSet { UserDefaults.standard.set(modelAllowRemote, forKey: Keys.modelAllowRemote) }
  }
  /// Name each call from its transcript as soon as it ends.
  @Published var autoName: Bool {
    didSet { UserDefaults.standard.set(autoName, forKey: Keys.autoName) }
  }

  var connection: ModelConnection {
    ModelConnection(baseURL: modelBaseURL, model: modelID, apiKey: modelAPIKey, allowRemote: modelAllowRemote,
                    helper: modelKeyHelper)
  }

  /// What to do when a call starts, that is, when another app begins using
  /// the microphone while nothing is being transcribed. Start and Stop work
  /// by hand in every case.
  enum StartOfCall: String, CaseIterable, Identifiable {
    case ask, automatic, manual
    var id: String { rawValue }
    var label: String {
      switch self {
      case .ask: return "Ask me"
      case .automatic: return "Start automatically"
      case .manual: return "Do nothing"
      }
    }
  }

  @Published var startOfCall: StartOfCall {
    didSet { UserDefaults.standard.set(startOfCall.rawValue, forKey: Keys.startOfCall) }
  }

  /// What to do when the call ends, that is, when the other app releases the
  /// microphone while a transcript is running.
  /// What to do when a second app starts using the microphone while a
  /// transcript is running: another call on top of the first.
  enum SecondCall: String, CaseIterable, Identifiable {
    case ask, newTranscript, keep
    var id: String { rawValue }
    var label: String {
      switch self {
      case .ask: return "Ask me"
      case .newTranscript: return "Start a new transcript"
      case .keep: return "Keep one transcript"
      }
    }
  }

  @Published var secondCall: SecondCall {
    didSet { UserDefaults.standard.set(secondCall.rawValue, forKey: Keys.secondCall) }
  }

  /// Seconds the "stop?" question waits before it stops by itself.
  static let graceRange = 1...60
  static let defaultGrace = 3
  @Published var endOfCallGrace: Int {
    didSet { UserDefaults.standard.set(endOfCallGrace, forKey: Keys.endOfCallGrace) }
  }

  enum EndOfCall: String, CaseIterable, Identifiable {
    case ask, stop
    var id: String { rawValue }
    var label: String { self == .stop ? "Stop automatically" : "Ask me" }
  }

  @Published var endOfCall: EndOfCall {
    didSet { UserDefaults.standard.set(endOfCall.rawValue, forKey: Keys.endOfCall) }
  }

  // Summaries: what they contain is a profile; which one is used unless
  // another is picked, and whether a call is summarized when it ends.
  @Published var profiles: [SummaryProfile] {
    didSet { UserDefaults.standard.set(try? JSONEncoder().encode(profiles), forKey: Keys.profiles) }
  }
  @Published var defaultProfileID: String {
    didSet { UserDefaults.standard.set(defaultProfileID, forKey: Keys.defaultProfile) }
  }
  @Published var autoSummarize: Bool {
    didSet { UserDefaults.standard.set(autoSummarize, forKey: Keys.autoSummarize) }
  }
  var defaultProfile: SummaryProfile? {
    profiles.first { $0.id == defaultProfileID } ?? profiles.first
  }

  /// The chosen output folder, or nil while the fallback is in use.
  @Published private(set) var chosenFolder: URL?

  private enum Keys {
    static let locale = "locale"
    static let muteMe = "muteMe"
    static let minimumLoudness = "minimumLoudness"
    static let microphoneUID = "microphoneUID"
    static let modelBaseURL = "modelBaseURL"
    static let modelID = "modelID"
    static let modelKeyHelper = "modelKeyHelper"
    static let modelAllowRemote = "modelAllowRemote"
    static let autoName = "autoName"
    static let profiles = "summaryProfiles"
    static let defaultProfile = "defaultSummaryProfile"
    static let autoSummarize = "autoSummarize"
    static let startOfCall = "startOfCall"
    static let autoStart = "autoStart"   // the on/off setting this replaced
    static let endOfCall = "endOfCall"
    static let endOfCallGrace = "endOfCallGrace"
    static let secondCall = "secondCall"
    static let folderBookmark = "outputFolderBookmark"
  }

  init() {
    locale = UserDefaults.standard.string(forKey: Keys.locale) ?? AppSettings.defaultLocale
    muteMe = UserDefaults.standard.bool(forKey: Keys.muteMe)
    microphoneUID = UserDefaults.standard.string(forKey: Keys.microphoneUID) ?? ""
    let loudness = UserDefaults.standard.double(forKey: Keys.minimumLoudness)
    minimumLoudness = min(max(loudness, AppSettings.loudnessRange.lowerBound), AppSettings.loudnessRange.upperBound)
    startOfCall = UserDefaults.standard.string(forKey: Keys.startOfCall).flatMap(StartOfCall.init)
      ?? (UserDefaults.standard.bool(forKey: Keys.autoStart) ? .automatic : .ask)
    endOfCall = UserDefaults.standard.string(forKey: Keys.endOfCall).flatMap(EndOfCall.init) ?? .ask
    let grace = UserDefaults.standard.object(forKey: Keys.endOfCallGrace) == nil
      ? AppSettings.defaultGrace : UserDefaults.standard.integer(forKey: Keys.endOfCallGrace)
    endOfCallGrace = min(max(grace, AppSettings.graceRange.lowerBound), AppSettings.graceRange.upperBound)
    secondCall = UserDefaults.standard.string(forKey: Keys.secondCall).flatMap(SecondCall.init) ?? .ask
    modelBaseURL = UserDefaults.standard.string(forKey: Keys.modelBaseURL) ?? ""
    modelID = UserDefaults.standard.string(forKey: Keys.modelID) ?? ""
    modelKeyHelper = UserDefaults.standard.string(forKey: Keys.modelKeyHelper) ?? ""
    modelAllowRemote = UserDefaults.standard.bool(forKey: Keys.modelAllowRemote)
    autoName = UserDefaults.standard.bool(forKey: Keys.autoName)
    let saved = UserDefaults.standard.data(forKey: Keys.profiles)
      .flatMap { try? JSONDecoder().decode([SummaryProfile].self, from: $0) }
    profiles = saved ?? SummaryProfile.starters
    defaultProfileID = UserDefaults.standard.string(forKey: Keys.defaultProfile) ?? ""
    autoSummarize = UserDefaults.standard.bool(forKey: Keys.autoSummarize)
    modelAPIKey = KeyStore.read()
    chosenFolder = AppSettings.resolveBookmark()
  }

  /// Used until a folder is chosen. Inside the sandbox this is the app's own
  /// container, so it always exists and is always writable.
  static var fallbackFolder: URL {
    FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("Transcripts", isDirectory: true)
  }

  var outputFolder: URL { chosenFolder ?? AppSettings.fallbackFolder }

  func chooseFolder() {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.canCreateDirectories = true
    panel.allowsMultipleSelection = false
    panel.prompt = "Choose"
    panel.message = "Choose the folder transcripts are saved to."
    NSApp.activate(ignoringOtherApps: true)
    guard panel.runModal() == .OK, let url = panel.url else { return }
    // The sandbox forgets a folder picked in an open panel when the app quits.
    // A security-scoped bookmark is what makes the choice last.
    guard let data = try? url.bookmarkData(options: .withSecurityScope,
                                           includingResourceValuesForKeys: nil, relativeTo: nil)
    else { return }
    UserDefaults.standard.set(data, forKey: Keys.folderBookmark)
    chosenFolder?.stopAccessingSecurityScopedResource()
    // Access stays open for as long as the folder is the chosen one: the
    // library reads it at any time, not only while a call is being written.
    _ = url.startAccessingSecurityScopedResource()
    chosenFolder = url
  }

  private static func resolveBookmark() -> URL? {
    guard let data = UserDefaults.standard.data(forKey: Keys.folderBookmark) else { return nil }
    var stale = false
    guard let url = try? URL(resolvingBookmarkData: data, options: .withSecurityScope,
                             relativeTo: nil, bookmarkDataIsStale: &stale) else { return nil }
    guard url.startAccessingSecurityScopedResource() else { return nil }
    if stale {
      if let fresh = try? url.bookmarkData(options: .withSecurityScope,
                                           includingResourceValuesForKeys: nil, relativeTo: nil) {
        UserDefaults.standard.set(fresh, forKey: Keys.folderBookmark)
      }
    }
    return url
  }
}
