import Foundation

/// What a summary should contain: its parts, in order, and how to write them.
/// The user keeps several, one per kind of call.
struct SummaryProfile: Codable, Identifiable, Hashable {
  var id = UUID().uuidString
  var name: String
  var parts: [String]
  var instructions = ""
  /// Empty means the language of the call.
  var language = ""

  static let starters: [SummaryProfile] = [
    SummaryProfile(name: "Team meeting", parts: ["Overview", "Decisions", "Actions", "Insights", "Open questions"]),
    SummaryProfile(name: "Customer call", parts: ["Overview", "What the customer needs", "Objections", "Commitments", "Actions"]),
    SummaryProfile(name: "1:1", parts: ["Topics", "Feedback", "Decisions", "Actions"]),
    SummaryProfile(name: "Interview", parts: ["Overview", "Strengths", "Concerns", "Notable answers", "Next steps"]),
  ]

  /// The system prompt. The transcript itself goes in the user message.
  var prompt: String {
    let wanted = parts.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    var p = """
      You summarize call transcripts. Each transcript line looks like "[14:03:38] Me: words". \
      "Me" is the person who asked for this summary; "Others" is everyone else on the call, and they are not told apart.

      Write Markdown with these sections, in this order, each under a level-2 heading written exactly as given:
      \(wanted.map { "## \($0)" }.joined(separator: "\n"))

      Under each heading write short bullet points that start with "- ".
      Begin a bullet with the time stamp of the transcript line it comes from, in square brackets, like "- [14:03:38] The release moves to Thursday".
      A task or action someone has to do is written as "- [ ] the task (Me)" or "- [ ] the task (Others)", saying who owns it, without a time stamp.
      Use only what the transcript says. Do not invent names, dates or facts. Leave a section out when the call has nothing for it.
      Write nothing before the first heading and nothing after the last bullet.
      """
    let lang = language.trimmingCharacters(in: .whitespaces)
    p += "\n" + (lang.isEmpty ? "Write in the language the call was held in; keep the headings as given."
                              : "Write in \(lang); keep the headings as given.")
    let extra = instructions.trimmingCharacters(in: .whitespacesAndNewlines)
    if !extra.isEmpty { p += "\n\nMore instructions from the user:\n\(extra)" }
    return p
  }
}

/// A summary as stored: a Markdown file beside the transcript, read back
/// into sections for display.
struct Summary: Equatable {
  struct Item: Identifiable, Equatable {
    let id: Int               // the line's index in the file, so a tick can be written back
    var text: String
    var time: String?         // "14:03:38" or "14:03"
    var done: Bool?           // nil when the item is not a task
    var owner: String?
  }
  struct Section: Identifiable, Equatable {
    var id: Int
    var title: String
    var items: [Item]
  }

  var profile = ""
  var sections: [Section] = []

  static func header(profile: String) -> String { "# Summary (\(profile))" }

  /// What the model sent, made safe to store: thinking and code fences
  /// removed, and anything in front of the first heading dropped.
  static func tidy(_ answer: String) -> String {
    var lines = ModelConnection.withoutThinking(answer).components(separatedBy: .newlines)
      .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("```") }
    if let first = lines.firstIndex(where: { $0.hasPrefix("#") }) { lines.removeFirst(first) }
    lines = lines.filter { !$0.hasPrefix("# ") }   // a title of the model's own; ours goes on top
    return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
  }

  static func parse(_ markdown: String) -> Summary {
    var s = Summary()
    for (index, raw) in markdown.components(separatedBy: .newlines).enumerated() {
      let line = raw.trimmingCharacters(in: .whitespaces)
      if line.isEmpty { continue }
      if line.hasPrefix("# ") {
        if let open = line.firstIndex(of: "("), let close = line.lastIndex(of: ")"), open < close {
          s.profile = String(line[line.index(after: open)..<close])
        }
      } else if line.hasPrefix("##") {
        let title = line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "*", with: "")
        s.sections.append(Section(id: index, title: title, items: []))
      } else {
        if s.sections.isEmpty { s.sections.append(Section(id: -1, title: "", items: [])) }
        s.sections[s.sections.count - 1].items.append(item(line, index: index))
      }
    }
    s.sections.removeAll { $0.items.isEmpty }
    return s
  }

  private static func item(_ line: String, index: Int) -> Item {
    var text = line
    for bullet in ["- ", "* ", "• "] where text.hasPrefix(bullet) { text.removeFirst(bullet.count); break }
    var done: Bool?
    for (mark, value) in [("[ ]", false), ("[x]", true), ("[X]", true)] where text.hasPrefix(mark) {
      done = value
      text = String(text.dropFirst(mark.count)).trimmingCharacters(in: .whitespaces)
      break
    }
    var time: String?
    if let m = text.firstMatch(of: /^\[(\d{1,2}:\d{2}(?::\d{2})?)\]\s*/) {
      time = String(m.1)
      text = String(text[m.range.upperBound...])
    }
    var owner: String?
    if let m = text.firstMatch(of: /\s*\((Me|Others)\)\.?\s*$/) {
      owner = String(m.1)
      text = String(text[..<m.range.lowerBound])
    }
    text = text.replacingOccurrences(of: "**", with: "")
    return Item(id: index, text: text, time: time, done: done, owner: owner)
  }

  /// The file's text with the task on one line ticked or unticked.
  static func toggling(line index: Int, in markdown: String) -> String {
    var lines = markdown.components(separatedBy: "\n")
    guard lines.indices.contains(index) else { return markdown }
    if let r = lines[index].range(of: "[ ]") { lines[index].replaceSubrange(r, with: "[x]") }
    else if let r = lines[index].range(of: "[x]", options: .caseInsensitive) { lines[index].replaceSubrange(r, with: "[ ]") }
    return lines.joined(separator: "\n")
  }
}
