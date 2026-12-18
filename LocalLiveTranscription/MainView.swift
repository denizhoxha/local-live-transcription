import SwiftUI

/// The main window: past calls in the sidebar, and on the right either the
/// call being transcribed right now or the one picked from the list.
///
/// Derived from Acta's `MainView.swift` (MIT, © 2026 Jose Guzman), including
/// its Record/Stop button at the foot of the sidebar. Acta's "meeting
/// detected" prompt is replaced by the optional automatic start.
struct MainView: View {
  @ObservedObject var transcriber: Transcriber
  @ObservedObject var library: Library
  @ObservedObject var settings: AppSettings
  @ObservedObject var model: AppModel
  @State private var selection: Call.ID?
  @State private var finding = false
  @ObservedObject private var compact = AppModel.shared.compact

  var body: some View {
    NavigationSplitView {
      List(selection: $selection) {
        if transcriber.active {
          Section("Transcribing") {
            HStack(spacing: 7) {
              RecordingDot()
              VStack(alignment: .leading, spacing: 2) {
                Text("Current call").lineLimit(1).fontWeight(.medium)
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                  Text(transcriber.elapsed)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                }
              }
            }
            .padding(.vertical, 2)
          }
        }
        Section("Calls") {
          ForEach(library.calls) { call in
            VStack(alignment: .leading, spacing: 2) {
              Text(call.title).lineLimit(1)
              Text(call.readableDate).font(.caption).foregroundStyle(.secondary)
            }
            .padding(.vertical, 2)
            .tag(call.id)
          }
        }
      }
      .navigationSplitViewColumnWidth(min: 200, ideal: 240)
      .overlay(alignment: .center) {
        if library.calls.isEmpty && !transcriber.active {
          Text("No calls yet").font(.callout).foregroundStyle(.tertiary).padding()
        }
      }
      .safeAreaInset(edge: .bottom) {
        Button { model.toggleTranscribing() } label: {
          Label(transcriber.active ? "Stop Transcription" : "Start Transcription",
                systemImage: transcriber.active ? "stop.fill" : "record.circle")
            .labelStyle(.iconOnly)
            .frame(maxWidth: .infinity)
        }
        .help(transcriber.active ? "Stop transcription (⇧⌘R)" : "Start transcription (⇧⌘R)")
        .controlSize(.large)
        .buttonStyle(.borderedProminent)
        .tint(transcriber.active ? .red : .accentColor)
        .disabled(transcriber.state == .starting || transcriber.state == .stopping)
        .keyboardShortcut("r", modifiers: [.command, .shift])
        .padding(10)
        // The bar needs its own surface. Without it the list scrolls visibly
        // underneath the button.
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
      }
    } detail: {
      if transcriber.active || transcriber.state == .stopping {
        VStack(spacing: 0) {
          RecordingBar(transcriber: transcriber, settings: settings, compact: compact, finding: $finding) {
            model.toggleCompact()
          }
          if let p = transcriber.problem { Warning(text: p) }
          else if transcriber.state == .active, !transcriber.hasCallChannel {
            Warning(text: "No call channel: only your side is being transcribed.")
          } else if transcriber.microphoneSilent {
            Warning(text: "No sound from the microphone \(transcriber.microphoneName). If you are muted in the call, that is expected: many headsets switch their microphone off. Otherwise choose another microphone in Settings.")
          } else if transcriber.callChannelSilent {
            Warning(text: "No audio is coming from the call. Check the System Audio Recording Only permission.")
          }
          Divider()
          LiveTranscript(transcriber: transcriber, finding: $finding)
        }
      } else if let id = selection, let call = library.calls.first(where: { $0.id == id }) {
        CallView(call: call, library: library)
      } else {
        VStack(spacing: 10) {
          Image(systemName: "text.bubble").font(.system(size: 40)).foregroundStyle(.tertiary)
          Text(settings.startOfCall == .manual ? "Pick a call, or press Start"
               : "Pick a call, or wait for one to start").foregroundStyle(.secondary)
          if let p = transcriber.problem { Warning(text: p).padding(.top, 8) }
        }
      }
    }
    .toolbar {
      // During a call Mute Me is in the strip above the transcript.
      if !transcriber.active {
        ToolbarItem(placement: .automatic) {
          Toggle(isOn: $settings.muteMe) {
            Label("Mute Me", systemImage: settings.muteMe ? "mic.slash.fill" : "mic")
          }
          .help(settings.muteMe ? "Your side will not be transcribed" : "Do not transcribe your side")
        }
      }
      ToolbarItem(placement: .automatic) {
        LanguagePicker(settings: settings, disabled: transcriber.state != .idle)
      }
    }
    .onAppear { library.reload() }
    // A renamed call has a new file name; keep it selected by its date stamp.
    .onChange(of: library.calls) { _, calls in
      guard let old = selection, !calls.contains(where: { $0.id == old }), old.count >= 19 else { return }
      selection = calls.first(where: { $0.id.hasPrefix(old.prefix(19)) })?.id
    }
    .onChange(of: transcriber.state) { _, now in
      guard now == .idle else { return }
      library.reload()
      // Show the call that just ended, if it left a file.
      if let file = transcriber.lastFile {
        selection = file.deletingPathExtension().lastPathComponent
      }
    }
  }
}
