import Speech
import AVFoundation
import CoreAudio
import Foundation
import Combine

/// The engine: captures the microphone and system audio in parallel,
/// transcribes both on device with Apple's SpeechAnalyzer, and appends to a
/// Markdown file as it goes.
///
/// Audio only ever exists as in-memory buffers on their way to the analyzer.
/// Nothing in this file, or anywhere else in the app, opens an audio file.
///
/// Derived from Acta's `Recorder.swift` (MIT, © 2026 Jose Guzman).
/// Counts what happens to microphone audio, so "my voice is missing" can be
/// traced to a stage. Numbers only; never audio or text.
final class MicStats: @unchecked Sendable {
  private let lock = NSLock()
  private var received = 0, gated = 0, overCall = 0, failed = 0, sent = 0
  private var peak: Float = 0
  func note(rms: Float) { lock.lock(); received += 1; peak = max(peak, rms); lock.unlock() }
  func noteGated() { lock.lock(); gated += 1; lock.unlock() }
  func noteOverCall() { lock.lock(); overCall += 1; lock.unlock() }
  func noteFailed() { lock.lock(); failed += 1; lock.unlock() }
  func noteSent() { lock.lock(); sent += 1; lock.unlock() }
  func reset() { lock.lock(); received = 0; gated = 0; overCall = 0; failed = 0; sent = 0; peak = 0; lock.unlock() }
  var sentAny: Bool { lock.lock(); defer { lock.unlock() }; return sent > 0 }
  var summary: String {
    lock.lock(); defer { lock.unlock() }
    return "buffers \(received), ignored while call audible \(gated), kept while you spoke over the call \(overCall), conversion failed \(failed), sent to speech \(sent), peak level \(String(format: "%.4f", peak))"
  }
}

@MainActor
final class Transcriber: ObservableObject {

  enum State { case idle, starting, active, stopping }

  @Published private(set) var state: State = .idle
  @Published private(set) var lines: [Line] = []
  @Published private(set) var problem: String?
  @Published private(set) var startedAt: Date?
  @Published private(set) var lastFile: URL?

  /// What is being said *right now* on each channel, not yet settled. This is
  /// what makes the text flow instead of landing in blocks.
  @Published private(set) var draftMe = ""
  @Published private(set) var draftOthers = ""

  /// Signal level per channel, 0…1, for the meters. A channel that is open
  /// but silent shows up immediately instead of being discovered once the
  /// transcript is already wrong.
  @Published private(set) var level: [Line.Speaker: Float] = [:]
  /// Whether the microphone is being ignored right now because the call is
  /// audible through the loudspeakers.
  @Published private(set) var micGated = false
  private var lastSound: [Line.Speaker: Date] = [:]

  /// When on, the microphone is released and only "Others" is transcribed.
  /// Can be switched during a call.
  @Published var muteMe = false {
    didSet {
      guard muteMe != oldValue, state == .active else { return }
      if muteMe {
        stopMicrophoneEngine()
        micDeviceID = nil; micDevice = "muted"
        draftMe = ""; level[.me] = 0; micGated = false
      } else {
        startMicrophoneEngine()
      }
    }
  }

  var active: Bool { state == .active || state == .starting }
  var hasMicrophoneChannel: Bool { mic != nil }
  var hasCallChannel: Bool { system != nil }

  /// Only warns when the call channel never received anything at all. Audio
  /// stopping is normal — calls have silences.
  var callChannelSilent: Bool {
    guard state == .active, system != nil, let started = startedAt,
          Date().timeIntervalSince(started) > 20 else { return false }
    return lastSound[.others] == nil
  }

  /// The microphone is open but has delivered nothing audible. Usually the
  /// wrong device: a virtual one, or one that is muted at the hardware.
  var microphoneSilent: Bool {
    guard state == .active, mic != nil, !muteMe, Date().timeIntervalSince(micStarted) > 15 else { return false }
    return lastSound[.me] == nil
  }
  var microphoneName: String { micDevice }

  /// UID of the microphone picked in Settings; empty follows the call.
  var preferredMicrophone = "" {
    didSet {
      guard preferredMicrophone != oldValue, state == .active, mic != nil, !muteMe else { return }
      startMicrophoneEngine()
    }
  }

  var elapsed: String {
    guard let started = startedAt else { return "00:00" }
    let s = Int(Date().timeIntervalSince(started))
    return String(format: "%02d:%02d", s / 60, s % 60)
  }

