import Foundation

/// A line of transcript, already attributed to a source.
struct Line: Identifiable, Hashable {
  /// The microphone is "Me"; everything the Mac plays is "Others". These raw
  /// values are what gets written to the Markdown file.
  enum Speaker: String { case me = "Me", others = "Others" }

  let id = UUID()
  let speaker: Speaker
  let time: Date
  let text: String

  init(speaker: Speaker, time: Date = Date(), text: String) {
    self.speaker = speaker; self.time = time; self.text = text
  }

  var shortTime: String { Line.clock.string(from: time) }

  private static let clock: DateFormatter = {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "HH:mm:ss"
    return f
  }()
}
