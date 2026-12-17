import SwiftUI

/// The live transcript: settled lines, then whatever is being said right now.
struct TranscriptView: View {
  @ObservedObject var transcriber: Transcriber
  private let bottom = "bottom"

  var body: some View {
    ScrollViewReader { proxy in
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 10) {
          if transcriber.lines.isEmpty, transcriber.draftMe.isEmpty, transcriber.draftOthers.isEmpty {
            Text(transcriber.active
                 ? "Listening…"
                 : "Transcription starts by itself when an app uses the microphone.")
              .foregroundStyle(.secondary)
          }
          ForEach(transcriber.lines) { line in
            row(line.speaker, line.text, time: line.shortTime, draft: false)
          }
          if !transcriber.draftOthers.isEmpty { row(.others, transcriber.draftOthers, time: nil, draft: true) }
          if !transcriber.draftMe.isEmpty { row(.me, transcriber.draftMe, time: nil, draft: true) }
          Color.clear.frame(height: 1).id(bottom)
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .onChange(of: transcriber.lines.count) { proxy.scrollTo(bottom) }
      .onChange(of: transcriber.draftMe) { proxy.scrollTo(bottom) }
      .onChange(of: transcriber.draftOthers) { proxy.scrollTo(bottom) }
    }
    .safeAreaInset(edge: .bottom) {
      if let problem = transcriber.problem {
        Text(problem)
          .font(.callout)
          .foregroundStyle(.red)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(10)
          .background(.bar)
      }
    }
  }

  private func row(_ speaker: Line.Speaker, _ text: String, time: String?, draft: Bool) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      HStack(spacing: 6) {
        Text(speaker.rawValue).font(.caption.bold())
          .foregroundStyle(speaker == .me ? Color.accentColor : Color.secondary)
        if let time { Text(time).font(.caption).foregroundStyle(.tertiary) }
      }
      Text(text)
        .foregroundStyle(draft ? .secondary : .primary)
        .textSelection(.enabled)
    }
  }
}
