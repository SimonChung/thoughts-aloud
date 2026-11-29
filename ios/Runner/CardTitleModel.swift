import Foundation
import FoundationModels

@available(iOS 26, *)
enum CardTitleModel {
  static var available: Bool { SystemLanguageModel.default.availability == .available }

  static func suggest(from transcript: String) async throws -> String {
    guard !transcript.isEmpty else { throw ModelError.invalidReply }
    var text = transcript
    // A UTF-8 byte budget leaves room in the local model's context for instructions and output,
    // including for mixed-language transcripts. Keep every chunk in its original order.
    while true {
      let parts = chunks(of: text)
      if parts.count == 1 {
        return try await respond(to: parts[0], instructions:
          "Write one short, specific title for this voice note, in its original language. " +
          "For Chinese use Traditional Chinese. Preserve the final decision, correction or uncertainty. " +
          "Only return the title.", limit: 60)
      }
      var notes = [String]()
      for part in parts {
        let note = try await respond(to: part, instructions:
          "Condense this passage into one short sentence in its original language. Keep its subject, " +
          "final decision, correction and uncertainty. For Chinese use Traditional Chinese.", limit: 90)
        notes.append(note)
      }
      let reduced = notes.joined(separator: "\n")
      guard reduced.utf8.count < text.utf8.count else { throw ModelError.invalidReply }
      text = reduced
    }
  }

  private static func respond(to text: String, instructions: String, limit: Int) async throws -> String {
    try Task.checkCancellation()
    let session = LanguageModelSession(model: SystemLanguageModel.default, instructions: instructions)
    let reply = try await session.respond(to: text, options: GenerationOptions(
      temperature: 0, maximumResponseTokens: limit)).content.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !reply.isEmpty else { throw ModelError.invalidReply }
    return reply
  }

  private enum ModelError: Error { case invalidReply }

  static func chunks(of text: String) -> [String] {
    let budget = 2400
    var parts = [String]()
    var start = text.startIndex
    while start < text.endIndex {
      var end = start
      var sentenceEnd = start
      var bytes = 0
      while end < text.endIndex {
        let character = text[end]
        let size = character.utf8.count
        if bytes + size > budget && end > start { break }
        bytes += size
        end = text.index(after: end)
        if bytes >= budget / 2 && "。！？.!?\n".contains(character) { sentenceEnd = end }
      }
      if end < text.endIndex && sentenceEnd > start { end = sentenceEnd }
      parts.append(String(text[start..<end]))
      start = end
    }
    return parts
  }
}
