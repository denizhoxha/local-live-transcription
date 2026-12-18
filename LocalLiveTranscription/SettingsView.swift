import SwiftUI

struct SettingsView: View {
  @ObservedObject var settings: AppSettings
  @State private var supported: [String] = []
  @State private var installed: [String] = []
  @State private var installing = false
  @State private var installError: String?
  @ObservedObject private var transcriber = AppModel.shared.transcriber
  @StateObject private var micTest = MicTest()
  @State private var devices: [Audio.Device] = []
  @State private var testDevice = ""
  @State private var offered: [String] = []
  @State private var connectionBusy = false
  @State private var connectionNote: String?
  @State private var connectionOK = false

  /// Runs one request against the model server and shows how it went.
  private func connect(_ work: @escaping () async throws -> String) {
    connectionBusy = true
    connectionNote = nil
    Task {
      do { connectionNote = try await work(); connectionOK = true }
      catch { connectionNote = error.localizedDescription; connectionOK = false }
      connectionBusy = false
    }
  }

  private var startHelp: String {
    switch settings.startOfCall {
    case .ask: return "When an app begins using the microphone, a small window asks whether to transcribe. Start and Stop still work by hand."
    case .automatic: return "Transcription starts when an app begins using the microphone. Start and Stop still work by hand."
    case .manual: return "Transcription starts only when you press Start."
    }
  }

  // Each tab is a form of its own, so no tab needs much scrolling.

  @ViewBuilder private var generalSections: some View {
      Section("Starting") {
        Toggle("Open at login", isOn: Binding(get: { settings.openAtLogin }, set: { settings.setOpenAtLogin($0) }))
        if let problem = settings.loginProblem {
          Text(problem).font(.caption).foregroundStyle(.orange)
        }
        Picker("When a call starts", selection: $settings.startOfCall) {
          ForEach(AppSettings.StartOfCall.allCases) { Text($0.label).tag($0) }
        }
        Text(startHelp)
          .font(.caption).foregroundStyle(.tertiary)
        Picker("When a second app starts a call", selection: $settings.secondCall) {
          ForEach(AppSettings.SecondCall.allCases) { Text($0.label).tag($0) }
        }
        Text("During a transcript, another app opening the microphone usually means a second call. A second call inside the same app cannot be told apart.")
          .font(.caption).foregroundStyle(.tertiary)
        Picker("When the call ends", selection: $settings.endOfCall) {
          ForEach(AppSettings.EndOfCall.allCases) { Text($0.label).tag($0) }
        }
        if settings.endOfCall == .ask {
          Stepper(value: $settings.endOfCallGrace, in: AppSettings.graceRange) {
            LabeledContent("Wait for an answer", value: settings.endOfCallGrace == 1 ? "1 second" : "\(settings.endOfCallGrace) seconds")
          }
        }
        Text(settings.endOfCall == .stop
             ? "The transcript is closed when the call app releases the microphone."
             : "A small window asks whether to stop. With no answer in that time the transcript is stopped; Keep Transcribing carries on.")
          .font(.caption).foregroundStyle(.tertiary)
      }

      Section("Transcripts folder") {
        Text(settings.outputFolder.path)
          .textSelection(.enabled)
          .foregroundStyle(.secondary)
        Button { settings.chooseFolder() } label: { Label("Choose Folder…", systemImage: "folder") }
        if settings.chosenFolder == nil {
          Text("No folder chosen yet. Until you choose one, transcripts go to the folder above.")
            .font(.caption).foregroundStyle(.tertiary)
        }
      }

  }

