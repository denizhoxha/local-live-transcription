import SwiftUI

/// Settings › Profiles: what a summary contains, per kind of call.
struct ProfilesView: View {
  @ObservedObject var settings: AppSettings
  @State private var selected = ""

  private var index: Int? { settings.profiles.firstIndex { $0.id == selected } }

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 0) {
        VStack(spacing: 0) {
          List(selection: $selected) {
            ForEach(settings.profiles) { profile in
              HStack {
                Text(profile.name.isEmpty ? "Untitled" : profile.name)
                Spacer()
                if profile.id == settings.defaultProfile?.id {
                  Image(systemName: "star.fill").font(.caption2).foregroundStyle(.secondary).help("Used unless you pick another")
                }
              }
              .tag(profile.id)
            }
          }
          Divider()
          HStack(spacing: 2) {
            Button(action: add) { Label("New Profile", systemImage: "plus").labelStyle(.iconOnly) }
              .help("New profile")
            Button(action: remove) { Label("Delete Profile", systemImage: "minus").labelStyle(.iconOnly) }
              .disabled(index == nil || settings.profiles.count < 2).help("Delete this profile")
            Spacer()
          }
          .buttonStyle(.borderless).padding(6)
        }
        .frame(width: 180)
        Divider()
        if let i = index {
          editor($settings.profiles[i])
        } else {
          Text("Pick a profile").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
      }
      Divider()
      Form {
        Section {
          Toggle("Summarize when the call ends", isOn: $settings.autoSummarize)
            .disabled(!settings.connection.configured)
          Text(settings.connection.configured
               ? "A summary is a click on the call's Summary tab, or automatic with this switch. Either way the transcript text is sent to the model set under Model, and nowhere else. The summary is stored beside the transcript as a second Markdown file."
               : "Summaries need a model: set one up under Model first. Without one nothing is sent anywhere and calls have no Summary tab.")
            .font(.caption).foregroundStyle(.tertiary)
        }
      }
      .formStyle(.grouped)
      .frame(height: 130)
      .scrollDisabled(true)
    }
    .onAppear { if index == nil { selected = settings.defaultProfile?.id ?? "" } }
  }

  private func editor(_ profile: Binding<SummaryProfile>) -> some View {
    Form {
      Section {
        TextField("Name", text: profile.name, prompt: Text("Team meeting"))
        Toggle("Use unless I pick another", isOn: Binding(
          get: { settings.defaultProfile?.id == profile.wrappedValue.id },
          set: { if $0 { settings.defaultProfileID = profile.wrappedValue.id } }))
      }
      Section("Parts, in order") {
        ForEach(profile.wrappedValue.parts.indices, id: \.self) { n in
          HStack(spacing: 4) {
            TextField("Part \(n + 1)", text: Binding(
              get: { profile.wrappedValue.parts.indices.contains(n) ? profile.wrappedValue.parts[n] : "" },
              set: { if profile.wrappedValue.parts.indices.contains(n) { profile.wrappedValue.parts[n] = $0 } }),
              prompt: Text("Decisions"))
              .labelsHidden()
            Button { profile.wrappedValue.parts.swapAt(n, n - 1) } label: { Label("Move Up", systemImage: "chevron.up").labelStyle(.iconOnly) }
              .disabled(n == 0).help("Move up")
            Button { profile.wrappedValue.parts.swapAt(n, n + 1) } label: { Label("Move Down", systemImage: "chevron.down").labelStyle(.iconOnly) }
              .disabled(n == profile.wrappedValue.parts.count - 1).help("Move down")
            Button { profile.wrappedValue.parts.remove(at: n) } label: { Label("Remove", systemImage: "minus.circle").labelStyle(.iconOnly) }
              .disabled(profile.wrappedValue.parts.count < 2).help("Remove this part")
          }
          .buttonStyle(.borderless)
        }
        Button { profile.wrappedValue.parts.append("") } label: { Label("Add Part", systemImage: "plus") }
      }
      Section("Instructions for the model") {
        TextEditor(text: profile.instructions)
          .font(.body).frame(minHeight: 70)
          .scrollContentBackground(.hidden)
        Text("Optional. For example: keep every point to one line; note figures and dates exactly.")
          .font(.caption).foregroundStyle(.tertiary)
        TextField("Summary language", text: profile.language, prompt: Text("Same as the call"))
      }
    }
    .formStyle(.grouped)
  }

  private func add() {
    let new = SummaryProfile(name: "New profile", parts: ["Overview", "Decisions", "Actions"])
    settings.profiles.append(new)
    selected = new.id
  }

  private func remove() {
    guard let i = index else { return }
    settings.profiles.remove(at: i)
    selected = settings.profiles.first?.id ?? ""
  }
}
