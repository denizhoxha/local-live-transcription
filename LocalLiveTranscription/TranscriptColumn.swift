import SwiftUI

/// Consecutive lines from one speaker, read as one paragraph.
struct Turn: Identifiable, Equatable {
  let id: UUID              // the first line's id, so a turn keeps its identity as it grows
  let speaker: Line.Speaker
  let time: Date?
  var text: String          // settled words
  var draft: String = ""    // words still being recognised
  var lineIDs: [UUID] = []

  /// Lines from the same speaker that follow each other within this many
  /// seconds are one paragraph; a longer pause starts a new one.
  static let pause: TimeInterval = 45

  static func group(_ lines: [Line], draftMe: String = "", draftOthers: String = "") -> [Turn] {
    var turns: [Turn] = []
    var last: Date?
    for line in lines {
      if var t = turns.last, t.speaker == line.speaker, let l = last, line.time.timeIntervalSince(l) < pause {
        t.text += " " + line.text
        t.lineIDs.append(line.id)
        turns[turns.count - 1] = t
      } else {
        turns.append(Turn(id: line.id, speaker: line.speaker, time: line.time, text: line.text, lineIDs: [line.id]))
      }
      last = line.time
    }
    // What is being said right now joins the speaker's paragraph when they
    // were the last to speak, and otherwise starts a grey one of its own.
    var drafts: [(Line.Speaker, String, UUID)] = []
    if !draftOthers.isEmpty { drafts.append((.others, draftOthers, Turn.othersDraft)) }
    if !draftMe.isEmpty { drafts.append((.me, draftMe, Turn.meDraft)) }
    if let i = drafts.firstIndex(where: { $0.0 == turns.last?.speaker }) {
      turns[turns.count - 1].draft = drafts[i].1
      drafts.remove(at: i)
    }
    for d in drafts { turns.append(Turn(id: d.2, speaker: d.0, time: nil, text: "", draft: d.1)) }
    return turns
  }

  private static let meDraft = UUID()
  private static let othersDraft = UUID()

  var shortTime: String? { time.map { Turn.clock.string(from: $0) } }
  private static let clock: DateFormatter = {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "HH:mm"
    return f
  }()

  func matches(_ query: String) -> Bool {
    !query.isEmpty && text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
  }
}

/// One paragraph: who and when in the margin, the words beside it. "Me" has
/// an accent bar, so the two sides differ by more than a label.
struct TurnRow: View {
  let turn: Turn
  var query = ""
  var current = false

  private var isMe: Bool { turn.speaker == .me }

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 14) {
      VStack(alignment: .leading, spacing: 1) {
        Text(turn.speaker.rawValue)
          .font(.caption.weight(.semibold))
          .foregroundStyle(isMe ? Color.accentColor : Color.secondary)
        if let t = turn.shortTime {
          Text(t).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(.tertiary)
        }
      }
      .frame(width: 52, alignment: .leading)

      words
        .font(.body)
        .lineSpacing(3)
        .textSelection(.enabled)
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: 680, alignment: .leading)
        .padding(.leading, 11)
        .overlay(alignment: .leading) {
          Rectangle().fill(isMe ? Color.accentColor.opacity(0.45) : .clear).frame(width: 2.5)
        }
      Spacer(minLength: 0)
    }
    .padding(.vertical, 2).padding(.horizontal, 6)
    .background(current ? Color.yellow.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 6))
  }

  private var words: Text {
    let settled = Text(TurnRow.highlight(turn.text, query))
    guard !turn.draft.isEmpty else { return settled }
    let draft = Text((turn.text.isEmpty ? "" : " ") + turn.draft + " …").foregroundStyle(.tertiary)
    return Text("\(settled)\(draft)")
  }

  static func highlight(_ text: String, _ query: String) -> AttributedString {
    var out = AttributedString(text)
    guard !query.isEmpty else { return out }
    var from = text.startIndex
    while let r = text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive], range: from..<text.endIndex) {
      if let lo = AttributedString.Index(r.lowerBound, within: out), let hi = AttributedString.Index(r.upperBound, within: out) {
        out[lo..<hi].backgroundColor = .yellow.opacity(0.55)
        out[lo..<hi].foregroundColor = .black
      }
      from = r.upperBound
    }
    return out
  }
}