  @ViewBuilder private var modelSections: some View {
      Section("Model connection (optional)") {
        TextField("Base URL", text: $settings.modelBaseURL, prompt: Text("http://localhost:8000/v1"))
          .autocorrectionDisabled()
        SecureField("API key (optional)", text: $settings.modelAPIKey)
          .disabled(settings.connection.usesHelper)
        if !settings.keySaved {
          Text("The key could not be saved to the keychain; it will be forgotten when the app quits.")
            .font(.caption).foregroundStyle(.orange)
        }
        HStack {
          TextField("Model", text: $settings.modelID, prompt: Text("model ID"))
            .autocorrectionDisabled()
          if !offered.isEmpty {
            Menu("Choose") {
              ForEach(offered, id: \.self) { id in Button(id) { settings.modelID = id } }
            }
            .fixedSize()
          }
        }
        Toggle("Allow a server on another computer", isOn: $settings.modelAllowRemote)
        Toggle("Name calls automatically when they end", isOn: $settings.autoName)
          .disabled(!settings.connection.configured)
        HStack {
          Button { connect { offered = try await settings.connection.models(); return "\(offered.count) models found." } } label: { Label("Load Available Models", systemImage: "arrow.down.circle") }
          Button { connect { try await settings.connection.test(); return "The model answered. The connection works." } } label: { Label("Test Connection", systemImage: "bolt.horizontal") }
          if connectionBusy { ProgressView().controlSize(.small) }
        }
        .disabled(!settings.connection.configured || connectionBusy)
        if let connectionNote {
          Text(connectionNote).font(.callout).foregroundStyle(connectionOK ? .green : .orange)
        }
        Text(settings.connection.configured
             ? "A server that speaks the OpenAI Chat Completions protocol (Unsloth, LM Studio, Ollama, vLLM…). It is used only to suggest a name for a call, and for that the call's transcript text is sent to it. Audio is never sent."
             : "Leave the base URL empty and the app makes no network connection at all. With a server set, a call can be named from its transcript, automatically or with Suggest Name in the transcripts window.")
          .font(.caption).foregroundStyle(.tertiary)
      }

      Section("Key helper (optional)") {
        HStack {
          TextField("Program", text: $settings.modelKeyHelper, prompt: Text("my-token-tool --flag"))
            .autocorrectionDisabled()
          let scripts = KeyHelper.scripts()
          if !scripts.isEmpty {
            Menu("Choose") {
              ForEach(scripts, id: \.self) { name in Button(name) { settings.modelKeyHelper = name } }
            }
            .fixedSize()
          }
        }
        Button { if let folder = KeyHelper.folder { NSWorkspace.shared.open(folder) } } label: {
          Label("Open Scripts Folder", systemImage: "folder")
        }
        Text(settings.connection.usesHelper
             ? "The program supplies the key, so the API key field is not used. If it also returns a base URL, that replaces the one above. It is run again every five minutes and whenever the server refuses the token."
             : "For keys that rotate or live in a vault: a program that prints the token, or JSON such as {\"token\": \"…\", \"base_url\": \"…\"}. Enter it as you would in Terminal: a program on your PATH, or a full path, with arguments if it takes any.")
          .font(.caption).foregroundStyle(.tertiary)
      }
  }

  @ViewBuilder private var languageSections: some View {
      Section("Language") {
        Picker("Transcribe in", selection: $settings.locale) {
          ForEach(choices, id: \.self) { id in
            Text(label(id)).tag(id)
          }
        }
        if !supported.isEmpty, !installed.contains(settings.locale) {
          HStack {
            Text("The speech model for this language is not on this Mac.")
              .foregroundStyle(.secondary)
            Button { install() } label: { Label(installing ? "Downloading…" : "Download", systemImage: "arrow.down.circle") }
              .disabled(installing)
          }
          .font(.callout)
          Text("macOS downloads the model from Apple once. Nothing else in this app uses the network.")
            .font(.caption).foregroundStyle(.tertiary)
        }
        if let installError { Text(installError).font(.caption).foregroundStyle(.red) }
      }

  }

