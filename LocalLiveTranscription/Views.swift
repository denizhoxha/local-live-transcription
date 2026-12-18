import SwiftUI

// Derived from Acta's `Views.swift` (MIT, © 2026 Jose Guzman).

// MARK: - Indicators

struct RecordingDot: View {
  @State private var lit = false
  var body: some View {
    Circle()
      .fill(Color.red)
      .frame(width: 9, height: 9)
      .opacity(lit ? 1 : 0.25)
      .animation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true), value: lit)
      .onAppear { lit = true }
      .accessibilityLabel("Transcribing")
  }
}

/// The three dots that say something is being heard right now.
struct TypingDots: View {
  @State private var phase = 0
  private let clock = Timer.publish(every: 0.35, on: .main, in: .common).autoconnect()
  var body: some View {
    HStack(spacing: 3) {
      ForEach(0..<3, id: \.self) { i in
        Circle().frame(width: 4, height: 4).opacity(phase == i ? 0.85 : 0.25)
      }
    }
    .foregroundStyle(.secondary)
    .onReceive(clock) { _ in phase = (phase + 1) % 3 }
    .accessibilityHidden(true)
  }
}

/// Four bars that rise with the signal. A channel that is open but silent shows
/// up immediately, instead of being discovered once the transcript is already
/// wrong.
struct LevelMeter: View {
  let level: Float
  var body: some View {
    HStack(alignment: .bottom, spacing: 1.5) {
      ForEach(0..<4, id: \.self) { i in
        let threshold = Float(i + 1) / 5
        RoundedRectangle(cornerRadius: 1)
          .fill(level > threshold ? Color.green : Color.secondary.opacity(0.25))
          .frame(width: 2.5, height: 4 + CGFloat(i) * 2.5)
      }
    }
    .frame(height: 12)
    .animation(.easeOut(duration: 0.15), value: level)
  }
}

/// Picking the language in the toolbar, where it is actually needed. Getting
/// it wrong wastes the whole call.
struct LanguagePicker: View {
  @ObservedObject var settings: AppSettings
  var disabled = false
  @State private var supported: [String] = []
  @State private var installed: [String] = []
  @State private var installing: String?

  private func name(_ id: String) -> String {
    Locale.current.localizedString(forIdentifier: id) ?? id
  }

  var body: some View {
    Menu {
      ForEach(supported, id: \.self) { code in
        Button {
          settings.locale = code
          if !installed.contains(code) { download(code) }
        } label: {
          if code == settings.locale { Label(name(code), systemImage: "checkmark") }
          else if installed.contains(code) { Text(name(code)) }
          else { Text("\(name(code)) — download") }
        }
      }
    } label: {
      HStack(spacing: 4) {
        Image(systemName: "globe").font(.caption)
        Text(installing == settings.locale ? "downloading…" : name(settings.locale)).font(.caption)
      }
    }
    .menuStyle(.borderlessButton)
    .menuIndicator(.hidden)
    .fixedSize()
    .disabled(disabled || installing != nil)
    .help(disabled ? "The language cannot change mid-call" : "Transcription language")
    .task {
      supported = await Transcriber.supportedLocales()
      installed = await Transcriber.installedLocales()
    }
  }

  private func download(_ code: String) {
    installing = code
    Task {
      try? await Transcriber.installModel(code)
      installed = await Transcriber.installedLocales()
      installing = nil
    }
  }
}

// MARK: - Live transcript

struct LiveTranscript: View {
  @ObservedObject var transcriber: Transcriber
  @Binding var finding: Bool
  @State private var jump: UUID?

  private var turns: [Turn] {
    Turn.group(transcriber.lines, draftMe: transcriber.draftMe, draftOthers: transcriber.draftOthers)
  }

  var body: some View {
    TranscriptColumn(turns: turns, live: true, finding: $finding, jump: $jump)
      .overlay(alignment: .center) {
        if turns.isEmpty {
          VStack(spacing: 8) {
            Image(systemName: "waveform").font(.system(size: 34)).foregroundStyle(.tertiary)
            Text("Listening…").foregroundStyle(.secondary)
            Text("Words appear grey while they are being recognised.")
              .font(.caption).foregroundStyle(.tertiary)
          }
          .padding(40)
        }
      }
  }
}

// MARK: - Header of the call in progress

