import AppKit
import Combine
import SwiftUI

/// A question about the call: "start transcribing?" when one begins, "stop?"
/// when one ends. A small floating window, not a modal alert, so nothing
/// waits behind it and it can be withdrawn when the question no longer
/// applies. It does not take the keyboard away from the call app.
@MainActor
final class CallPrompt {
  struct Question {
    let title: String
    let message: String
    /// The default button.
    let yes: String
    /// The other button; closing the window gives the same answer.
    let no: String
  }

  static let start = Question(
    title: "A call seems to have started",
    message: "Another app is using the microphone. Nothing is being transcribed.",
    yes: "Start Transcription", no: "Not Now")
  static let stop = Question(
    title: "The call seems to be over",
    message: "The other app has released the microphone. Transcription is still running.",
    yes: "Stop Transcription", no: "Keep Transcribing")

  private var panel: NSPanel?
  private var delegate: CloseHandler?
  private var countdown: Task<Void, Never>?

  var showing: Bool { panel != nil }

  /// - Parameter answerYesAfter: with a number of seconds, the question
  ///   answers itself "yes" when that time passes without a click, and shows
  ///   the countdown. `onTimeout` is then called instead of `onYes`.
  func show(_ question: Question, answerYesAfter seconds: Int? = nil,
            onYes: @escaping () -> Void, onNo: @escaping () -> Void,
            onTimeout: (() -> Void)? = nil) {
    guard panel == nil else { return }
    let content = VStack(alignment: .leading, spacing: 10) {
      Text(question.title).font(.headline)
      Text(question.message)
        .font(.callout).foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
      if let seconds { Countdown(seconds: seconds, action: question.yes) }
      HStack {
        Spacer()
        Button(question.no) { [weak self] in self?.close(); onNo() }
          .keyboardShortcut(.cancelAction)
        Button(question.yes) { [weak self] in self?.close(); onYes() }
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
    // Closing it with the red button is the same answer as the "no" button.
    let delegate = CloseHandler { [weak self] in
      self?.countdown?.cancel(); self?.countdown = nil
      self?.panel = nil; self?.delegate = nil; onNo()
    }
    panel.delegate = delegate
    self.delegate = delegate
    panel.center()
    panel.orderFrontRegardless()
    self.panel = panel

    if let seconds {
      countdown = Task { [weak self] in
        try? await Task.sleep(nanoseconds: UInt64(seconds) * 1_000_000_000)
        guard !Task.isCancelled, let self, self.panel === panel else { return }
        self.close()
        (onTimeout ?? onYes)()
      }
    }
  }

  /// Withdraws the question without it counting as an answer.
  func close() {
    countdown?.cancel(); countdown = nil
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

/// "Stop Transcription in 3 s": counts down under the question so it is
/// clear the window will act by itself.
private struct Countdown: View {
  let seconds: Int
  let action: String
  @State private var left: Int

  init(seconds: Int, action: String) {
    self.seconds = seconds; self.action = action
    _left = State(initialValue: seconds)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      ProgressView(value: Double(seconds - left), total: Double(max(1, seconds)))
      Text("\(action) in \(left) s unless you answer.")
        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
    }
    .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in
      if left > 0 { left -= 1 }
    }
  }
}
