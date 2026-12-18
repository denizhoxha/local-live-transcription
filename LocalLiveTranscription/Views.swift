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

// MARK: - Bubble

/// One turn. Others fall left, Me falls right: the column says who is
/// speaking before you read a word.
struct Bubble: View {
  let speaker: Line.Speaker
  let time: String?
  let text: String
  var draft = false

  private var isMe: Bool { speaker == .me }

  var body: some View {
    HStack(alignment: .top, spacing: 0) {
      if isMe { Color.clear.frame(maxWidth: .infinity) }

      VStack(alignment: isMe ? .trailing : .leading, spacing: 4) {
        HStack(spacing: 6) {
          if isMe, let t = time { stamp(t) }
          Text(speaker.rawValue)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(isMe ? Color.accentColor : Color.secondary)
          if !isMe, let t = time { stamp(t) }
          if draft { TypingDots() }
        }
        Text(text)
          .textSelection(.enabled)
          .multilineTextAlignment(.leading)
          .fixedSize(horizontal: false, vertical: true)
          .foregroundStyle(draft ? .secondary : .primary)
          .padding(.horizontal, 13).padding(.vertical, 10)
          .lineSpacing(2)
          .background(background, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
          .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
              .strokeBorder(draft ? Color.secondary.opacity(0.25) : .clear,
                            style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
          )
      }
      .frame(maxWidth: .infinity, alignment: isMe ? .trailing : .leading)
      .padding(isMe ? .leading : .trailing, 28)

      if !isMe { Color.clear.frame(maxWidth: .infinity) }
    }
    .transition(.opacity)
  }

  private func stamp(_ t: String) -> some View {
    Text(t).font(.system(size: 10, design: .monospaced)).foregroundStyle(.tertiary)
  }

  private var background: Color {
    if draft { return Color.secondary.opacity(0.06) }
    return isMe ? Color.accentColor.opacity(0.14) : Color.secondary.opacity(0.12)
  }
}

/// Fixed labels so the sides do not depend on colour alone.
struct ColumnHeaders: View {
  var body: some View {
    HStack(spacing: 0) {
      Text("Others").frame(maxWidth: .infinity, alignment: .leading)
      Text("Me").frame(maxWidth: .infinity, alignment: .trailing)
    }
    .font(.caption2.weight(.semibold))
    .foregroundStyle(.tertiary)
    .textCase(.uppercase)
    .padding(.horizontal, 20).padding(.vertical, 7)
    .background(.bar)
  }
}

// MARK: - Live transcript

struct LiveTranscript: View {
  @ObservedObject var transcriber: Transcriber

  private var isEmpty: Bool {
    transcriber.lines.isEmpty && transcriber.draftMe.isEmpty && transcriber.draftOthers.isEmpty
  }

  var body: some View {
    ScrollViewReader { scroll in
      ScrollView {
        LazyVStack(spacing: 10) {
          ForEach(transcriber.lines) { line in
            Bubble(speaker: line.speaker, time: line.shortTime, text: line.text).id(line.id)
          }
          if !transcriber.draftOthers.isEmpty {
            Bubble(speaker: .others, time: nil, text: transcriber.draftOthers, draft: true).id("draft-others")
          }
          if !transcriber.draftMe.isEmpty {
            Bubble(speaker: .me, time: nil, text: transcriber.draftMe, draft: true).id("draft-me")
          }
          Color.clear.frame(height: 1).id("bottom")
        }
        .padding(.horizontal, 18).padding(.vertical, 14)
        .animation(.easeOut(duration: 0.18), value: transcriber.lines.count)
      }
      .background(alignment: .center) {
        if !isEmpty {
          Rectangle().fill(Color.secondary.opacity(0.12)).frame(width: 1)
        }
      }
      .onChange(of: transcriber.lines.count) { scrollToBottom(scroll) }
      .onChange(of: transcriber.draftOthers) { scrollToBottom(scroll) }
      .onChange(of: transcriber.draftMe) { scrollToBottom(scroll) }
      .overlay(alignment: .center) {
        if isEmpty {
          VStack(spacing: 8) {
            Image(systemName: "waveform").font(.system(size: 34)).foregroundStyle(.tertiary)
            Text("Listening…").foregroundStyle(.secondary)
            Text("Others show on the left, you on the right.")
              .font(.caption).foregroundStyle(.tertiary)
          }
          .padding(40)
        }
      }
    }
  }

  private func scrollToBottom(_ scroll: ScrollViewProxy) {
    withAnimation(.easeOut(duration: 0.2)) { scroll.scrollTo("bottom", anchor: .bottom) }
  }
}

// MARK: - Header of the call in progress

/// Acta's bar also had a name field. Here the file is named by date and
/// time, so the bar reports elapsed time and a level meter per channel, and
/// carries the Stop button.
struct RecordingBar: View {
  @ObservedObject var transcriber: Transcriber

  var body: some View {
    HStack(spacing: 12) {
      RecordingDot()
      Text(transcriber.state == .stopping ? "Saving…" : "Current call")
        .font(.title3.weight(.medium))
      TimelineView(.periodic(from: .now, by: 1)) { _ in
        Text(transcriber.elapsed)
          .font(.system(.body, design: .monospaced))
          .foregroundStyle(.secondary)
      }
      Spacer()
      channel(.others, present: transcriber.hasCallChannel)
      channel(.me, present: transcriber.hasMicrophoneChannel)
      Button(role: .destructive) { AppModel.shared.stopTranscribing() } label: {
        Label("Stop Transcription", systemImage: "stop.fill").labelStyle(.iconOnly)
      }
      .help("Stop transcription (⌘.)")
      .disabled(transcriber.state != .active)
      .keyboardShortcut(".", modifiers: .command)
    }
    .padding(.horizontal, 16).padding(.vertical, 10)
    .background(.bar)
  }

  @ViewBuilder
  private func channel(_ speaker: Line.Speaker, present: Bool) -> some View {
    if speaker == .me && transcriber.muteMe {
      Label("Me muted", systemImage: "mic.slash.fill")
        .font(.caption2).foregroundStyle(.secondary)
    } else if present {
      HStack(spacing: 5) {
        LevelMeter(level: transcriber.level[speaker] ?? 0)
        Text(speaker.rawValue).font(.caption2).foregroundStyle(.tertiary)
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

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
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
          .buttonStyle(.borderless).help("Move to Trash")
      }
      Text(call.readableDate).font(.caption).foregroundStyle(.secondary)
      if let namingError { Text(namingError).font(.caption).foregroundStyle(.orange) }
      Divider().padding(.vertical, 10)
      ScrollView {
        LazyVStack(spacing: 10) {
          ForEach(library.lines(call)) { line in
            Bubble(speaker: line.speaker, time: line.shortTime, text: line.text)
          }
        }
        .padding(.vertical, 6)
      }
      .background(alignment: .center) {
        Rectangle().fill(Color.secondary.opacity(0.12)).frame(width: 1)
      }
    }
    .padding(16)
    .id(call.id)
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