/// One slim strip: that a call is being transcribed and for how long, a
/// level meter per channel, and the things done during a call.
struct RecordingBar: View {
  @ObservedObject var transcriber: Transcriber
  @ObservedObject var settings: AppSettings
  @ObservedObject var compact: CompactPanel
  @Binding var finding: Bool
  let showCompact: () -> Void

  var body: some View {
    HStack(spacing: 12) {
      RecordingDot()
      Text(transcriber.state == .stopping ? "Saving…" : "Current call")
        .font(.headline)
      TimelineView(.periodic(from: .now, by: 1)) { _ in
        Text(transcriber.elapsed)
          .font(.system(.callout, design: .monospaced))
          .foregroundStyle(.secondary)
      }
      Spacer()
      channel(.others, present: transcriber.hasCallChannel)
      channel(.me, present: transcriber.hasMicrophoneChannel)
      Divider().frame(height: 16)
      Toggle(isOn: $finding) { Label("Find", systemImage: "magnifyingglass").labelStyle(.iconOnly) }
        .toggleStyle(.button).buttonStyle(.borderless)
        .help("Find in this transcript (⌘F)")
        .keyboardShortcut("f", modifiers: .command)
      Toggle(isOn: $settings.muteMe) {
        Label("Mute Me", systemImage: settings.muteMe ? "mic.slash.fill" : "mic").labelStyle(.iconOnly)
      }
      .toggleStyle(.button).buttonStyle(.borderless)
      .help(settings.muteMe ? "Your side is not being transcribed" : "Stop transcribing your side")
      Button(action: showCompact) {
        Label("Compact View", systemImage: compact.showing ? "pip.exit" : "pip.enter").labelStyle(.iconOnly)
      }
      .buttonStyle(.borderless)
      .help(compact.showing ? "Close the compact view" : "Show the last lines in a small window that stays above the call")
      Button(role: .destructive) { AppModel.shared.stopTranscribing() } label: {
        Label("Stop Transcription", systemImage: "stop.fill").labelStyle(.iconOnly)
      }
      .buttonStyle(.borderless).tint(.red)
      .help("Stop transcription (⌘.)")
      .disabled(transcriber.state != .active)
      .keyboardShortcut(".", modifiers: .command)
    }
    .padding(.horizontal, 16).padding(.vertical, 9)
    .background(.bar)
  }

  @ViewBuilder
  private func channel(_ speaker: Line.Speaker, present: Bool) -> some View {
    if speaker == .me && transcriber.muteMe {
      Label("Me muted", systemImage: "mic.slash.fill")
        .font(.caption2).foregroundStyle(.secondary)
    } else if present {
      HStack(spacing: 5) {
        Text(speaker.rawValue).font(.caption2).foregroundStyle(speaker == .me ? Color.accentColor : Color.secondary)
        LevelMeter(level: transcriber.level[speaker] ?? 0)
      }
      .help(speaker == .me ? "Microphone: \(transcriber.microphoneName)" : "Everything the Mac plays")
      if speaker == .me && transcriber.micGated {
        Image(systemName: "mic.slash.fill")
          .font(.caption2).foregroundStyle(.orange)
          .help("Ignored while the call is talking, so the speakers do not come back in as you")
      }
    } else if transcriber.state == .active {
      Label("\(speaker.rawValue): no channel", systemImage: "exclamationmark.circle")
        .font(.caption2).foregroundStyle(.orange)
    }
  }
}

// MARK: - A stored call

struct CallView: View {
  let call: Call
  @ObservedObject var library: Library
  @State private var name = ""
  @State private var editing = false
  @State private var justCopied = false
  @State private var copyReset: Task<Void, Never>?
  @ObservedObject private var settings = AppModel.shared.settings
  @State private var naming = false
  @State private var namingError: String?

  enum Pane: String { case transcript = "Transcript", summary = "Summary" }
  @State private var pane = Pane.transcript
  @State private var lines: [Line] = []
  @State private var summary: Summary?
  @State private var profileID = ""
  @State private var summarizing = false
  @State private var summaryError: String?
  @State private var finding = false
  @State private var jump: UUID?

