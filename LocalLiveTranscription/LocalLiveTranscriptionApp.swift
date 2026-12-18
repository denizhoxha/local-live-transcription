import SwiftUI
import AVFoundation
import os
import Combine

/// Ties the pieces together. Transcription is started and stopped by hand.
/// When another app takes the microphone the app asks whether to start, or,
/// as an option, starts by itself; when that app lets go it asks whether to
/// stop, or stops by itself.
@MainActor
final class AppModel: ObservableObject {
  static let shared = AppModel()

  let settings = AppSettings()
  let monitor = MicMonitor()
  let transcriber = Transcriber()
  lazy var library = Library(settings: settings)

  /// Keeps the transcript running regardless of the microphone: the user
  /// pressed Start, or was asked whether to stop and has not said yes.
  /// `-startNow YES` on the command line launches it already started; the
  /// test plan uses that.
  @Published private(set) var manual = UserDefaults.standard.bool(forKey: "startNow")
  /// The user pressed Stop, or answered "Not Now", during a call that would
  /// otherwise be picked straight back up or asked about again. Cleared when
  /// the microphone is released.
  private var skipThisCall = false
  /// Another app has used the microphone during this transcript, so its
  /// release means "the call is over". A transcript of something that never
  /// involved a call has no such moment and runs until Stop.
  private var callSeen = false
  let compact = CompactPanel()             // the last lines, above the call app
  private let prompt = CallPrompt()        // "stop?" when a call ends
  private let startPrompt = CallPrompt()   // "start?" when a call begins
  private let joinPrompt = CallPrompt()    // "new transcript?" when a second app joins
  /// Close the running transcript and open a new one straight away.
  private var splitting = false

  private var reconciling = false
  private var links: Set<AnyCancellable> = []
  /// State changes only — never transcript text.
  private let log = Logger(subsystem: "io.github.denizhoxha.LocalLiveTranscription", category: "calls")

  private var wanted: Bool {
    manual || (settings.startOfCall == .automatic && monitor.inUse && !skipThisCall)
  }

