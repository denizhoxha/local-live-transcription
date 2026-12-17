import CoreAudio
import Foundation

/// Knows whether some *other* app is using a microphone.
///
/// `kAudioDevicePropertyDeviceIsRunningSomewhere` on the input devices is the
/// signal that something opened a microphone, and its listener is what makes
/// the start immediate. It cannot say when the other app let go, though: once
/// this app is capturing too, the device stays "running somewhere" because of
/// us. So the answer itself comes from CoreAudio's process objects, which
/// report per process whether it is running input — every process but our own.
/// No list of known call apps is involved; any app that opens a microphone
/// counts.
@MainActor
final class MicMonitor: ObservableObject {

  /// True while another process is capturing audio input.
  @Published private(set) var inUse = false
  var onChange: ((Bool) -> Void)?

  /// How long the microphone must stay free before a call counts as over.
  /// Call apps let go of the device for a moment when they switch microphones.
  private let releaseDelay: TimeInterval = 3

  private var freeSince: Date?
  private var timer: Timer?
  private var listened: [AudioObjectID: AudioObjectPropertyListenerBlock] = [:]
  private var systemListener: AudioObjectPropertyListenerBlock?

  private static let system = AudioObjectID(kAudioObjectSystemObject)
  private static var runningAddress = AudioObjectPropertyAddress(
    mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
    mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
  private static var devicesAddress = AudioObjectPropertyAddress(
    mSelector: kAudioHardwarePropertyDevices,
    mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)

  func start() {
    let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
      Task { @MainActor in self?.listenToInputDevices(); self?.check() }
    }
    systemListener = block
    AudioObjectAddPropertyListenerBlock(MicMonitor.system, &MicMonitor.devicesAddress, .main, block)
    listenToInputDevices()

    // The listeners cover "a microphone was opened". The release is only
    // visible by asking, so ask once a second; it is a handful of property reads.
    timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
      Task { @MainActor in self?.check() }
    }
    check()
  }

  private func listenToInputDevices() {
    let current = Set(Audio.inputs().filter { !$0.isOurs }.map(\.id))
    for (id, block) in listened where !current.contains(id) {
      AudioObjectRemovePropertyListenerBlock(id, &MicMonitor.runningAddress, .main, block)
      listened[id] = nil
    }
    for id in current where listened[id] == nil {
      let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
        Task { @MainActor in self?.check() }
      }
      if AudioObjectAddPropertyListenerBlock(id, &MicMonitor.runningAddress, .main, block) == noErr {
        listened[id] = block
      }
    }
  }

  private func check() {
    let busy = MicMonitor.anotherProcessIsCapturing()
    if busy {
      freeSince = nil
      set(true)
    } else if inUse {
      let since = freeSince ?? Date()
      freeSince = since
      if Date().timeIntervalSince(since) >= releaseDelay { freeSince = nil; set(false) }
    }
  }

  private func set(_ value: Bool) {
    guard value != inUse else { return }
    inUse = value
    onChange?(value)
  }

  /// Whether any process other than this one is running audio input.
  static func anotherProcessIsCapturing() -> Bool {
    var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
      mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(system, &addr, 0, nil, &size) == noErr, size > 0 else { return false }
    var objects = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
    guard AudioObjectGetPropertyData(system, &addr, 0, nil, &size, &objects) == noErr else { return false }

    let me = getpid()
    for object in objects {
      var running: UInt32 = 0
      guard Audio.property(object, kAudioProcessPropertyIsRunningInput, kAudioObjectPropertyScopeGlobal, &running),
            running != 0 else { continue }
      var pid: pid_t = 0
      guard Audio.property(object, kAudioProcessPropertyPID, kAudioObjectPropertyScopeGlobal, &pid) else { continue }
      if pid != me { return true }
    }
    return false
  }
}