  /// One source of audio and the analyzer listening to it.
  private struct Channel {
    let analyzer: SpeechAnalyzer
    let input: AsyncStream<AnalyzerInput>.Continuation
    let format: AVAudioFormat
    let results: Task<Void, Never>
  }

  private var mic: Channel?
  private var system: Channel?
  private let micInput = MicInput()
  private var outputListener: AudioObjectPropertyListenerBlock?
  private var gating = true
  private var writer: TranscriptWriter?
  private var held: [UUID: Task<Void, Never>] = [:]
  private let tap = SystemTap()
  private let gate = EchoGate()
  private let echo = EchoFilter()
  private let stats = MicStats()
  /// Ignores microphone sound below the loudness chosen in Settings.
  let loudness = LoudnessGate()
  private var micDevice = "none"
  private var micDeviceID: AudioDeviceID?
  private var micStarted = Date()
  private var follow: Timer?
  private var meDrafts = 0, meFinals = 0, meDroppedAsEcho = 0

  /// One line describing what the microphone path did during the last call.
  var micDiagnostics: String {
    "mic \(micDevice), echo handling \(gating ? "on (loudspeakers)" : "off (headphones)"); "
      + stats.summary
      + ", minimum loudness \(String(format: "%.4f", loudness.minimumRMS)), too faint \(loudness.counts.dropped)"
      + "; results: drafts \(meDrafts), final \(meFinals), dropped as echo \(meDroppedAsEcho)"
  }

  /// How long a microphone phrase waits before it counts as real. The wait
  /// lets the echo filter compare it against the call: speaker echo is
  /// sometimes transcribed on the microphone *before* the original.
  private let holdBack: UInt64 = 2_000_000_000

  private static var outputAddress = AudioObjectPropertyAddress(
    mSelector: kAudioHardwarePropertyDefaultOutputDevice,
    mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)

  // MARK: - Speech models

  static func supportedLocales() async -> [String] {
    await SpeechTranscriber.supportedLocales.map { $0.identifier(.bcp47) }.sorted()
  }

  static func installedLocales() async -> [String] {
    await SpeechTranscriber.installedLocales.map { $0.identifier(.bcp47) }
  }

  /// Asks macOS to fetch the speech model for a language. This is the one
  /// thing in the app that causes a download, the system performs it, and it
  /// only happens when the user presses the button for it.
  static func installModel(_ id: String) async throws {
    let t = SpeechTranscriber(locale: Locale(identifier: id), preset: .progressiveTranscription)
    if let request = try await AssetInventory.assetInstallationRequest(supporting: [t]) {
      try await request.downloadAndInstall()
    }
  }

  // MARK: - Start

  func start(locale: String, folder: URL) async {
    guard state == .idle else { return }
    state = .starting
    problem = nil
    lines = []
    draftMe = ""; draftOthers = ""
    lastFile = nil
    level = [:]; lastSound = [:]; micGated = false
    stats.reset(); micDevice = "none"; micDeviceID = nil; meDrafts = 0; meFinals = 0; meDroppedAsEcho = 0
    await echo.clear()
    // The gate already keeps the loudspeakers out of the microphone. With it
    // in place only a literal repeat of the call counts as echo: the looser
    // word-overlap test also matches ordinary conversation, where both sides
    // use the same words, and silently drops what the user said.
    await echo.setBackstopOnly(true)
    gate.reset()
    loudness.reset()

    guard await Transcriber.installedLocales().contains(locale) else {
      problem = "The \(locale) speech model is not installed. Download it in Settings."
      state = .idle
      return
    }

    // The speech framework wants a language's model reserved for the app
    // before a module uses it; skipping this is logged as a future error.
    // Reserving an installed model is a local operation.
    if !(await AssetInventory.reservedLocales).contains(where: { $0.identifier(.bcp47) == locale }) {
      _ = try? await AssetInventory.reserve(locale: Locale(identifier: locale))
    }

    let now = Date()
    startedAt = now
    writer = TranscriptWriter(folder: folder, startedAt: now)

    // Through headphones the call never reaches the microphone, so muting the
    // microphone while the call talks would only throw away the user's words.
    gating = Audio.currentOutput()?.isLoudspeaker ?? true

    await openMicrophoneChannel(locale)
    await openSystemChannel(locale)

    // The call app can open one microphone and settle on another a moment
    // later, or change it mid-call. If ours has gone quiet while a different
    // input device is in use, move to that one.
    follow = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
      Task { @MainActor in self?.followCallMicrophone() }
    }

