import AppKit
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

  /// Called with an app's name when it starts capturing while another app
  /// already is: a second call during a call. An app that lets go for a
  /// moment and comes back (switching microphones) does not count.
  var onJoin: ((String) -> Void)?
  /// How many separate apps are capturing right now.
  private(set) var appCount = 0
  private var lastSeen: [String: Date] = [:]
  private let rejoinGrace: TimeInterval = 10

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
    let apps = MicMonitor.capturingApps()
    let now = Date()
    let arrived = apps.filter { key, _ in lastSeen[key].map { now.timeIntervalSince($0) > rejoinGrace } ?? true }
    let alreadyThere = apps.count - arrived.count
    for key in apps.keys { lastSeen[key] = now }
    lastSeen = lastSeen.filter { now.timeIntervalSince($0.value) <= 60 }
    appCount = apps.count
    let busy = !apps.isEmpty
    if busy, alreadyThere > 0, let newcomer = arrived.values.sorted().first { onJoin?(newcomer) }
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

  /// The apps, other than this one, that are running audio input: a key
  /// that is the same for an app and its helper processes, and a name to
  /// show. A call app often captures from a helper ("… Helper (Renderer)"),
  /// so processes are grouped by bundle identifier up to ".helper".
  static func capturingApps() -> [String: String] {
    var apps: [String: String] = [:]
    for (pid, bundle) in capturingProcesses() {
      var id = bundle
      if let helper = id.range(of: ".helper", options: .caseInsensitive) { id = String(id[..<helper.lowerBound]) }
      if id.isEmpty {
        apps["pid:\(pid)"] = NSRunningApplication(processIdentifier: pid)?.localizedName ?? "Another app"
      } else if apps[id.lowercased()] == nil {
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
        apps[id.lowercased()] = url.map { FileManager.default.displayName(atPath: $0.path) }
          ?? NSRunningApplication(processIdentifier: pid)?.localizedName ?? id
      }
    }
    return apps
  }

  /// Whether any process other than this one is running audio input.
  static func anotherProcessIsCapturing() -> Bool { !capturingProcesses().isEmpty }

  private static func capturingProcesses() -> [(pid: pid_t, bundle: String)] {
    var found: [(pid: pid_t, bundle: String)] = []
    var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
      mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(system, &addr, 0, nil, &size) == noErr, size > 0 else { return found }
    var objects = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
    guard AudioObjectGetPropertyData(system, &addr, 0, nil, &size, &objects) == noErr else { return found }

    let me = getpid()
    for object in objects {
      var running: UInt32 = 0
      guard Audio.property(object, kAudioProcessPropertyIsRunningInput, kAudioObjectPropertyScopeGlobal, &running),
            running != 0 else { continue }
      var pid: pid_t = 0
      guard Audio.property(object, kAudioProcessPropertyPID, kAudioObjectPropertyScopeGlobal, &pid) else { continue }
      guard pid != me else { continue }
      var bundle = "" as CFString
      let known = Audio.property(object, kAudioProcessPropertyBundleID, kAudioObjectPropertyScopeGlobal, &bundle)
      found.append((pid, known ? bundle as String : ""))
    }
    return found
  }
}