/// Where a scroll view is, reduced to what following needs.
private struct ScrollSpot: Equatable {
  var offset: CGFloat
  var visible: CGFloat
  var content: CGFloat
  var fromEnd: CGFloat { content - offset - visible }
}

/// The transcript as one reading column, live or stored, with find. A live
/// transcript follows the newest words until the reader scrolls up.
struct TranscriptColumn: View {
  let turns: [Turn]
  var live = false
  @Binding var finding: Bool
  /// Set to a line's id to bring that line into view.
  @Binding var jump: UUID?

  @State private var query = ""
  @State private var hit = 0
  @State private var following = true
  @FocusState private var findFocused: Bool

  private var hits: [UUID] { turns.filter { $0.matches(query) }.map(\.id) }

  var body: some View {
    VStack(spacing: 0) {
      if finding { findBar; Divider() }
      ScrollViewReader { scroll in
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 12) {
            ForEach(turns) { turn in
              TurnRow(turn: turn, query: finding ? query : "",
                      current: finding && hits.indices.contains(hit) && hits[hit] == turn.id)
                .id(turn.id)
            }
            Color.clear.frame(height: 1).id("end")
          }
          .padding(.horizontal, 16).padding(.vertical, 14)
        }
        .onScrollGeometryChange(for: ScrollSpot.self) { g in
          ScrollSpot(offset: g.contentOffset.y, visible: g.containerSize.height, content: g.contentSize.height)
        } action: { old, new in
          // New words make the content longer without moving the reader;
          // only a move says whether they are still at the end.
          if new.offset != old.offset || new.visible != old.visible { following = new.fromEnd < 60 }
        }
        .onChange(of: turns) { if live, following { scroll.scrollTo("end", anchor: .bottom) } }
        .onChange(of: hit) { show(scroll) }
        .onChange(of: query) { hit = 0; show(scroll) }
        .onChange(of: jump) { _, id in
          guard let id, let turn = turns.first(where: { $0.lineIDs.contains(id) }) else { return }
          withAnimation { scroll.scrollTo(turn.id, anchor: .top) }
          jump = nil
        }
        .onAppear { if live { scroll.scrollTo("end", anchor: .bottom) } }
        .overlay(alignment: .bottom) {
          if live, !following {
            Button {
              scroll.scrollTo("end", anchor: .bottom)
              following = true
            } label: {
              Label("Jump to latest", systemImage: "arrow.down").font(.caption.weight(.medium))
            }
            .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.small)
            .tint(.primary.opacity(0.8))
            .padding(.bottom, 12)
            .help("Go back to the newest words and follow them again")
          }
        }
      }
    }
    .onChange(of: finding) { _, on in
      if on { findFocused = true } else { query = "" }
    }
  }

  private func show(_ scroll: ScrollViewProxy) {
    guard hits.indices.contains(hit) else { return }
    scroll.scrollTo(hits[hit], anchor: .center)
  }

  private var findBar: some View {
    HStack(spacing: 8) {
      Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
      TextField("Find in transcript", text: $query)
        .textFieldStyle(.plain)
        .focused($findFocused)
        .onSubmit { step(1) }
      if !query.isEmpty {
        Text(hits.isEmpty ? "Not found" : "\(hit + 1) of \(hits.count)")
          .font(.caption).foregroundStyle(.secondary).monospacedDigit()
      }
      Button { step(-1) } label: { Label("Previous", systemImage: "chevron.up").labelStyle(.iconOnly) }
        .buttonStyle(.borderless).disabled(hits.count < 2).help("Previous match")
      Button { step(1) } label: { Label("Next", systemImage: "chevron.down").labelStyle(.iconOnly) }
        .buttonStyle(.borderless).disabled(hits.count < 2).help("Next match (Return)")
      Button { finding = false } label: { Label("Close", systemImage: "xmark").labelStyle(.iconOnly) }
        .buttonStyle(.borderless).help("Close find (Esc)")
        .keyboardShortcut(.cancelAction)
    }
    .padding(.horizontal, 14).padding(.vertical, 7)
    .background(.bar)
  }

  private func step(_ by: Int) {
    guard !hits.isEmpty else { return }
    hit = (hit + by + hits.count) % hits.count
  }
}