    guard mic != nil || system != nil else {
      follow?.invalidate(); follow = nil
      writer = nil; startedAt = nil
      state = .idle
      return
    }
    state = .active
  }

  private func makeChannel(_ speaker: Line.Speaker, locale: String) async -> Channel? {
    let transcriber = SpeechTranscriber(locale: Locale(identifier: locale),
                                        preset: .progressiveTranscription)
    let analyzer = SpeechAnalyzer(modules: [transcriber])
    guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
      problem = "No compatible audio format for \(speaker.rawValue)."
      return nil
    }
    let (stream, input) = AsyncStream<AnalyzerInput>.makeStream()
    let results = consumeResults(speaker, transcriber)
    do {
      try await analyzer.start(inputSequence: stream)
    } catch {
      results.cancel()
      problem = "\(speaker.rawValue): transcription did not start: \(error.localizedDescription)"
      return nil
    }
    return Channel(analyzer: analyzer, input: input, format: format, results: results)
  }

  private func openMicrophoneChannel(_ locale: String) async {
    guard let channel = await makeChannel(.me, locale: locale) else { return }
    mic = channel
    startMicrophoneEngine()
  }

  /// Also called again when the microphone has to change mid-call: the device
  /// switched sample rate, went quiet while another one is in use, or the
  /// output moved between loudspeakers and headphones.
  /// Hands levels from the audio threads to the main actor.
  private var meter: @Sendable (Line.Speaker, Float) -> Void {
    { [weak self] speaker, rms in
      Task { @MainActor in self?.record(level: rms, for: speaker) }
    }
  }

  private func record(level rms: Float, for speaker: Line.Speaker) {
    guard state == .active || state == .starting else { return }
    // The system tap runs much quieter than the microphone, so the meters
    // would not be comparable on a single scale.
    level[speaker] = min(1, rms * (speaker == .others ? 90 : 12))
    if rms > (speaker == .others ? 0.0004 : 0.004) { lastSound[speaker] = Date() }
    if speaker == .others { micGated = gating && gate.callIsTalking }
  }

  private func startMicrophoneEngine() {
    stopMicrophoneEngine()
    guard let channel = mic else { return }
    guard !muteMe else { micDeviceID = nil; micDevice = "muted"; return }
    guard let chosen = Audio.microphone(current: micDeviceID, preferred: preferredMicrophone) else { problem = "No microphone found."; return }

    // The chosen device first; if it refuses, any other input is better than
    // no microphone at all.
    var failures: [String] = []
    let others = ([Audio.defaultInput()].compactMap { $0 } + Audio.inputs())
      .filter { !$0.isOurs && $0.id != chosen.id }
    var tried = Set<AudioDeviceID>()
    for device in [chosen] + others where tried.insert(device.id).inserted {
      do {
        let handler = try Transcriber.microphoneHandler(
          sampleRate: Audio.inputSampleRate(device.id), target: channel.format,
          input: channel.input, gate: gate, gating: gating, loudness: loudness, meter: meter, stats: stats)
        try micInput.start(device: device.id, onVoice: handler) { [weak self] in
          Task { @MainActor in
            guard let self, self.state == .active else { return }
            self.startMicrophoneEngine()
          }
        }
        micDeviceID = device.id
        micDevice = "\"\(device.name)\""
        micStarted = Date()
        lastSound[.me] = nil
        if !failures.isEmpty, problem?.hasPrefix("Microphone") == true { problem = nil }
        return
      } catch {
        failures.append("\(device.name): \(error.localizedDescription)")
      }
    }
    micDeviceID = nil
    micDevice = "none"
    problem = "Microphone did not start. " + failures.joined(separator: "; ")
  }

  private func followCallMicrophone() {
    guard state == .active, mic != nil, !muteMe else { return }
    guard micDeviceID != nil else { startMicrophoneEngine(); return }   // nothing open yet: keep trying
    let quiet = lastSound[.me].map { Date().timeIntervalSince($0) > 6 }
      ?? (Date().timeIntervalSince(micStarted) > 6)
    guard quiet, let better = Audio.microphone(current: micDeviceID, preferred: preferredMicrophone),
          better.id != micDeviceID else { return }
    startMicrophoneEngine()
  }

  private func stopMicrophoneEngine() {
    micInput.stop()
  }

  private struct CaptureError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
  }

  /// Built off the main actor on purpose: the block runs on an audio thread
  /// and must not be mistaken for main-actor code.
  private nonisolated static func microphoneHandler(
    sampleRate: Double, target: AVAudioFormat,
    input: AsyncStream<AnalyzerInput>.Continuation, gate: EchoGate, gating: Bool,
    loudness: LoudnessGate,
    meter: @escaping @Sendable (Line.Speaker, Float) -> Void, stats: MicStats
  ) throws -> (AVAudioPCMBuffer) -> Void {
    guard sampleRate > 0,
          let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate,
                                   channels: 1, interleaved: false),
          let converter = AVAudioConverter(from: mono, to: target)
    else { throw CaptureError("could not convert the input format") }

    return { voice in
      let level = rms(voice)
      meter(.me, level)
      stats.note(rms: level)

      // On loudspeakers the call is in this signal too. Rather than transcribe
      // it twice and sort it out afterwards, the microphone is simply not
      // listened to while the call is audible.
      if gating {
        switch gate.decide(micLevel: level) {
        case .ignore: stats.noteGated(); return
        case .listenOverCall: stats.noteOverCall()
        case .listen: break
        }
      }
      guard let converted = convert(voice, to: target, with: converter) else { stats.noteFailed(); return }
      // Sound fainter than the chosen minimum is somebody else's: another
      // room, a television. It never reaches the recogniser.
      for buffer in loudness.admit(converted, level: level) {
        input.yield(AnalyzerInput(buffer: buffer))
        stats.noteSent()
      }
    }
  }

  /// Everything playing on the Mac, tapped without touching the output. It
  /// does not matter whether the audio was already playing when this starts.
  private func openSystemChannel(_ locale: String) async {
    guard let channel = await makeChannel(.others, locale: locale) else { return }
    guard startSystemTap(channel) else {
      channel.input.finish()
      channel.results.cancel()
      await channel.analyzer.cancelAndFinishNow()
      problem = "Could not capture system audio. Allow Local Live Transcription under System Settings › "
        + "Privacy & Security › Screen & System Audio Recording › System Audio Recording Only."
      return
    }
    system = channel

    // The tap follows the output device it was created on. When the output
    // changes mid-call, rebuild it so "Others" keeps arriving.
    let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
      Task { @MainActor in
        guard let self, self.state == .active, let channel = self.system else { return }
        self.gating = Audio.currentOutput()?.isLoudspeaker ?? true
        self.tap.stop()
        _ = self.startSystemTap(channel)
        self.startMicrophoneEngine()
      }
    }
    outputListener = block
    AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject),
                                        &Transcriber.outputAddress, .main, block)
  }

  private func startSystemTap(_ channel: Channel) -> Bool {
    tap.start(Transcriber.systemHandler(target: channel.format, input: channel.input, gate: gate,
                                        meter: meter))
  }

  private nonisolated static func systemHandler(
    target: AVAudioFormat, input: AsyncStream<AnalyzerInput>.Continuation, gate: EchoGate,
    meter: @escaping @Sendable (Line.Speaker, Float) -> Void
  ) -> (AVAudioPCMBuffer) -> Void {
    var converter: AVAudioConverter?
    return { buffer in
      let level = rms(buffer)
      meter(.others, level)
      gate.noteCallLevel(level)
      if converter?.inputFormat != buffer.format {
        converter = AVAudioConverter(from: buffer.format, to: target)
      }
      guard let converter, let converted = convert(buffer, to: target, with: converter) else { return }
      input.yield(AnalyzerInput(buffer: converted))
    }
  }

  nonisolated static func convert(_ buffer: AVAudioPCMBuffer, to target: AVAudioFormat,
                                          with converter: AVAudioConverter) -> AVAudioPCMBuffer? {
    let ratio = target.sampleRate / buffer.format.sampleRate
    guard let out = AVAudioPCMBuffer(pcmFormat: target,
            frameCapacity: AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 1024) else { return nil }
    var error: NSError?
    var delivered = false
    converter.convert(to: out, error: &error) { _, status in
      if delivered { status.pointee = .noDataNow; return nil }
      delivered = true; status.pointee = .haveData; return buffer
    }
    return (error == nil && out.frameLength > 0) ? out : nil
  }

  nonisolated static func rms(_ buffer: AVAudioPCMBuffer) -> Float {
    guard let channel = buffer.floatChannelData?[0] else { return 0 }
    var sum: Float = 0
    let n = Int(buffer.frameLength)
    for i in 0..<n { sum += channel[i] * channel[i] }
    return n > 0 ? (sum / Float(n)).squareRoot() : 0
  }

  // MARK: - Results

  /// Consume one channel's results: drafts show up as they come, settled text
  /// is committed — and on the microphone, checked against the echo first.
  private func consumeResults(_ speaker: Line.Speaker, _ transcriber: SpeechTranscriber) -> Task<Void, Never> {
    Task { [weak self] in
      do {
        for try await result in transcriber.results {
          guard let self else { return }
          let text = String(result.text.characters)
          if speaker == .me { if result.isFinal { self.meFinals += 1 } else { self.meDrafts += 1 } }
          guard result.isFinal else { await self.showDraft(speaker, text); continue }
          await self.showDraft(speaker, "")
          if speaker == .others {
            await self.echo.record(fromSystem: text)
            self.append(speaker, text)
          } else {
            self.hold(text)
          }
        }
      } catch is CancellationError {
      } catch {
        self?.problem = "\(speaker.rawValue): \(error.localizedDescription)"
      }
    }
  }

  private func hold(_ text: String) {
    let spoken = Date()
    // Through headphones there is no echo to wait for.
    guard gating else { append(.me, text, at: spoken); return }
    let id = UUID()
    held[id] = Task { [weak self] in
      guard let self else { return }
      try? await Task.sleep(nanoseconds: self.holdBack)
      if await self.echo.isEcho(text) { self.meDroppedAsEcho += 1 }
      else { self.append(.me, text, at: spoken) }
      self.held[id] = nil
    }
  }

  private func showDraft(_ speaker: Line.Speaker, _ text: String) async {
    if speaker == .others { draftOthers = text; return }
    // Speaker echo comes in here too: if it is already on the call's side,
    // there is no reason to show it on the user's.
    if gating, !text.isEmpty, await echo.isEcho(text) { draftMe = ""; return }
    draftMe = text
  }

  private func append(_ speaker: Line.Speaker, _ text: String, at time: Date = Date()) {
    let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !t.isEmpty else { return }
    let line = Line(speaker: speaker, time: time, text: t)
    lines.append(line)
    writer?.append(line)
    if let failure = writer?.failure { problem = failure }
    lastFile = writer?.fileURL
  }

  // MARK: - Stop

  func stop() async {
    guard state == .active else { return }
    state = .stopping
    follow?.invalidate(); follow = nil

    if let block = outputListener {
      AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject),
                                             &Transcriber.outputAddress, .main, block)
      outputListener = nil
    }
    tap.stop()
    stopMicrophoneEngine()

    // Ending the input does not by itself end the analysis; the analyzer has
    // to be told to finalize, or the last words never become final.
    // An analyzer that was never given audio — the microphone muted for the
    // whole call — has nothing to finalize and would only wait for it.
    if let m = mic, !stats.sentAny {
      mic = nil
      m.input.finish()
      await m.analyzer.cancelAndFinishNow()
      m.results.cancel()
    }
    let channels = [mic, system].compactMap { $0 }
    mic = nil; system = nil
    for c in channels { c.input.finish() }
    for c in channels { await Transcriber.finish(c) }
    for task in held.values { await task.value }
    held.removeAll()

    writer?.close()
    lastFile = writer?.fileURL
    writer = nil
    draftMe = ""; draftOthers = ""
    level = [:]; micGated = false
    startedAt = nil
    state = .idle
  }

  /// Finalizes what is left, but never lets a stuck analyzer keep the app in
  /// "stopping" forever.
  private static func finish(_ channel: Channel) async {
    let watchdog = Task {
      try? await Task.sleep(nanoseconds: 8_000_000_000)
      if !Task.isCancelled {
        await channel.analyzer.cancelAndFinishNow()
        channel.results.cancel()
      }
    }
    try? await channel.analyzer.finalizeAndFinishThroughEndOfInput()
    await channel.results.value
    watchdog.cancel()
  }
}
