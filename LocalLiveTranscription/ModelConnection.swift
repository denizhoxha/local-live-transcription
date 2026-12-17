import Foundation
import Security

/// The optional connection to a language model that speaks the OpenAI Chat
/// Completions protocol (a local server such as Unsloth, LM Studio, Ollama or
/// vLLM, or a hosted one). It has one job: suggesting a name for a call.
///
/// This is the only code in the app that touches the network, and it does so
/// only when a base URL has been entered in Settings.
struct ModelConnection {
  var baseURL: String
  var model: String
  var apiKey: String
  /// Off by default: only a server on this Mac is accepted, so transcript text
  /// cannot leave the machine unless the user says so.
  var allowRemote: Bool

  struct Failure: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
  }

  var configured: Bool { !baseURL.trimmingCharacters(in: .whitespaces).isEmpty }

  /// True for addresses that are this Mac itself.
  static func isThisMac(_ host: String) -> Bool {
    let h = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
    return h == "localhost" || h == "::1" || h.hasPrefix("127.") || h.hasSuffix(".localhost")
  }

  private func endpoint(_ path: String) throws -> URL {
    var text = baseURL.trimmingCharacters(in: .whitespaces)
    while text.hasSuffix("/") { text.removeLast() }
    guard let url = URL(string: text), let scheme = url.scheme?.lowercased(),
          scheme == "http" || scheme == "https", let host = url.host, !host.isEmpty
    else { throw Failure("The base URL is not valid. Example: http://localhost:8000/v1") }
    if !ModelConnection.isThisMac(host) {
      guard allowRemote else {
        throw Failure("\(host) is another computer. Turn on \"Allow a server on another computer\" to send transcripts there.")
      }
      guard scheme == "https" else { throw Failure("A server on another computer must use https.") }
    }
    return url.appendingPathComponent(path)
  }

  private func request(_ path: String, body: Data? = nil) throws -> URLRequest {
    var r = URLRequest(url: try endpoint(path))
    r.timeoutInterval = 90
    r.httpMethod = body == nil ? "GET" : "POST"
    r.httpBody = body
    if body != nil { r.setValue("application/json", forHTTPHeaderField: "Content-Type") }
    if !apiKey.isEmpty { r.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization") }
    return r
  }

  /// No cookies, no cache, nothing kept between requests.
  private static let session = URLSession(configuration: .ephemeral)

  private func send(_ request: URLRequest) async throws -> Data {
    let (data, response): (Data, URLResponse)
    do { (data, response) = try await ModelConnection.session.data(for: request) }
    catch { throw Failure("Could not reach the server: \(error.localizedDescription)") }
    guard let http = response as? HTTPURLResponse else { throw Failure("The server gave no HTTP answer.") }
    guard (200..<300).contains(http.statusCode) else {
      throw Failure("The server answered \(http.statusCode)\(http.statusCode == 401 ? " (check the API key)" : "").")
    }
    return data
  }

  /// The model IDs the server offers.
  func models() async throws -> [String] {
    let data = try await send(try request("models"))
    struct Listing: Decodable { struct Item: Decodable { let id: String }; let data: [Item] }
    guard let listing = try? JSONDecoder().decode(Listing.self, from: data) else {
      throw Failure("The server's model list could not be read.")
    }
    return listing.data.map(\.id).sorted()
  }

  private func chat(system: String, user: String) async throws -> String {
    guard !model.trimmingCharacters(in: .whitespaces).isEmpty else { throw Failure("Choose a model first.") }
    let payload: [String: Any] = [
      "model": model.trimmingCharacters(in: .whitespaces),
      "messages": [["role": "system", "content": system], ["role": "user", "content": user]],
      "temperature": 0.2,
      // Generous: reasoning models spend tokens thinking before they answer.
      "max_tokens": 2000,
      "stream": false,
    ]
    let data = try await send(try request("chat/completions", body: JSONSerialization.data(withJSONObject: payload)))
    struct Reply: Decodable {
      struct Choice: Decodable { struct Message: Decodable { let content: String? }; let message: Message }
      let choices: [Choice]
    }
    guard let reply = try? JSONDecoder().decode(Reply.self, from: data),
          let content = reply.choices.first?.message.content else {
      throw Failure("The model's answer could not be read.")
    }
    return content
  }

  /// A round trip with a trivial question, to prove URL, key and model work.
  func test() async throws {
    let answer = try await chat(system: "Reply with the single word OK.", user: "Say OK.")
    guard !ModelConnection.clean(answer).isEmpty else { throw Failure("The model answered with nothing.") }
  }

  /// A short name for a call, from its transcript.
  func name(forTranscript transcript: String) async throws -> String {
    let answer = try await chat(
      system: "You name call transcripts. Reply with only a short title of 3 to 7 words that says what the call "
        + "was about, in the language of the transcript. No quotes, no date, no full stop, nothing else.",
      user: ModelConnection.shorten(transcript))
    let title = ModelConnection.clean(answer)
    guard !title.isEmpty else { throw Failure("The model answered with nothing usable as a name.") }
    return title
  }

  /// Long calls are cut to their beginning and end: enough to name them, and
  /// it keeps the request inside small models' context windows.
  static func shorten(_ text: String, head: Int = 8000, tail: Int = 4000) -> String {
    guard text.count > head + tail else { return text }
    return String(text.prefix(head)) + "\n[…]\n" + String(text.suffix(tail))
  }

  /// Turns a model's answer into something fit for a file name.
  static func clean(_ answer: String) -> String {
    var text = answer
    // Reasoning models may put their thinking in front of the answer.
    while let open = text.range(of: "<think>") {
      if let close = text.range(of: "</think>", range: open.upperBound..<text.endIndex) {
        text.removeSubrange(open.lowerBound..<close.upperBound)
      } else { text.removeSubrange(open.lowerBound..<text.endIndex) }
    }
    var line = text.split(whereSeparator: \.isNewline)
      .map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? ""
    let decoration = CharacterSet(charactersIn: " \t\"'“”‘’«»*#`_.-")
    line = line.trimmingCharacters(in: decoration)
    if let colon = line.range(of: "title:", options: [.caseInsensitive, .anchored]) { line.removeSubrange(colon) }
    line = line.trimmingCharacters(in: decoration)
    for bad in ["/", ":", "\\", "\0"] { line = line.replacingOccurrences(of: bad, with: "-") }
    if line.count > 60 {
      line = String(line.prefix(60))
      if let space = line.lastIndex(of: " ") { line = String(line[..<space]) }
    }
    return line.trimmingCharacters(in: .whitespaces)
  }
}

/// The API key lives in the keychain, never in the settings file.
enum KeyStore {
  private static let query: [String: Any] = [
    kSecClass as String: kSecClassGenericPassword,
    kSecAttrService as String: "io.github.denizhoxha.LocalLiveTranscription",
    kSecAttrAccount as String: "model-connection-api-key",
  ]

  static func read() -> String {
    var q = query
    q[kSecReturnData as String] = true
    q[kSecMatchLimit as String] = kSecMatchLimitOne
    var out: CFTypeRef?
    guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return "" }
    return String(data: data, encoding: .utf8) ?? ""
  }

  /// An empty key removes the entry. Returns false if the keychain refused.
  @discardableResult
  static func write(_ key: String) -> Bool {
    SecItemDelete(query as CFDictionary)
    guard !key.isEmpty else { return true }
    var q = query
    q[kSecValueData as String] = Data(key.utf8)
    return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
  }
}
