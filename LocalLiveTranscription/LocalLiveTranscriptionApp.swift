import SwiftUI
import AVFoundation
import Speech
import os
import Combine

/// Ties the pieces together: when another app takes the microphone, transcribe;
/// when it lets go, stop and close the file. There is no record button.
@MainActor
final class AppModel: ObservableObject {
  static let shared = AppModel()

  let settings = AppSettings()
  let monitor = MicMonitor()
  let transcriber = Transcriber()
  lazy var library = Library(settings: settings)

  /// Transcription switched off by hand: the current call is stopped and no
  /// new one starts until it is switched back on. Not remembered across
  /// launches, so the app never stays off by accident.
  /// `-startStopped YES` on the command line launches it switched off; the
  /// test plan uses that.
  @Published var stopped = UserDefaults.standard.bool(forKey: "startStopped") {
    didSet {
      guard stopped != oldValue else { return }
      log.notice("\(self.stopped ? "transcription stopped by the user" : "transcription resumed by the user", privacy: .public)")
      reconcile()
    }
  }

  private var reconciling = false
  private var muteLink: AnyCancellable?
  /// State changes only — never transcript text.
  private let log = Logger(subsystem: "io.github.denizhoxha.LocalLiveTranscription", category: "calls")

  func start() {
    monitor.onChange = { [weak self] _ in self?.reconcile() }
    muteLink = settings.$muteMe.sink { [weak self] muted in self?.transcriber.muteMe = muted }
    monitor.start()
    Task { await requestPermissions() }
  }

  /// Brings the transcriber in line with the microphone. Starting and stopping
  /// both take a moment, and the microphone can change again meanwhile, so
  /// this loops until the two agree instead of reacting to single events.
  func reconcile() {
    guard !reconciling else { return }
    reconciling = true
    Task {
      defer { reconciling = false }
      while true {
        let wanted = monitor.inUse && !stopped
        if wanted, transcriber.state == .idle {
          log.notice("microphone in use by another app: starting")
          await transcriber.start(locale: settings.locale, folder: settings.outputFolder)
          guard transcriber.state == .active else {
            log.error("start failed: \(self.transcriber.problem ?? "unknown", privacy: .public)")
            return
          }
          log.notice("transcribing")
        } else if !wanted, transcriber.state == .active {
          log.notice("\(self.stopped ? "stopped by the user" : "microphone released", privacy: .public): stopping")
          await transcriber.stop()
          let me = transcriber.lines.filter { $0.speaker == .me }.count
          let others = transcriber.lines.count - me
          let file = transcriber.lastFile?.lastPathComponent ?? "no file (nothing was said)"
          log.notice("\(self.transcriber.micDiagnostics, privacy: .public)")
          log.notice("stopped: \(me) Me lines, \(others) Others lines, \(file, privacy: .public)")
        } else {
          return
        }
      }
    }
  }

  /// Asks for everything up front, so the first call is not the moment the
  /// permission prompts appear.
  func requestPermissions() async {
    _ = await AVCaptureDevice.requestAccess(for: .audio)
    await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
      SFSpeechRecognizer.requestAuthorization { _ in c.resume() }
    }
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
      // Filled while a call is being transcribed, outlined while waiting,
      // struck through while transcription is switched off.
      Image(systemName: model.stopped ? "waveform.slash"
            : transcriber.active ? "waveform.circle.fill" : "waveform.circle")
        .accessibilityLabel(model.stopped ? "Transcription stopped"
                            : transcriber.active ? "Transcribing" : "Not transcribing")
    }

    Window("Local Live Transcription", id: "main") {
      MainView(transcriber: transcriber, library: AppModel.shared.library, settings: settings, model: model)
        .frame(minWidth: 820, minHeight: 520)
    }
    .defaultSize(width: 980, height: 640)

    Window("Local Live Transcription Settings", id: "settings") {
      SettingsView(settings: settings)
    }
    .windowResizability(.contentSize)
  }
}

struct MenuContent: View {
  @ObservedObject var transcriber: Transcriber
  @ObservedObject var settings: AppSettings
  @ObservedObject var model: AppModel
  @Environment(\.openWindow) private var openWindow

  var body: some View {
    switch transcriber.state {
    case .idle: Text(model.stopped ? "Transcription is stopped" : "Waiting for a call")
    case .starting: Text("Starting…")
    case .active: Text("Transcribing")
    case .stopping: Text("Saving…")
    }
    if let problem = transcriber.problem { Text(problem) }
    Divider()
    Button(model.stopped ? "Resume Transcription" : "Stop Transcription") { model.stopped.toggle() }
    Toggle("Mute Me", isOn: $settings.muteMe)
    Divider()
    Button("Open Transcripts Window") { show("main") }
    Button("Open Transcripts Folder") { NSWorkspace.shared.open(settings.outputFolder) }
    Button("Settings…") { show("settings") }
    Divider()
    Button("Quit") { NSApp.terminate(nil) }
  }

  private func show(_ id: String) {
    openWindow(id: id)
    NSApp.activate(ignoringOtherApps: true)
  }
}
