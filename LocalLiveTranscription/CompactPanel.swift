import AppKit
import SwiftUI

/// A small window that stays above the call app and shows only the last few
/// words, with Mute Me and Stop. It does not take the keyboard from the call.
@MainActor
final class CompactPanel: NSObject, ObservableObject, NSWindowDelegate {
  @Published private(set) var showing = false
  private var panel: NSPanel?

  func toggle(transcriber: Transcriber, settings: AppSettings, expand: @escaping () -> Void) {
    if showing { close() } else { show(transcriber: transcriber, settings: settings, expand: expand) }
  }

  func show(transcriber: Transcriber, settings: AppSettings, expand: @escaping () -> Void) {
    guard panel == nil else { panel?.orderFrontRegardless(); return }
    let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 380, height: 150),
                    styleMask: [.titled, .closable, .resizable, .fullSizeContentView, .nonactivatingPanel, .utilityWindow],
                    backing: .buffered, defer: false)
    p.titleVisibility = .hidden
    p.titlebarAppearsTransparent = true
    p.standardWindowButton(.miniaturizeButton)?.isHidden = true
    p.standardWindowButton(.zoomButton)?.isHidden = true
    p.isFloatingPanel = true
    p.level = .floating
    p.hidesOnDeactivate = false
    p.isMovableByWindowBackground = true
    p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    p.isReleasedWhenClosed = false
    p.minSize = NSSize(width: 260, height: 100)
    p.delegate = self
    p.contentView = NSHostingView(rootView: CompactView(transcriber: transcriber, settings: settings,
                                                        expand: { [weak self] in self?.close(); expand() }))
    // Top right of the screen the first time; where it was left after that.
    if !p.setFrameUsingName("compact") , let screen = NSScreen.main?.visibleFrame {
      p.setFrameTopLeftPoint(NSPoint(x: screen.maxX - 400, y: screen.maxY - 20))
    }
    p.setFrameAutosaveName("compact")
    p.orderFrontRegardless()
    panel = p
    showing = true
  }

  func close() {
    panel?.close()
    panel = nil
    showing = false
  }

  func windowWillClose(_ notification: Notification) {
    panel = nil
    showing = false
  }
}

struct CompactView: View {
  @ObservedObject var transcriber: Transcriber
  @ObservedObject var settings: AppSettings
  let expand: () -> Void

  /// Only the newest paragraphs: this is a glance, not a reader.
  private var turns: [Turn] {
    Array(Turn.group(transcriber.lines.suffix(12), draftMe: transcriber.draftMe, draftOthers: transcriber.draftOthers).suffix(3))
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 8) {
        if transcriber.active { RecordingDot() }
        TimelineView(.periodic(from: .now, by: 1)) { _ in
          Text(transcriber.active ? transcriber.elapsed : "Not transcribing")
            .font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
        }
        Spacer()
        Toggle(isOn: $settings.muteMe) {
          Label("Mute Me", systemImage: settings.muteMe ? "mic.slash.fill" : "mic").labelStyle(.iconOnly)
        }
        .toggleStyle(.button).buttonStyle(.borderless)
        .help(settings.muteMe ? "Your side is not being transcribed" : "Stop transcribing your side")
        Button(action: expand) { Label("Open Full Window", systemImage: "arrow.up.left.and.arrow.down.right").labelStyle(.iconOnly) }
          .buttonStyle(.borderless).help("Open the full transcripts window")
        Button { AppModel.shared.toggleTranscribing() } label: {
          Label(transcriber.active ? "Stop Transcription" : "Start Transcription",
                systemImage: transcriber.active ? "stop.fill" : "record.circle").labelStyle(.iconOnly)
        }
        .buttonStyle(.borderless).tint(.red)
        .disabled(transcriber.state == .starting || transcriber.state == .stopping)
        .help(transcriber.active ? "Stop transcription" : "Start transcription")
      }
      .padding(.leading, 18)   // clear of the close button

      ScrollViewReader { scroll in
        ScrollView {
          VStack(alignment: .leading, spacing: 5) {
            if turns.isEmpty {
              Text(transcriber.active ? "Listening…" : "Start a transcript to see it here.")
                .font(.callout).foregroundStyle(.tertiary)
            }
            ForEach(turns) { turn in
              let who = Text(turn.speaker.rawValue).fontWeight(.semibold)
                .foregroundStyle(turn.speaker == .me ? Color.accentColor : Color.secondary)
              let draft = Text(turn.draft.isEmpty ? "" : (turn.text.isEmpty ? "" : " ") + turn.draft + " …").foregroundStyle(.tertiary)
              Text("\(who)  \(Text(turn.text))\(draft)")
                .font(.callout).lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Color.clear.frame(height: 1).id("end")
          }
        }
        .defaultScrollAnchor(.bottom)
        .onChange(of: turns) { scroll.scrollTo("end", anchor: .bottom) }
      }
    }
    .padding(.horizontal, 12).padding(.bottom, 10).padding(.top, 6)
    .frame(minWidth: 260, maxWidth: .infinity, minHeight: 100, maxHeight: .infinity, alignment: .top)
    .background(.regularMaterial)
    .ignoresSafeArea()
  }
}
