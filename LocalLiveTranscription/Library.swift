import Foundation
import Combine
import AppKit

/// The history. No database: every call is a Markdown file in the transcripts
/// folder, readable and editable with anything.
///
/// Derived from Acta's `Library.swift` (MIT, © 2026 Jose Guzman).
@MainActor
final class Library: ObservableObject {
  @Published private(set) var calls: [Call] = []
  /// Bumped when a summary file is written, so views read it again.
  @Published private(set) var summariesChanged = 0

  private let settings: AppSettings
  private var watching: AnyCancellable?

  init(settings: AppSettings) {
    self.settings = settings
    watching = settings.$chosenFolder.sink { [weak self] _ in
      Task { @MainActor in self?.reload() }
    }
    reload()
  }

  private static let stamp: DateFormatter = {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "yyyy-MM-dd_HH-mm-ss"
    return f
  }()

  func reload() {
    let urls = (try? FileManager.default.contentsOfDirectory(at: settings.outputFolder,
                includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
    calls = urls
      .filter { $0.pathExtension == "md" && !$0.lastPathComponent.hasSuffix(Library.summarySuffix) }
      .map { url in
        let base = url.deletingPathExtension().lastPathComponent
        let (date, name) = Library.parse(base, url: url)
        return Call(id: base, name: name, date: date, url: url)
      }
      .sorted { $0.date > $1.date }
  }

  /// Files are named `YYYY-MM-DD_HH-MM-SS.md`, or `YYYY-MM-DD_HH-MM-SS name.md`
  /// once renamed. Any other Markdown file in the folder is listed by its name.
  private static func parse(_ base: String, url: URL) -> (Date, String) {
    if base.count >= 19, let d = stamp.date(from: String(base.prefix(19))) {
      return (d, String(base.dropFirst(19)).trimmingCharacters(in: .whitespaces))
    }
    let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    return (modified ?? Date(), base)
  }

  func text(_ c: Call) -> String {
    (try? String(contentsOf: c.url, encoding: .utf8)) ?? ""
  }

  /// Reads a call's lines back from disk: `**Me** [14:03:38]: text`.
  func lines(_ c: Call) -> [Line] {
    let clock = DateFormatter()
    clock.locale = Locale(identifier: "en_US_POSIX")
    clock.dateFormat = "HH:mm:ss"
    return text(c).split(separator: "\n").compactMap { raw in
      let s = String(raw)
      let speaker: Line.Speaker
      if s.hasPrefix("**Me** [") { speaker = .me }
      else if s.hasPrefix("**Others** [") { speaker = .others }
      else { return nil }
      guard let open = s.firstIndex(of: "["), let close = s.firstIndex(of: "]"),
            let colon = s[close...].firstIndex(of: ":") else { return nil }
      let time = clock.date(from: String(s[s.index(after: open)..<close])) ?? c.date
      let text = String(s[s.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
      return Line(speaker: speaker, time: time, text: text)
    }
  }

  /// The transcript as something worth pasting elsewhere: the Markdown on disk
  /// carries `**Me**` markers that are noise in a chat or a ticket.
  func plainText(_ c: Call) -> String {
    let body = lines(c)
      .map { "[\($0.shortTime)] \($0.speaker.rawValue): \($0.text)" }
      .joined(separator: "\n")
    guard !body.isEmpty else { return "" }
    return "\(c.title) — \(c.readableDate)\n\n\(body)\n"
  }

  @discardableResult
  func copyToClipboard(_ c: Call) -> Bool {
    let text = plainText(c)
    guard !text.isEmpty else { return false }
    NSPasteboard.general.clearContents()
    return NSPasteboard.general.setString(text, forType: .string)
  }

  /// Asks the connected model for a name and renames the call to it. The
  /// transcript text goes to the server set in Settings and nowhere else.
  func suggestName(for c: Call) async throws {
    let transcript = lines(c).map { "\($0.speaker.rawValue): \($0.text)" }.joined(separator: "\n")
    guard !transcript.isEmpty else { throw ModelConnection.Failure("This call has no text to name it from.") }
    let name = try await settings.connection.name(forTranscript: transcript)
    guard rename(c, to: name) else {
      throw ModelConnection.Failure("Could not rename the file: another call from the same second already has that name.")
    }
  }

  // MARK: Summaries

  /// A summary lives beside its transcript: `<same name>.summary.md`.
  static let summarySuffix = ".summary.md"

  func summaryURL(_ c: Call) -> URL {
    c.url.deletingLastPathComponent().appendingPathComponent(c.id + Library.summarySuffix)
  }

  func summaryText(_ c: Call) -> String? {
    try? String(contentsOf: summaryURL(c), encoding: .utf8)
  }

  /// Asks the connected model for a summary in the profile's parts and
  /// stores it. The transcript text goes to the server set in Settings and
  /// nowhere else. An earlier summary of the call is replaced.
  func summarize(_ c: Call, profile: SummaryProfile) async throws {
    let transcript = lines(c).map { "[\($0.shortTime)] \($0.speaker.rawValue): \($0.text)" }.joined(separator: "\n")
    guard !transcript.isEmpty else { throw ModelConnection.Failure("This call has no text to summarize.") }
    let body = try await settings.connection.summary(ofTranscript: transcript, profile: profile)
    // The call may have been renamed while the model was working.
    let now = calls.first { $0.id.hasPrefix(c.id.prefix(19)) && $0.date == c.date } ?? c
    do {
      try (Summary.header(profile: profile.name) + "\n\n" + body + "\n")
        .write(to: summaryURL(now), atomically: true, encoding: .utf8)
    } catch { throw ModelConnection.Failure("Could not save the summary: \(error.localizedDescription)") }
    summariesChanged += 1
  }

  func toggleTask(_ c: Call, line: Int) {
    guard let text = summaryText(c) else { return }
    try? Summary.toggling(line: line, in: text).write(to: summaryURL(c), atomically: true, encoding: .utf8)
    summariesChanged += 1
  }

  /// Renaming keeps the date and time at the front of the file name.
  @discardableResult
  func rename(_ c: Call, to newName: String) -> Bool {
    let clean = newName.trimmingCharacters(in: .whitespaces)
      .replacingOccurrences(of: "/", with: "-")
      .replacingOccurrences(of: ":", with: "-")
    guard clean != c.name else { return true }
    let base = Library.stamp.string(from: c.date) + (clean.isEmpty ? "" : " \(clean)")
    let destination = c.url.deletingLastPathComponent().appendingPathComponent("\(base).md")
    guard !FileManager.default.fileExists(atPath: destination.path) else { return false }
    let moved = (try? FileManager.default.moveItem(at: c.url, to: destination)) != nil
    if moved {
      try? FileManager.default.moveItem(at: summaryURL(c),
        to: destination.deletingLastPathComponent().appendingPathComponent(base + Library.summarySuffix))
    }
    reload()
    return moved
  }

  /// Deleting means the Trash, not destruction.
  func delete(_ c: Call) {
    try? FileManager.default.trashItem(at: c.url, resultingItemURL: nil)
    try? FileManager.default.trashItem(at: summaryURL(c), resultingItemURL: nil)
    reload()
  }

  func revealInFinder(_ c: Call) {
    NSWorkspace.shared.activateFileViewerSelecting([c.url])
  }
}
