import Testing
@testable import Runner

struct RunnerTests {
  @available(iOS 26, *)
  @Test func longTranscriptKeepsEveryCharacterIncludingTheFinalCorrection() {
    let sentence = String(repeating: "討論週五上線。", count: 40)
    let text = sentence + String(repeating: "👩🏽‍💻", count: 250) + sentence + "最後改為下週再評估。"
    let parts = CardTitleModel.chunks(of: text)
    #expect(parts.count > 1)
    #expect(parts.allSatisfy { !$0.isEmpty && $0.utf8.count <= 2400 })
    #expect(parts.joined() == text)
    #expect(parts.last?.hasSuffix("最後改為下週再評估。") == true)
  }
}
