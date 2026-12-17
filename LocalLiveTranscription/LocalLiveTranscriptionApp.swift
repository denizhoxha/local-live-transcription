import SwiftUI
import AVFoundation
import Speech
import os

/// Ties the pieces together: when another app takes the microphone, transcribe;
/// when it lets go, stop and close the file. There is no record button.
@MainActor
final class AppModel: ObservableObject {
  static let shared = AppModel()

  let settings = AppSettings()
  let monitor = MicMonitor()
  let transcriber = Transcriber()
  lazy var library = Library(settings: settings)

  private var reconciling = false
  /// State changes only — never transcript text.
  private let log = Logger(subsystem: "io.github.denizhoxha.LocalLiveTranscription", category: "calls")

  func start() {
    monitor.onChange = { [weak self] _ in self?.reconcile() }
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
        if monitor.inUse, transcriber.state == .idle {
          log.notice("microphone in use by another app: starting")
          await transcriber.start(locale: settings.locale, folder: settings.outputFolder)
          guard transcriber.state == .active else {
            log.error("start failed: \(self.transcriber.problem ?? "unknown", privacy: .public)")
            return
          }
          log.notice("transcribing")
        } else if !monitor.inUse, transcriber.state == .active {
          log.notice("microphone released: stopping")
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

  var body: some Scene {
    MenuBarExtra {
      MenuContent(transcriber: transcriber, settings: settings)
    } label: {
      // Filled while a call is being transcribed, outlined otherwise.
      Image(systemName: transcriber.active ? "waveform.circle.fill" : "waveform.circle")
        .accessibilityLabel(transcriber.active ? "Transcribing" : "Not transcribing")
    }

    Window("Local Live Transcription", id: "main") {
      MainView(transcriber: transcriber, library: AppModel.shared.library, settings: settings)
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
  @Environment(\.openWindow) private var openWindow

  var body: some View {
    switch transcriber.state {
    case .idle: Text("Waiting for a call")
    case .starting: Text("Starting…")
    case .active: Text("Transcribing")
    case .stopping: Text("Saving…")
    }
    if let problem = transcriber.problem { Text(problem) }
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
