import Foundation

/// Runs a script of the user's to get the model connection's credential, in
/// the manner of Claude Code's `apiKeyHelper`: for keys that rotate, or that
/// live in a vault or behind a sign-in command.
///
/// The script prints either the token alone, or JSON carrying the token and,
/// optionally, the base URL:
///
///     {"token": "…", "base_url": "http://localhost:8000/v1"}
///
/// A sandboxed app may run outside scripts from one place only: its folder in
/// ~/Library/Application Scripts, which the user fills and the app cannot
/// write to. Scripts run from there are not sandboxed, so they can reach a
/// keychain, a vault CLI or a file like any command typed in Terminal.
enum KeyHelper {
  struct Output: Equatable {
    var token: String
    var baseURL: String?
  }

  typealias Failure = ModelConnection.Failure

  /// How long a result is reused before the script is run again.
  static let lifetime: TimeInterval = 5 * 60
  static let timeout: TimeInterval = 20

  static var folder: URL? {
    try? FileManager.default.url(for: .applicationScriptsDirectory, in: .userDomainMask,
                                 appropriateFor: nil, create: true)
  }

  /// The scripts on offer: the files in the folder, hidden ones aside.
  static func scripts() -> [String] {
    guard let folder else { return [] }
    let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
    return names.filter { !$0.hasPrefix(".") && $0 != broker }.sorted()
  }

  /// Reads what the script printed. Anything besides a single token or the
  /// JSON form is refused, so a login banner is never sent as a key.
  static func parse(_ printed: String) throws -> Output {
    let text = printed.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { throw Failure("The key helper printed nothing.") }
    if text.hasPrefix("{") {
      guard let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else {
        throw Failure("The key helper printed JSON that could not be read.")
      }
      func first(_ keys: [String]) -> String? {
        keys.lazy.compactMap { object[$0] as? String }
          .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty }
      }
      guard let token = first(["token", "api_key", "apiKey", "key"]) else {
        throw Failure("The key helper's JSON has no \"token\".")
      }
      return Output(token: token, baseURL: first(["base_url", "baseURL", "baseUrl", "url"]))
    }
    guard text.count <= 16_384, !text.contains(where: { $0.isWhitespace || !$0.isASCII }) else {
      throw Failure("The key helper printed something besides the key. It must print only the token, or JSON with a \"token\".")
    }
    return Output(token: text, baseURL: nil)
  }

  /// Splits a command line into words the way a shell would for simple
  /// cases: spaces separate, single or double quotes keep a word together.
  static func words(_ line: String) -> [String] {
    var words: [String] = [], current = "", quote: Character?, started = false
    for c in line {
      if let q = quote {
        if c == q { quote = nil } else { current.append(c) }
      } else if c == "\"" || c == "'" {
        quote = c; started = true
      } else if c.isWhitespace {
        if started || !current.isEmpty { words.append(current); current = ""; started = false }
      } else {
        current.append(c)
      }
    }
    if started || !current.isEmpty { words.append(current) }
    return words
  }

  /// The broker that runs a program found on the user's PATH. `install.sh`
  /// puts it in the scripts folder.
  static let broker = "run-from-path.sh"

  /// Runs the helper and returns what it printed, parsed. `command` is a
  /// program and its arguments, as typed in a terminal:
  ///
  /// - the name of a script in the scripts folder, which is run directly;
  /// - otherwise any program on the PATH, or a full path, which is run
  ///   through the broker.
  static func run(_ command: String) async throws -> Output {
    let parts = words(command)
    guard let first = parts.first, let folder else { throw Failure("Enter the program that prints the key.") }
    var name = first
    var arguments = Array(parts.dropFirst())
    let exists = { (file: String) in FileManager.default.fileExists(atPath: folder.appendingPathComponent(file).path) }
    if first.contains("/") || first.hasPrefix(".") || !exists(first) {
      guard exists(broker) else {
        throw Failure("\(first) is not in the scripts folder, and the helper that runs programs from your PATH is not installed. Run ./install.sh again, or copy Scripts/\(broker) into the scripts folder.")
      }
      name = broker
      arguments = parts
    }
    let url = folder.appendingPathComponent(name)
    let task: NSUserUnixTask
    do { task = try NSUserUnixTask(url: url) }
    catch { throw Failure("\(first) cannot be run: \(error.localizedDescription)") }
    let pipe = Pipe()
    task.standardOutput = pipe.fileHandleForWriting

    let printed: String = try await withThrowingTaskGroup(of: String.self) { group in
      group.addTask {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<String, Error>) in
          task.execute(withArguments: arguments.isEmpty ? nil : arguments) { error in
            try? pipe.fileHandleForWriting.close()
            if let error {
              done.resume(throwing: Failure("\(first) failed: \(error.localizedDescription) Make sure it is executable (chmod +x) and exits with 0."))
            } else {
              let data = (try? pipe.fileHandleForReading.readToEnd()) ?? Data()
              done.resume(returning: String(data: data, encoding: .utf8) ?? "")
            }
          }
        }
      }
      group.addTask {
        try await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
        throw Failure("\(first) did not finish within \(Int(timeout)) seconds.")
      }
      defer { group.cancelAll() }
      return try await group.next() ?? ""
    }
    return try parse(printed)
  }
}

/// Remembers a helper's answer for five minutes, as Claude Code does, so the
/// script is not run for every request.
actor KeyHelperCache {
  static let shared = KeyHelperCache()
  private var name = ""
  private var value: KeyHelper.Output?
  private var fetched = Date.distantPast

  /// `fresh` runs the script again regardless, for when the server has just
  /// refused the remembered token.
  func output(for script: String, fresh: Bool = false) async throws -> KeyHelper.Output {
    if !fresh, script == name, let value, Date().timeIntervalSince(fetched) < KeyHelper.lifetime { return value }
    let new = try await KeyHelper.run(script)
    name = script; value = new; fetched = Date()
    return new
  }
}
