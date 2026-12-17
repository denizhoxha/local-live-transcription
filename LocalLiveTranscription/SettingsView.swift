import SwiftUI

struct SettingsView: View {
  @ObservedObject var settings: AppSettings
  @State private var supported: [String] = []
  @State private var installed: [String] = []
  @State private var installing = false
  @State private var installError: String?

  var body: some View {
    Form {
      Section("Transcripts folder") {
        Text(settings.outputFolder.path)
          .textSelection(.enabled)
          .foregroundStyle(.secondary)
        Button("Choose Folder…") { settings.chooseFolder() }
        if settings.chosenFolder == nil {
          Text("No folder chosen yet. Until you choose one, transcripts go to the folder above.")
            .font(.caption).foregroundStyle(.tertiary)
        }
      }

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
            Button(installing ? "Downloading…" : "Download") { install() }
              .disabled(installing)
          }
          .font(.callout)
          Text("macOS downloads the model from Apple once. Nothing else in this app uses the network.")
            .font(.caption).foregroundStyle(.tertiary)
        }
        if let installError { Text(installError).font(.caption).foregroundStyle(.red) }
      }

      Section("Permissions") {
        Text("Microphone, System Audio Recording Only and Speech Recognition are needed. macOS asks on first launch; if you declined, change it in System Settings.")
          .font(.callout).foregroundStyle(.secondary)
        Button("Ask Again") { Task { await AppModel.shared.requestPermissions() } }
      }
    }
    .formStyle(.grouped)
    .frame(width: 480)
    .task {
      supported = await Transcriber.supportedLocales()
      installed = await Transcriber.installedLocales()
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
