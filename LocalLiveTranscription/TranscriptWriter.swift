import Foundation

/// Writes one call to one Markdown file. Text only.
///
/// The file is created when the first line arrives, so a microphone that was
/// opened and closed without anyone speaking leaves nothing behind. Each line
/// is appended as soon as it is final, so a crash loses nothing already said.
@MainActor
final class TranscriptWriter {

  private let folder: URL
  private let startedAt: Date
  private var handle: FileHandle?
  private var scoped = false
  private(set) var fileURL: URL?
  private(set) var failure: String?

  init(folder: URL, startedAt: Date) {
    self.folder = folder
    self.startedAt = startedAt
  }

  static func fileName(for date: Date) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "yyyy-MM-dd_HH-mm-ss"
    return f.string(from: date) + ".md"
  }

  func append(_ line: Line) {
    if handle == nil, failure == nil { open() }
    handle?.write(Data("**\(line.speaker.rawValue)** [\(line.shortTime)]: \(line.text)\n\n".utf8))
  }

  private func open() {
    scoped = folder.startAccessingSecurityScopedResource()
    let fm = FileManager.default
    do {
      try fm.createDirectory(at: folder, withIntermediateDirectories: true)
      let url = folder.appendingPathComponent(TranscriptWriter.fileName(for: startedAt))
      let title = DateFormatter()
      title.locale = Locale(identifier: "en_US_POSIX")
      title.dateFormat = "yyyy-MM-dd HH:mm"
      try Data("# Call \(title.string(from: startedAt))\n\n".utf8).write(to: url, options: .withoutOverwriting)
      let h = try FileHandle(forWritingTo: url)
      try h.seekToEnd()
      handle = h
      fileURL = url
    } catch {
      failure = "Could not write to \(folder.path): \(error.localizedDescription)"
    }
  }

  func close() {
    try? handle?.close()
    handle = nil
    if scoped { folder.stopAccessingSecurityScopedResource(); scoped = false }
  }
}