  @ViewBuilder private var microphoneSections: some View {
      Section("Microphone") {
        Picker("Use for Me", selection: $settings.microphoneUID) {
          Text("Automatic (the one the call uses)").tag("")
          ForEach(devices) { device in Text(device.name).tag(device.uid) }
          if !settings.microphoneUID.isEmpty, !devices.contains(where: { $0.uid == settings.microphoneUID }) {
            Text("Not connected").tag(settings.microphoneUID)
          }
        }
        Text(settings.microphoneUID.isEmpty
             ? "The app listens to whichever microphone the call app has open, and follows it if that changes."
             : "This microphone is used whenever it is connected. While it is not, the automatic choice applies.")
          .font(.caption).foregroundStyle(.tertiary)
      }

      Section("Microphone sensitivity") {
        Slider(value: $settings.minimumLoudness, in: AppSettings.loudnessRange) {
          Text("Ignore sound quieter than")
        } minimumValueLabel: { Text("Off").font(.caption) } maximumValueLabel: { Text("Loud").font(.caption) }
        Text(settings.minimumLoudness == 0
             ? "Off: everything the microphone hears is written down as Me, including voices in another room."
             : "Sound below the line on the level bar is ignored. Run the test below: your voice should go past the line, a voice in another room should stay under it. Set too high, your own quiet words are dropped.")
          .font(.caption).foregroundStyle(.tertiary)
      }

      Section("Microphone test") {
        Picker("Microphone", selection: $testDevice) {
          ForEach(devices) { device in Text(device.name).tag(device.uid) }
        }
        .disabled(micTest.running)
        HStack {
          Button {
            Task {
              if micTest.running { await micTest.stop() }
              else if let device = devices.first(where: { $0.uid == testDevice }) {
                await micTest.start(device: device, locale: settings.locale)
              }
            }
          } label: {
            Label(micTest.running ? "Stop" : "Test Microphone", systemImage: micTest.running ? "stop.fill" : "mic")
          }
          .disabled(devices.isEmpty || transcriber.state != .idle)
          LevelBar(level: Double(micTest.level), minimum: settings.minimumLoudness)
            .opacity(micTest.running ? 1 : 0.4)
        }
        if micTest.running || !micTest.heard.isEmpty {
          Text(micTest.heard.isEmpty ? "Say something…" : micTest.heard)
            .foregroundStyle(micTest.heard.isEmpty ? .secondary : .primary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
        }
        if let verdict = micTest.verdict {
          Text(verdict).font(.callout).foregroundStyle(micTest.passed ? .green : .orange)
        }
        Text(transcriber.state != .idle
             ? "Not available while a call is being transcribed."
             : "Listens for up to 15 seconds and shows the level and what it hears, with the sensitivity above applied. Nothing is saved.")
          .font(.caption).foregroundStyle(.tertiary)
      }

  }

  @ViewBuilder private var permissionSections: some View {
      Section("Permissions") {
        Text("Microphone and System Audio Recording Only are needed. macOS asks on first launch; if you declined, change it in System Settings.")
          .font(.callout).foregroundStyle(.secondary)
        Button { Task { await AppModel.shared.requestPermissions() } } label: { Label("Ask Again", systemImage: "arrow.clockwise") }
      }
  }

  var body: some View {
    TabView {
      Form { generalSections; languageSections; permissionSections }
        .formStyle(.grouped)
        .tabItem { Label("General", systemImage: "gearshape") }
      Form { microphoneSections }
        .formStyle(.grouped)
        .tabItem { Label("Microphone", systemImage: "mic") }
      Form { modelSections }
        .formStyle(.grouped)
        .tabItem { Label("Model", systemImage: "sparkles") }
      ProfilesView(settings: settings)
        .tabItem { Label("Profiles", systemImage: "list.bullet.rectangle") }
    }
    .frame(minWidth: 560, idealWidth: 720, maxWidth: .infinity,
           minHeight: 420, idealHeight: 620, maxHeight: .infinity)
    .task {
      supported = await Transcriber.supportedLocales()
      installed = await Transcriber.installedLocales()
    }
    .onAppear { refreshDevices() }
    // Headsets come and go while the window is open.
    .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in
      if !micTest.running { refreshDevices() }
    }
    .onChange(of: settings.minimumLoudness, initial: true) { _, level in micTest.loudness.setMinimum(meter: level) }
    .onDisappear { Task { await micTest.stop() } }
  }

  private func refreshDevices() {
    let now = Audio.inputs().filter { !$0.isOurs }
    if now != devices { devices = now }
    if !devices.contains(where: { $0.uid == testDevice }) {
      testDevice = Audio.microphone(preferred: settings.microphoneUID)?.uid ?? devices.first?.uid ?? ""
    }
  }

  /// The saved language is always offered, even before the list has loaded.
  private var choices: [String] {
    supported.contains(settings.locale) ? supported : [settings.locale] + supported
  }

  private func label(_ id: String) -> String {
    let name = Locale.current.localizedString(forIdentifier: id) ?? id
    return installed.contains(id) ? name : "\(name) (not downloaded)"
  }

  private func install() {
    installing = true
    installError = nil
    let id = settings.locale
    Task {
      do { try await Transcriber.installModel(id) }
      catch { installError = error.localizedDescription }
      installed = await Transcriber.installedLocales()
      installing = false
    }
  }
}

/// A level meter with a line at the minimum loudness. The bar is grey while
/// the sound is below the line (ignored) and coloured once it is past it.
private struct LevelBar: View {
  let level: Double
  let minimum: Double

  var body: some View {
    GeometryReader { box in
      ZStack(alignment: .leading) {
        Capsule().fill(.quaternary)
        Capsule().fill(level >= minimum ? Color.accentColor : Color.secondary)
          .frame(width: box.size.width * min(1, max(0, level)))
        if minimum > 0 {
          Rectangle().fill(.primary).frame(width: 2)
            .offset(x: box.size.width * min(1, minimum) - 1)
        }
      }
    }
    .frame(height: 8)
    .accessibilityLabel("Microphone level")
    .accessibilityValue(level >= minimum ? "Loud enough" : "Too quiet, ignored")
  }
}
