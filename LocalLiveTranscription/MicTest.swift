import Speech
import AVFoundation
import Foundation

/// "Is my microphone working?" — opens one input device the same way a call
/// does, shows its level and what the recogniser hears, then lets go.
/// Nothing is written anywhere.
@MainActor
final class MicTest: ObservableObject {

  @Published private(set) var running = false
  @Published private(set) var level: Float = 0
  @Published private(set) var heard = ""
  @Published private(set) var verdict: String?
  @Published private(set) var passed = false

  private let input = MicInput()
  private var analyzer: SpeechAnalyzer?
  private var feed: AsyncStream<AnalyzerInput>.Continuation?
  private var results: Task<Void, Never>?
  private var timeout: Task<Void, Never>?
  private var settled = ""
  private var peak: Float = 0
  private var name = ""

  /// The same gate a call uses, so the test shows what the slider does.
  let loudness = LoudnessGate()

  func start(device: Audio.Device, locale: String) async {
    guard !running else { return }
    running = true
    heard = ""; settled = ""; verdict = nil; passed = false; level = 0; peak = 0
    name = device.name
    loudness.reset()

    guard await Transcriber.installedLocales().contains(locale) else {
      return fail("The \(locale) speech model is not installed. Download it above.")
    }
    if !(await AssetInventory.reservedLocales).contains(where: { $0.identifier(.bcp47) == locale }) {
      _ = try? await AssetInventory.reserve(locale: Locale(identifier: locale))
    }
    let transcriber = SpeechTranscriber(locale: Locale(identifier: locale), preset: .progressiveTranscription)
    let analyzer = SpeechAnalyzer(modules: [transcriber])
    guard let target = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
      return fail("No compatible audio format for speech recognition.")
    }
    let (stream, feed) = AsyncStream<AnalyzerInput>.makeStream()

    results = Task { [weak self] in
      do {
        for try await result in transcriber.results {
          guard let self else { return }
          let text = String(result.text.characters)
          if result.isFinal { self.settled += text; self.heard = self.settled }
          else { self.heard = self.settled + text }
        }
      } catch {}
    }

    do {
      try await analyzer.start(inputSequence: stream)
      let handler = try MicTest.handler(sampleRate: Audio.inputSampleRate(device.id), target: target, feed: feed, loudness: loudness) {
        [weak self] rms in Task { @MainActor in self?.note(rms) }
      }
      try input.start(device: device.id, onVoice: handler, onFormatChange: {})
    } catch {
      feed.finish()
      results?.cancel(); results = nil
      await analyzer.cancelAndFinishNow()
      return fail("\(device.name) did not start: \(error.localizedDescription)")
    }
    self.analyzer = analyzer
    self.feed = feed

    timeout = Task { [weak self] in
      try? await Task.sleep(nanoseconds: 15_000_000_000)
      if !Task.isCancelled { await self?.stop() }
    }
  }

  private nonisolated static func handler(
    sampleRate: Double, target: AVAudioFormat, feed: AsyncStream<AnalyzerInput>.Continuation,
    loudness: LoudnessGate,
    level: @escaping @Sendable (Float) -> Void
  ) throws -> (AVAudioPCMBuffer) -> Void {
    guard sampleRate > 0,
          let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate,
                                   channels: 1, interleaved: false),
          let converter = AVAudioConverter(from: mono, to: target)
    else { throw MicInput.Failure("could not convert the input format") }
    return { voice in
      let rms = Transcriber.rms(voice)
      level(rms)
      if let converted = Transcriber.convert(voice, to: target, with: converter) {
        for buffer in loudness.admit(converted, level: rms) { feed.yield(AnalyzerInput(buffer: buffer)) }
      }
    }
  }

  private func note(_ rms: Float) {
    guard running else { return }
    peak = max(peak, rms)
    level = min(1, rms * 12)
  }

  private func fail(_ message: String) {
    verdict = message
    passed = false
    running = false
  }

  func stop() async {
    guard running, let analyzer else { return }
    self.analyzer = nil
    timeout?.cancel(); timeout = nil
    input.stop()
    feed?.finish(); feed = nil
    try? await analyzer.finalizeAndFinishThroughEndOfInput()
    await results?.value
    results = nil
    level = 0
    running = false

    let said = heard.trimmingCharacters(in: .whitespacesAndNewlines)
    if peak < 0.0005 {
      passed = false
      verdict = "No sound at all from \(name). It is muted, switched off, or not a real microphone."
    } else if loudness.counts.passed == 0 {
      passed = false
      verdict = "\(name) is picking up sound, but all of it was quieter than the minimum loudness, so it was ignored. Lower the slider or speak closer."
    } else if said.isEmpty {
      passed = false
      verdict = "\(name) is picking up sound, but no speech was recognised. Speak closer, or check the language."
    } else {
      passed = true
      verdict = "\(name) works."
    }
  }
}
