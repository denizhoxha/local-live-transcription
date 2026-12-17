import AVFoundation

/// Keeps faint sound on the microphone away from the recogniser: a voice in
/// another room, a television next door. Sound counts as "yours" once it
/// reaches the minimum loudness. A short stretch before that moment is kept
/// back and sent along, so a word's soft beginning is not lost, and the gate
/// stays open a little after, so its soft ending and the gaps between words
/// are not lost either.
///
/// Time is counted in audio, not on the clock. Used from an audio thread and
/// set from the main thread, hence the lock.
final class LoudnessGate: @unchecked Sendable {
  /// What a level meter shows for a given RMS; the slider uses the same scale.
  static let meterScale: Float = 12
  /// Seconds the gate stays open after the last loud-enough buffer.
  static let hang = 0.7
  /// Seconds of audio held back while closed and sent when it opens.
  static let preroll = 0.35

  private let lock = NSLock()
  private var threshold: Float = 0          // RMS; 0 switches the gate off
  private var open = 0.0                    // seconds left open
  private var held: [AVAudioPCMBuffer] = []
  private var heldSeconds = 0.0
  private var dropped = 0, passed = 0

  /// `meter` is a position on the level meter, 0…1. Zero switches it off.
  func setMinimum(meter: Double) {
    lock.lock(); threshold = Float(max(0, meter)) / LoudnessGate.meterScale; lock.unlock()
  }

  func reset() {
    lock.lock(); open = 0; held = []; heldSeconds = 0; dropped = 0; passed = 0; lock.unlock()
  }

  /// Buffers ignored for good, and buffers let through, since `reset()`.
  var counts: (dropped: Int, passed: Int) { lock.lock(); defer { lock.unlock() }; return (dropped, passed) }
  var minimumRMS: Float { lock.lock(); defer { lock.unlock() }; return threshold }

  /// Takes one buffer and the level it was measured at; returns what should
  /// go to the recogniser now, in order. Empty while the sound is too faint.
  func admit(_ buffer: AVAudioPCMBuffer, level: Float) -> [AVAudioPCMBuffer] {
    lock.lock(); defer { lock.unlock() }
    guard threshold > 0 else { passed += 1; return [buffer] }
    let seconds = Double(buffer.frameLength) / max(1, buffer.format.sampleRate)

    if level >= threshold {
      open = LoudnessGate.hang
      let out = held + [buffer]
      held = []; heldSeconds = 0
      passed += out.count
      return out
    }
    if open > 0 {
      open -= seconds
      passed += 1
      return [buffer]
    }
    held.append(buffer); heldSeconds += seconds
    while heldSeconds > LoudnessGate.preroll, let first = held.first {
      heldSeconds -= Double(first.frameLength) / max(1, first.format.sampleRate)
      held.removeFirst()
      dropped += 1
    }
    return []
  }
}