  func start() {
    // For the test plan: `-showCompact YES` opens the compact view at
    // launch, `-showMain YES` the main window.
    if UserDefaults.standard.bool(forKey: "showCompact") { toggleCompact() }
    if UserDefaults.standard.bool(forKey: "showMain") {
      Task { try? await Task.sleep(nanoseconds: 1_000_000_000); openMain?() }
    }
    monitor.onChange = { [weak self] inUse in
      guard let self else { return }
      if inUse {
        if self.transcriber.active { self.callSeen = true }
        self.prompt.close()          // the call is back; the question is moot
        self.askToStartIfNeeded()
      } else {
        self.skipThisCall = false
        self.startPrompt.close()     // the call is gone; so is the question
        self.joinPrompt.close()
        if self.transcriber.active, self.callSeen { self.callEnded() }
      }
      self.reconcile()
    }
    monitor.onJoin = { [weak self] name in self?.secondAppJoined(name) }
    settings.$muteMe.sink { [weak self] muted in self?.transcriber.muteMe = muted }.store(in: &links)
    settings.$microphoneUID.sink { [weak self] uid in self?.transcriber.preferredMicrophone = uid }.store(in: &links)
    settings.$minimumLoudness.sink { [weak self] level in
      self?.transcriber.loudness.setMinimum(meter: level)
    }.store(in: &links)
    settings.$startOfCall.dropFirst().sink { [weak self] choice in
      Task { @MainActor in
        guard let self else { return }
        // Switching automatic start off mid-call should not cut the call's
        // transcript short; it carries on as one started by hand.
        if choice != .automatic, self.transcriber.active { self.manual = true }
        if choice != .ask { self.startPrompt.close() }
        self.reconcile()
      }
    }.store(in: &links)
    // `-openAtLogin YES` or `NO` on the command line sets the login item
    // without opening Settings.
    if UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)["openAtLogin"] != nil {
      settings.setOpenAtLogin(UserDefaults.standard.bool(forKey: "openAtLogin"))
      log.notice("open at login: \(self.settings.openAtLogin ? "on" : "off", privacy: .public)\(self.settings.loginProblem.map { " (" + $0 + ")" } ?? "", privacy: .public)")
    }
    monitor.start()
    askToStartIfNeeded()           // a call may already be under way
    Task { await requestPermissions() }
    reconcile()
  }

  /// Another app is using the microphone and nothing is being transcribed:
  /// ask, if that is the setting. "Not Now" holds for the rest of this call.
  private func askToStartIfNeeded() {
    guard settings.startOfCall == .ask, monitor.inUse, !manual, !skipThisCall,
          transcriber.state == .idle, !startPrompt.showing else { return }
    log.notice("call detected: asking whether to start")
    startPrompt.show(CallPrompt.start,
      onYes: { [weak self] in self?.startTranscribing() },
      onNo: { [weak self] in
        self?.log.notice("the user chose not to transcribe this call")
        self?.skipThisCall = true
      })
  }

  /// A second app began using the microphone during a transcript: most
  /// likely another call on top of the first.
  private func secondAppJoined(_ name: String) {
    guard transcriber.state == .active, !splitting else { return }
    switch settings.secondCall {
    case .keep:
      log.notice("second app on the microphone (\(name, privacy: .public)): keeping one transcript")
    case .newTranscript:
      log.notice("second app on the microphone (\(name, privacy: .public)): starting a new transcript")
      split()
    case .ask:
      guard !joinPrompt.showing else { return }
      log.notice("second app on the microphone (\(name, privacy: .public)): asking")
      joinPrompt.show(
        CallPrompt.Question(
          title: "Another call seems to have started",
          message: "\(name) is now using the microphone as well. Start a new transcript for it?",
          yes: "New Transcript", no: "Keep in This One"),
        onYes: { [weak self] in
          self?.log.notice("the user chose a new transcript")
          self?.split()
        },
        onNo: { [weak self] in self?.log.notice("the user chose to keep one transcript") })
    }
  }

  /// Ends the running transcript's file and starts the next one at once.
  private func split() {
    guard transcriber.state == .active else { return }
    splitting = true
    manual = true                 // the new one must start whatever the mode
    prompt.close()
    reconcile()
  }

  /// The other app released the microphone while a transcript was running.
  private func callEnded() {
    callSeen = false
    switch settings.endOfCall {
    case .stop:
      log.notice("call ended: stopping automatically")
      manual = false
    case .ask:
      log.notice("call ended: asking whether to stop")
      manual = true               // keep going while the question is up
      prompt.show(CallPrompt.stop, answerYesAfter: settings.endOfCallGrace,
        onYes: { [weak self] in self?.stopTranscribing() },
        onNo: { [weak self] in self?.log.notice("the user chose to keep transcribing") },
        onTimeout: { [weak self] in
          self?.log.notice("no answer: stopping")
          self?.manual = false
          self?.reconcile()
        })
    }
  }

  func startTranscribing() {
    log.notice("start requested by the user")
    manual = true
    skipThisCall = false
    startPrompt.close()
    reconcile()
  }

  func stopTranscribing() {
    log.notice("stop requested by the user")
    manual = false
    if monitor.inUse { skipThisCall = true }
    prompt.close()
    reconcile()
  }

  func toggleTranscribing() {
    if transcriber.active { stopTranscribing() } else { startTranscribing() }
  }

  /// Brings the transcriber in line with what is wanted. Starting and stopping
  /// both take a moment, and things can change again meanwhile, so this loops
  /// until the two agree instead of reacting to single events.
  func reconcile() {
    guard !reconciling else { return }
    reconciling = true
    Task {
      defer { reconciling = false }
      while true {
        if wanted, transcriber.state == .idle {
          log.notice("\(self.manual ? "started by the user" : "microphone in use by another app", privacy: .public): starting")
          await transcriber.start(locale: settings.locale, folder: settings.outputFolder)
          guard transcriber.state == .active else {
            log.error("start failed: \(self.transcriber.problem ?? "unknown", privacy: .public)")
            manual = false
            return
          }
          callSeen = monitor.inUse
          log.notice("transcribing")
        } else if !wanted || splitting, transcriber.state == .active {
          log.notice("\(self.splitting ? "closing this transcript to start a new one" : "stopping", privacy: .public)")
          await transcriber.stop()
          splitting = false
          callSeen = false
          prompt.close()
          joinPrompt.close()
          let me = transcriber.lines.filter { $0.speaker == .me }.count
          let others = transcriber.lines.count - me
          let file = transcriber.lastFile?.lastPathComponent ?? "no file (nothing was said)"
          log.notice("\(self.transcriber.micDiagnostics, privacy: .public)")
          log.notice("stopped: \(me) Me lines, \(others) Others lines, \(file, privacy: .public)")
          if let url = transcriber.lastFile { nameAutomatically(url) }
        } else {
          return
        }
      }
    }
  }

  /// Opens the main window. Set by the menu-bar icon, because only a view
  /// can open a window.
  var openMain: (() -> Void)?

  /// Shows or closes the compact view.
  func toggleCompact() {
    compact.toggle(transcriber: transcriber, settings: settings) { [weak self] in self?.openMain?() }
  }

  /// With a model connection set up, a finished call is named from its
  /// transcript and summarized, each if its setting is on. Naming goes
  /// first, so the summary lands beside the file's final name. Failure
  /// leaves the date-and-time name, or no summary.
  private func nameAutomatically(_ file: URL) {
    guard settings.connection.configured, settings.autoName || settings.autoSummarize else { return }
    Task {
      library.reload()
      guard var call = library.calls.first(where: { $0.url.lastPathComponent == file.lastPathComponent }) else { return }
      if settings.autoName, call.name.isEmpty {
        log.notice("naming: asking the model")
        do {
          try await library.suggestName(for: call)
          log.notice("naming: call renamed")
          call = library.calls.first { $0.date == call.date && $0.id.hasPrefix(call.id.prefix(19)) } ?? call
        } catch {
          log.error("naming failed: \(error.localizedDescription, privacy: .public)")
        }
      }
      if settings.autoSummarize, let profile = settings.defaultProfile {
        log.notice("summary: asking the model")
        do {
          try await library.summarize(call, profile: profile)
          log.notice("summary: saved")
        } catch {
          log.error("summary failed: \(error.localizedDescription, privacy: .public)")
        }
      }
    }
  }

  /// Asks for everything up front, so the first call is not the moment the
  /// permission prompts appear.
  func requestPermissions() async {
    _ = await AVCaptureDevice.requestAccess(for: .audio)
    // No Speech Recognition request: that permission belongs to the older
    // SFSpeechRecognizer. SpeechAnalyzer runs on-device without it.
    // System audio has no "ask" API: the prompt appears the first time a tap
    // is started. Start one briefly, throw the audio away, and stop.
    guard transcriber.state == .idle else { return }
    let probe = SystemTap()
    if probe.start({ _ in }) {
      try? await Task.sleep(nanoseconds: 500_000_000)
      probe.stop()
    }
  }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
  func applicationDidFinishLaunching(_ notification: Notification) {
    Task { @MainActor in AppModel.shared.start() }
  }
}

