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
/// Hands over the first channel as mono Float32. Nothing is stored.
final class MicInput {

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

    var proc: AudioDeviceIOProcID?
    let created = AudioDeviceCreateIOProcIDWithBlock(&proc, device, nil) { _, input, _, output, _ in
      // This IOProc only listens. If the device also plays, hand back silence.
      for b in UnsafeMutableAudioBufferListPointer(output) {
        if let data = b.mData { memset(data, 0, Int(b.mDataByteSize)) }
      }
      let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
      guard let first = buffers.first, let data = first.mData, first.mDataByteSize > 0 else { return }
      // One buffer holds either a single channel or several interleaved ones;
      // either way the first channel is every `stride`-th sample.
      let stride = Int(max(1, first.mNumberChannels))
      let frames = Int(first.mDataByteSize) / MemoryLayout<Float>.size / stride
      guard frames > 0, let voice = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: AVAudioFrameCount(frames)),
            let destination = voice.floatChannelData?[0] else { return }
      voice.frameLength = AVAudioFrameCount(frames)
      let source = data.assumingMemoryBound(to: Float.self)
      if stride == 1 {
        memcpy(destination, source, frames * MemoryLayout<Float>.size)
      } else {
        for i in 0..<frames { destination[i] = source[i * stride] }
      }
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
    }
  }

  func stop() {
    if let l = rateListener {
      AudioObjectRemovePropertyListenerBlock(device, &MicInput.rateAddress, .main, l)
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
