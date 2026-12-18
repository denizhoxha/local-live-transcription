import CoreAudio
import AVFoundation
import Foundation

/// Captures one specific input device, straight from CoreAudio.
///
/// The first version went through `AVAudioEngine` and told its input unit
/// which device to use. That call is refused on some Macs ("could not select
/// the device"), and when it fails there is no microphone at all. An IOProc on
/// the device itself has no such step: it is the same mechanism the system
/// audio tap uses, and it works for any device the call app can open.
///
/// Hands over one channel as mono Float32: the one that carries the voice.
/// Most microphones have a single channel, but some headsets and audio
/// interfaces put the voice on the second channel, or in a second stream, and
/// leave the first one silent. Nothing is stored.
final class MicInput {

  /// Which channel is being listened to. It stays put unless another channel
  /// is clearly louder while this one is close to silent, so two live
  /// channels (a stereo microphone) do not make it flip back and forth.
  final class Pick { var buffer = 0; var channel = 0 }

  struct Failure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
  }

  private var device: AudioDeviceID = 0
  private var ioProc: AudioDeviceIOProcID?
  private var rateListener: AudioObjectPropertyListenerBlock?
  private(set) var format: AVAudioFormat?

  private static var rateAddress = AudioObjectPropertyAddress(
    mSelector: kAudioDevicePropertyNominalSampleRate,
    mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
  /// A Bluetooth headset changing profile changes its input format, and not
  /// always with a sample-rate notice.
  private static var formatAddress = AudioObjectPropertyAddress(
    mSelector: kAudioDevicePropertyStreamFormat,
    mScope: kAudioDevicePropertyScopeInput, mElement: kAudioObjectPropertyElementMain)

  /// - Parameters:
  ///   - onVoice: called on the audio thread with each mono buffer.
  ///   - onFormatChange: called on the main queue when the device changes
  ///     sample rate (a Bluetooth headset switching to its call profile); the
  ///     capture has to be started again to follow it.
  func start(device: AudioDeviceID,
             onVoice: @escaping (AVAudioPCMBuffer) -> Void,
             onFormatChange: @escaping () -> Void) throws {
    stop()

    var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamFormat,
      mScope: kAudioDevicePropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
    var asbd = AudioStreamBasicDescription()
    var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
    let status = AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &asbd)
    guard status == noErr else { throw Failure("could not read the input format (\(status))") }
    guard asbd.mFormatID == kAudioFormatLinearPCM,
          asbd.mFormatFlags & kAudioFormatFlagIsFloat != 0,
          asbd.mBitsPerChannel == 32, asbd.mSampleRate > 0 else {
      throw Failure("unsupported input format")
    }
    guard let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: asbd.mSampleRate,
                                   channels: 1, interleaved: false) else {
      throw Failure("could not describe the input format")
    }

    let pick = Pick()
    var proc: AudioDeviceIOProcID?
    let created = AudioDeviceCreateIOProcIDWithBlock(&proc, device, nil) { _, input, _, output, _ in
      // This IOProc only listens. If the device also plays, hand back silence.
      for b in UnsafeMutableAudioBufferListPointer(output) {
        if let data = b.mData { memset(data, 0, Int(b.mDataByteSize)) }
      }
      let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
      guard let voice = MicInput.voice(from: buffers, pick: pick, format: mono) else { return }
      onVoice(voice)
    }
    guard created == noErr, let proc else { throw Failure("could not attach to the device (\(created))") }
    let started = AudioDeviceStart(device, proc)
    guard started == noErr else {
      AudioDeviceDestroyIOProcID(device, proc)
      throw Failure("the device did not start (\(started))")
    }

    self.device = device
    self.ioProc = proc
    self.format = mono
    let listener: AudioObjectPropertyListenerBlock = { _, _ in onFormatChange() }
    if AudioObjectAddPropertyListenerBlock(device, &MicInput.rateAddress, .main, listener) == noErr {
      rateListener = listener
      AudioObjectAddPropertyListenerBlock(device, &MicInput.formatAddress, .main, listener)
    }
  }

  /// Copies the channel that carries the voice out of one callback's buffers.
  static func voice(from buffers: UnsafeMutableAudioBufferListPointer, pick: Pick,
                    format mono: AVAudioFormat) -> AVAudioPCMBuffer? {
    // Measure every channel of every stream. A buffer holds either one
    // channel or several interleaved ones.
    var loudest: (buffer: Int, channel: Int, energy: Float) = (0, 0, -1)
    var held: Float = 0
    for (index, b) in buffers.enumerated() {
      guard let data = b.mData, b.mDataByteSize > 0 else { continue }
      let channels = Int(max(1, b.mNumberChannels))
      let count = Int(b.mDataByteSize) / MemoryLayout<Float>.size / channels
      let samples = data.assumingMemoryBound(to: Float.self)
      for c in 0..<channels {
        var energy: Float = 0
        for i in 0..<count { let v = samples[i * channels + c]; energy += v * v }
        if energy > loudest.energy { loudest = (index, c, energy) }
        if index == pick.buffer && c == pick.channel { held = energy }
      }
    }
    guard loudest.energy >= 0 else { return nil }
    // Move only when the held channel is silent and another one is not.
    if held < 1e-9, loudest.energy > 1e-7 { pick.buffer = loudest.buffer; pick.channel = loudest.channel }
    guard pick.buffer < buffers.count else { pick.buffer = 0; pick.channel = 0; return nil }
    let first = buffers[pick.buffer]
    guard let data = first.mData, first.mDataByteSize > 0 else { return nil }
    let stride = Int(max(1, first.mNumberChannels))
    let offset = min(pick.channel, stride - 1)
    let frames = Int(first.mDataByteSize) / MemoryLayout<Float>.size / stride
    guard frames > 0, let voice = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: AVAudioFrameCount(frames)),
          let destination = voice.floatChannelData?[0] else { return nil }
    voice.frameLength = AVAudioFrameCount(frames)
    let source = data.assumingMemoryBound(to: Float.self)
    if stride == 1 {
      memcpy(destination, source, frames * MemoryLayout<Float>.size)
    } else {
      for i in 0..<frames { destination[i] = source[i * stride + offset] }
    }

    return voice
  }

  func stop() {
    if let l = rateListener {
      AudioObjectRemovePropertyListenerBlock(device, &MicInput.rateAddress, .main, l)
      AudioObjectRemovePropertyListenerBlock(device, &MicInput.formatAddress, .main, l)
      rateListener = nil
    }
    if let p = ioProc {
      AudioDeviceStop(device, p)
      AudioDeviceDestroyIOProcID(device, p)
    }
    ioProc = nil
    format = nil
    device = 0
  }

  deinit { stop() }
}
