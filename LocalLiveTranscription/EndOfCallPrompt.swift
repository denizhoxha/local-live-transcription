import AppKit
import SwiftUI

/// The question asked when a call ends and the setting is "Ask me": a small
/// floating window, not a modal alert, so the transcript keeps flowing behind
/// it and it can be withdrawn if the call comes back.
@MainActor
final class EndOfCallPrompt {
  private var panel: NSPanel?
  private var delegate: CloseHandler?

  func show(onStop: @escaping () -> Void, onKeep: @escaping () -> Void) {
    guard panel == nil else { return }
    let content = VStack(alignment: .leading, spacing: 10) {
      Text("The call seems to be over").font(.headline)
      Text("The other app has released the microphone. Transcription is still running.")
        .font(.callout).foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
      HStack {
        Spacer()
        Button("Keep Transcribing") { [weak self] in self?.close(); onKeep() }
          .keyboardShortcut(.cancelAction)
        Button("Stop Transcription") { [weak self] in self?.close(); onStop() }
          .keyboardShortcut(.defaultAction)
      }
    }
    .padding(18)
    .frame(width: 360)

    let panel = NSPanel(contentViewController: NSHostingController(rootView: content))
    panel.styleMask = [.titled, .closable, .nonactivatingPanel]
    panel.title = "Local Live Transcription"
    panel.level = .floating
    panel.hidesOnDeactivate = false
    panel.isReleasedWhenClosed = false
    // Closing it with the red button is the same answer as "Keep Transcribing".
    let delegate = CloseHandler { [weak self] in self?.panel = nil; self?.delegate = nil; onKeep() }
    panel.delegate = delegate
    self.delegate = delegate
    panel.center()
    panel.orderFrontRegardless()
    self.panel = panel
  }

  /// Withdraws the question without it counting as an answer.
  func close() {
    guard let panel else { return }
    panel.delegate = nil
    self.panel = nil
    delegate = nil
    panel.close()
  }

  private final class CloseHandler: NSObject, NSWindowDelegate {
    let onClose: () -> Void
    init(_ onClose: @escaping () -> Void) { self.onClose = onClose }
    func windowWillClose(_ notification: Notification) { onClose() }
  }
}
