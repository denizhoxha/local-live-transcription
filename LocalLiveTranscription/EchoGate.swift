import Foundation

/// Keeps the speakers out of the microphone track by muting it while the call
/// is audible.
///
/// This is the approach the open source meeting recorders actually ship
/// (`AudioMixer.suppressEcho` in meeting-transcriber): crude, but it runs live,
/// needs no model, and — decisively — does not touch the audio anyone is
/// listening to.
///
/// The alternative considered and rejected was Apple's voice processing
/// (`setVoiceProcessingEnabled`). It cancels the echo properly — measured at
/// 97.6% less microphone energy — but it assumes it is running a call and ducks
/// everything else so the local speaker is heard over it. The ducking level can
/// be lowered, not turned off: the API's own floor is named `min`, not `none`.
/// Quieting the meeting the user is trying to hear is a worse failure than a
/// crude filter, which is presumably why none of the projects that solved this
/// use it.
///
/// The cost those projects carry: while the call is talking, the microphone is
/// muted — so a sentence spoken *over* someone else is lost rather than
/// doubled. This fork softens that with the double-talk detection below: when
/// the microphone is clearly louder than echo alone would be, it is let through. Real echo cancellation with an aligned
/// reference signal is what removes that trade-off, and it is a model and an
/// alignment step away.
final class EchoGate: @unchecked Sendable {
  private let lock = NSLock()
  private var lastLoud = Date.distantPast
  private var floorLevel: Float = 0
  private(set) var lastLevel: Float = 0

  /// How long the microphone stays muted after the call goes quiet. Speaker
  /// echo arrives late and rings out, so the gate cannot close on the instant.
  private let hangover: TimeInterval = 0.35

  /// A fixed threshold was the first attempt and it never fired once: the
  /// process tap delivers far quieter samples than a microphone does, so a
  /// number picked to sound reasonable (0.012) sat above everything the channel
  /// ever produced. The level that matters is relative to the channel's own
  /// silence, so the floor is learned instead of assumed.
  private let riseOverFloor: Float = 3.5
  private let absoluteFloor: Float = 0.00015

  // MARK: Double-talk
  //
  // Muting the microphone whenever the call is audible loses everything the
  // user says over someone else. But the user's own voice is not hard to tell
  // from speaker echo: echo is the call's level times how strongly this
  // room's speakers couple into the microphone, and a voice at the laptop is
  // well above that. So the coupling is learned while the call talks, and
  // when the microphone is clearly louder than the echo alone would be, the
  // user is speaking and the microphone is let through.

  /// The call's recent loudness: follows peaks at once, decays over a few
  /// hundred milliseconds, because echo arrives late and rings out.
  private var envelope: Float = 0
  /// Recent microphone-to-call ratios, sampled only while the call talks.
  private var ratios: [Float] = []
  private var ratioIndex = 0
  private var sinceEstimate = 0
  /// How much of the call's level reaches the microphone. Nil until learned.
  private var coupling: Float?
  private var userSpeakingUntil = Date.distantPast

  private let ratioMemory = 1500        // about 15 s of call audio
  private let ratiosNeeded = 150
  /// Most frames while the call talks are echo only, so a high-but-not-top
  /// percentile of the ratio is the echo, not the user.
  private let couplingPercentile = 0.75
  /// How far above the expected echo the microphone must be to count as the user.
  private let voiceOverEcho: Float = 3
  private let voiceFloor: Float = 0.004
  /// Keep listening this long after the last sign of the user's voice, so
  /// words are not chopped between syllables.
  private let voiceHangover: TimeInterval = 0.6

  enum Decision { case listen, listenOverCall, ignore }

  /// What to do with a microphone buffer of this level.
  func decide(micLevel: Float) -> Decision {
    lock.lock(); defer { lock.unlock() }
    let now = Date()
    guard now.timeIntervalSince(lastLoud) < hangover else { return .listen }

    if envelope > absoluteFloor {
      let r = micLevel / envelope
      if ratios.count < ratioMemory { ratios.append(r) }
      else { ratios[ratioIndex] = r; ratioIndex = (ratioIndex + 1) % ratioMemory }
      sinceEstimate += 1
      if ratios.count >= ratiosNeeded, sinceEstimate >= 50 {
        sinceEstimate = 0
        let sorted = ratios.sorted()
        coupling = sorted[min(sorted.count - 1, Int(Double(sorted.count) * couplingPercentile))]
      }
    }

    // Until the room has been measured, behave as before: the call wins.
    guard let coupling else { return .ignore }
    if micLevel > max(voiceFloor, coupling * envelope * voiceOverEcho) {
      userSpeakingUntil = now.addingTimeInterval(voiceHangover)
    }
    return now < userSpeakingUntil ? .listenOverCall : .ignore
  }

  func noteCallLevel(_ rms: Float) {
    lock.lock(); defer { lock.unlock() }
    lastLevel = rms
    envelope = max(rms, envelope * 0.97)

    // The floor drifts down fast and up slowly, so it settles on the quiet
    // moments rather than following the speech it is meant to be measured
    // against.
    if floorLevel == 0 { floorLevel = rms }
    else if rms < floorLevel { floorLevel += (rms - floorLevel) * 0.25 }
    else { floorLevel += (rms - floorLevel) * 0.002 }

    let threshold = max(absoluteFloor, floorLevel * riseOverFloor)
    if rms > threshold { lastLoud = Date() }
  }

  /// For the interface, so a gate that never closes is visible rather than
  /// inferred from the transcript.
  var diagnostics: (level: Float, floor: Float, open: Bool) {
    lock.lock(); defer { lock.unlock() }
    return (lastLevel, floorLevel, Date().timeIntervalSince(lastLoud) >= hangover)
  }

  /// True while the call is audible, or was until a moment ago.
  var callIsTalking: Bool {
    lock.lock(); defer { lock.unlock() }
    return Date().timeIntervalSince(lastLoud) < hangover
  }

  func reset() {
    lock.lock(); defer { lock.unlock() }
    lastLoud = .distantPast; floorLevel = 0; lastLevel = 0
    envelope = 0; ratios = []; ratioIndex = 0; sinceEstimate = 0
    coupling = nil; userSpeakingUntil = .distantPast
  }
}