  /// The summary is offered when there is a model to write one, or when
  /// one was written earlier.
  private var offersSummary: Bool { settings.connection.configured || summary != nil }
  private var profile: SummaryProfile? {
    settings.profiles.first { $0.id == profileID } ?? settings.defaultProfile
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      VStack(alignment: .leading, spacing: 0) {
        header
        Text(call.readableDate).font(.caption).foregroundStyle(.secondary)
        if let namingError { Text(namingError).font(.caption).foregroundStyle(.orange) }
        if offersSummary { paneBar.padding(.top, 10) }
      }
      .padding(.horizontal, 16).padding(.top, 16).padding(.bottom, 10)
      Divider()
      if pane == .summary, offersSummary {
        SummaryPane(summary: summary, busy: summarizing, error: summaryError,
                    canSummarize: settings.connection.configured && profile != nil,
                    summarize: summarize,
                    toggle: { library.toggleTask(call, line: $0) },
                    open: openTime)
      } else {
        TranscriptColumn(turns: Turn.group(lines), finding: $finding, jump: $jump)
      }
    }
    .id(call.id)
    .onAppear(perform: load)
    .onChange(of: library.summariesChanged) { summary = library.summaryText(call).map(Summary.parse) }
  }

  private func load() {
    lines = library.lines(call)
    summary = library.summaryText(call).map(Summary.parse)
    pane = summary != nil ? .summary : .transcript
  }

  private var header: some View {
    HStack {
      if editing {
        TextField("Name", text: $name)
          .onSubmit(save)
          .textFieldStyle(.plain).font(.title2.weight(.semibold))
      } else {
        Text(call.title).font(.title2.weight(.semibold))
      }
      Button {
        if editing { save() } else { name = call.name; editing = true }
      } label: {
        Label(editing ? "Save Name" : "Rename", systemImage: editing ? "checkmark" : "pencil")
          .labelStyle(.iconOnly)
      }
      .buttonStyle(.borderless)
      .help(editing ? "Save the name" : "Rename this call")
      if settings.connection.configured, !editing {
        Button(action: suggest) {
          if naming { ProgressView().controlSize(.small) }
          else { Label("Suggest Name", systemImage: "sparkles").labelStyle(.iconOnly) }
        }
        .buttonStyle(.borderless)
        .disabled(naming)
        .help("Ask the connected model to name this call from its transcript")
      }
      Spacer()
      Toggle(isOn: $finding) { Label("Find", systemImage: "magnifyingglass").labelStyle(.iconOnly) }
        .toggleStyle(.button).buttonStyle(.borderless)
        .help("Find in this transcript (⌘F)")
        .keyboardShortcut("f", modifiers: .command)
        .onChange(of: finding) { _, on in if on { pane = .transcript } }
      Button(action: copy) {
        Label(justCopied ? "Copied" : "Copy",
              systemImage: justCopied ? "checkmark" : "doc.on.doc")
          .labelStyle(.iconOnly)
      }
      .buttonStyle(.borderless)
      .tint(justCopied ? .green : nil)
      .help(justCopied ? "Copied" : "Copy the whole transcript to the clipboard (⇧⌘C)")
      .keyboardShortcut("c", modifiers: [.command, .shift])

      Button { library.revealInFinder(call) } label: { Label("Show in Finder", systemImage: "folder").labelStyle(.iconOnly) }
        .buttonStyle(.borderless).help("Show the file in Finder")
      Button(role: .destructive) { library.delete(call) } label: { Label("Move to Trash", systemImage: "trash").labelStyle(.iconOnly) }
        .buttonStyle(.borderless).help("Move the transcript and its summary to the Trash")
    }
  }

  private var paneBar: some View {
    HStack(spacing: 10) {
      Picker("View", selection: $pane) {
        Text(Pane.transcript.rawValue).tag(Pane.transcript)
        Text(Pane.summary.rawValue).tag(Pane.summary)
      }
      .pickerStyle(.segmented).labelsHidden().fixedSize()
      Spacer()
      if pane == .summary, settings.connection.configured {
        if let made = summary?.profile, !made.isEmpty, made != profile?.name {
          Text("Made with \(made)").font(.caption).foregroundStyle(.tertiary)
        }
        Picker("Profile", selection: Binding(get: { profile?.id ?? "" }, set: { profileID = $0 })) {
          ForEach(settings.profiles) { Text($0.name.isEmpty ? "Untitled" : $0.name).tag($0.id) }
        }
        .fixedSize()
        .help("What the summary contains. Profiles are edited in Settings.")
        Button(action: summarize) {
          if summarizing { ProgressView().controlSize(.small) }
          else { Label(summary == nil ? "Summarize" : "Summarize Again", systemImage: "sparkles") }
        }
        .disabled(summarizing || profile == nil)
        .help("Send this transcript to the connected model and store its summary")
      }
    }
  }

  private func summarize() {
    guard let profile, !summarizing else { return }
    summarizing = true
    summaryError = nil
    Task {
      do { try await library.summarize(call, profile: profile) }
      catch { summaryError = error.localizedDescription }
      summarizing = false
    }
  }

  /// A time in the summary leads to the line spoken then, or the last one
  /// before it.
  private func openTime(_ time: String) {
    let wanted = time.count == 5 ? time + ":59" : time
    guard let line = lines.last(where: { $0.shortTime <= wanted }) ?? lines.first else { return }
    finding = false
    pane = .transcript
    Task { @MainActor in
      try? await Task.sleep(nanoseconds: 150_000_000)   // let the transcript appear first
      jump = line.id
    }
  }

  private func save() {
    library.rename(call, to: name)
    editing = false
  }

  private func suggest() {
    naming = true
    namingError = nil
    Task {
      do { try await library.suggestName(for: call) }
      catch { namingError = error.localizedDescription }
      naming = false
    }
  }

  private func copy() {
    guard library.copyToClipboard(call) else { return }
    justCopied = true
    copyReset?.cancel()
    copyReset = Task {
      try? await Task.sleep(nanoseconds: 2_000_000_000)
      guard !Task.isCancelled else { return }
      justCopied = false
    }
  }
}