@main
struct LocalLiveTranscriptionApp: App {
  @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
  @ObservedObject private var transcriber = AppModel.shared.transcriber
  @ObservedObject private var settings = AppModel.shared.settings
  @ObservedObject private var model = AppModel.shared

  var body: some Scene {
    MenuBarExtra {
      MenuContent(transcriber: transcriber, settings: settings, model: model)
    } label: {
      // Filled while transcribing, outlined otherwise.
      MenuIcon(active: transcriber.active)
    }

    Window("Local Live Transcription", id: "main") {
      MainView(transcriber: transcriber, library: AppModel.shared.library, settings: settings, model: model)
        .frame(minWidth: 820, minHeight: 520)
    }
    .defaultSize(width: 980, height: 640)

    Window("Local Live Transcription Settings", id: "settings") {
      SettingsView(settings: settings)
    }
    // Resizable in every direction, down to the content's minimum.
    .windowResizability(.contentMinSize)
    .defaultSize(width: 720, height: 620)
  }
}

/// The menu-bar icon. It is the one view that exists from launch, so it
/// also hands the app a way to open the main window from outside a view.
struct MenuIcon: View {
  let active: Bool
  @Environment(\.openWindow) private var openWindow

  var body: some View {
    let _ = AppModel.shared.openMain = { [openWindow] in
      openWindow(id: "main")
      NSApp.activate(ignoringOtherApps: true)
    }
    Image(systemName: active ? "waveform.circle.fill" : "waveform.circle")
      .accessibilityLabel(active ? "Transcribing" : "Not transcribing")
  }
}

struct MenuContent: View {
  @ObservedObject var transcriber: Transcriber
  @ObservedObject var settings: AppSettings
  @ObservedObject var model: AppModel
  @Environment(\.openWindow) private var openWindow

  var body: some View {
    switch transcriber.state {
    case .idle: Text(settings.startOfCall == .manual ? "Not transcribing" : "Waiting for a call")
    case .starting: Text("Starting…")
    case .active: Text("Transcribing")
    case .stopping: Text("Saving…")
    }
    if let problem = transcriber.problem { Text(problem) }
    Divider()
    Button { model.toggleTranscribing() } label: {
      Label(transcriber.active ? "Stop Transcription" : "Start Transcription",
            systemImage: transcriber.active ? "stop.fill" : "record.circle")
    }
      .disabled(transcriber.state == .starting || transcriber.state == .stopping)
    Toggle(isOn: $settings.muteMe) { Label("Mute Me", systemImage: "mic.slash") }
    Divider()
    Button { show("main") } label: { Label("Open Transcripts Window", systemImage: "text.bubble") }
    Button { model.toggleCompact() } label: {
      Label(model.compact.showing ? "Close Compact View" : "Show Compact View", systemImage: "pip")
    }
    Button { NSWorkspace.shared.open(settings.outputFolder) } label: { Label("Open Transcripts Folder", systemImage: "folder") }
    Button { show("settings") } label: { Label("Settings…", systemImage: "gearshape") }
    Divider()
    Button { NSApp.terminate(nil) } label: { Label("Quit", systemImage: "power") }
  }

  private func show(_ id: String) {
    openWindow(id: id)
    NSApp.activate(ignoringOtherApps: true)
  }
}
