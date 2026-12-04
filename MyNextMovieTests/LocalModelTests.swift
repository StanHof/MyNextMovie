import Foundation
import Testing

@testable import MyNextMovie

/// What llama-server answers: the text of the model is in `choices[0].message.content`.
private func chatAnswer(content: String) throws -> Data {
    let message: [String: Any] = ["role": "assistant", "content": content]
    let answer: [String: Any] = ["choices": [["index": 0, "message": message]]]
    return try JSONSerialization.data(withJSONObject: answer)
}

@MainActor
struct LocalModelTests {
    @Test func decodesFiltersFromTheChatAnswer() throws {
        let content = """
            {"genreIds":[35],"fromYear":1990,"toYear":1999,\
            "people":["Keanu Reeves"],"keywords":[],"title":""}
            """

        let filters = try decodeLocalModelFilters(try chatAnswer(content: content))

        let expectedFilters = MovieFilters(
            genreIds: [genreIdComedy],
            fromYear: 1990,
            toYear: 1999,
            people: ["Keanu Reeves"],
            keywords: [],
            title: ""
        )
        #expect(filters == expectedFilters)
    }

    @Test func answerWithoutFiltersIsAnError() throws {
        let answer = try chatAnswer(content: "Sorry, I can not help with that.")

        #expect(throws: LocalModelError.self) {
            try decodeLocalModelFilters(answer)
        }
    }

    @Test func answerWithoutChoicesIsAnError() {
        let answers = [#"{"choices":[]}"#, #"{"error":"model not loaded"}"#, "not JSON"]

        for answer in answers {
            #expect(throws: LocalModelError.self) {
                try decodeLocalModelFilters(Data(answer.utf8))
            }
        }
    }

    @Test func timeoutIsNotAStoppedServer() {
        let timeoutMessage = localModelConnectionMessage(URLError(.timedOut))
        let stoppedMessage = localModelConnectionMessage(URLError(.cannotConnectToHost))

        #expect(timeoutMessage == "The local model took too long to answer. Try again.")
        #expect(stoppedMessage == "The local model is not running. Start llama-server.")
    }

    @Test func requestSendsTheWishAndTheSchema() throws {
        let body = try localModelRequestBody(wish: "something light with Keanu")

        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(json["temperature"] as? Int == 0)
        #expect(json["max_tokens"] as? Int == localModelMaxAnswerTokens)
        let messages = try #require(json["messages"] as? [[String: String]])
        #expect(messages.count == 2)
        #expect(messages[0]["role"] == "system")
        #expect(messages[0]["content"] == localModelInstructions())
        #expect(messages[1]["role"] == "user")
        #expect(messages[1]["content"] == "something light with Keanu")
        let format = try #require(json["response_format"] as? [String: Any])
        #expect(format["type"] as? String == "json_schema")
        let jsonSchema = try #require(format["json_schema"] as? [String: Any])
        let schema = try #require(jsonSchema["schema"] as? [String: Any])
        let properties = try #require(schema["properties"] as? [String: Any])
        let expectedKeys: Set<String> = [
            "genreIds", "fromYear", "toYear", "people", "keywords", "title",
        ]
        #expect(Set(properties.keys) == expectedKeys)
    }

    @Test func instructionsListEveryGenre() {
        let instructions = localModelInstructions()

        for genre in genreTable {
            #expect(instructions.contains("\(genre.id) \(genre.name)"))
        }
        #expect(instructions.contains("35 Comedy"))
    }
}