// MARK: - Summary

struct SummaryPane: View {
  let summary: Summary?
  let busy: Bool
  let error: String?
  let canSummarize: Bool
  let summarize: () -> Void
  let toggle: (Int) -> Void
  let open: (String) -> Void

  var body: some View {
    if let summary {
      ScrollView {
        VStack(alignment: .leading, spacing: 18) {
          if let error { Warning(text: error) }
          ForEach(summary.sections) { section in
            VStack(alignment: .leading, spacing: 7) {
              if !section.title.isEmpty {
                Text(section.title).font(.caption.weight(.semibold)).textCase(.uppercase).foregroundStyle(.secondary)
              }
              ForEach(section.items) { item in row(item) }
            }
          }
        }
        .frame(maxWidth: 720, alignment: .leading)
        .padding(.horizontal, 22).padding(.vertical, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .opacity(busy ? 0.45 : 1)
    } else {
      VStack(spacing: 10) {
        Image(systemName: "sparkles").font(.system(size: 34)).foregroundStyle(.tertiary)
        if busy {
          ProgressView().controlSize(.small)
          Text("The model is reading the transcript…").foregroundStyle(.secondary)
        } else {
          Text("No summary yet").foregroundStyle(.secondary)
          if canSummarize {
            Button(action: summarize) { Label("Summarize", systemImage: "sparkles") }
          }
          Text("The transcript text is sent to the model set in Settings, and nowhere else.")
            .font(.caption).foregroundStyle(.tertiary)
        }
        if let error { Text(error).font(.callout).foregroundStyle(.orange).multilineTextAlignment(.center) }
      }
      .padding(40)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
  }

  private func row(_ item: Summary.Item) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 9) {
      if let done = item.done {
        Button { toggle(item.id) } label: {
          Image(systemName: done ? "checkmark.square.fill" : "square")
            .foregroundStyle(done ? Color.accentColor : Color.secondary)
        }
        .buttonStyle(.plain)
        .help(done ? "Mark as not done" : "Mark as done")
      } else if let time = item.time {
        Button { open(time) } label: {
          Text(time.prefix(5)).font(.system(size: 11, design: .monospaced))
        }
        .buttonStyle(.link)
        .help("Show this moment in the transcript")
      } else {
        Text("•").foregroundStyle(.tertiary)
      }
      Text(item.text)
        .strikethrough(item.done == true).foregroundStyle(item.done == true ? .secondary : .primary)
        .textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
      if let owner = item.owner {
        Text(owner).font(.caption2.weight(.medium))
          .padding(.horizontal, 6).padding(.vertical, 1.5)
          .background((owner == "Me" ? Color.accentColor : Color.secondary).opacity(0.15), in: Capsule())
          .foregroundStyle(owner == "Me" ? Color.accentColor : Color.secondary)
      }
    }
  }
}

struct Warning: View {
  let text: String
  var body: some View {
    HStack(spacing: 6) {
      Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
      Text(text).font(.callout)
      Spacer()
    }
    .padding(.horizontal, 16).padding(.vertical, 8)
    .background(Color.orange.opacity(0.12))
  }
}
