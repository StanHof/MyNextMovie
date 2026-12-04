import Foundation

// Path B of lab 7: the app asks a model running on this Mac (llama-server from llama.cpp)
// instead of the `movie-filters` function in Supabase. Works in the simulator only,
// because on an iPhone 127.0.0.1 is the phone itself.

let localModelChatPath = "/v1/chat/completions"
let localModelMaxAnswerTokens = 300
let localModelTimeoutSeconds = 30.0

let localModelNotRunningMessage = "The local model is not running. Start llama-server."
let localModelTimeoutMessage = "The local model took too long to answer. Try again."
private let localModelMissingAddressMessage =
    "Missing local model address. Set LOCAL_MODEL_URL in Config/Secrets.xcconfig."
private let localModelNoAnswerMessage = "The local model sent no answer."
private let localModelNoFiltersMessage = "The local model did not answer with filters."

private let httpMethodPost = "POST"
private let httpHeaderContentType = "Content-Type"
private let contentTypeJSON = "application/json"
private let localModelSchemaName = "movie_filters"

/// The parts of the llama-server answer the app needs: `choices[0].message.content`.
nonisolated struct ChatCompletion: Decodable {
    let choices: [ChatChoice]
}

nonisolated struct ChatChoice: Decodable {
    let message: ChatMessage
}

nonisolated struct ChatMessage: Decodable {
    let content: String
}

/// An error of the local model, shown on the screen as `localizedDescription`.
nonisolated struct LocalModelError: LocalizedError {
    let message: String

    var errorDescription: String? { message }
}

// MARK: - Request

/// Tells the model what to do. The same text as `instructions` in
/// supabase/functions/movie-filters/index.ts, with the genres of `genreTable`.
func localModelInstructions() -> String {
    var genreLines: [String] = []
    for genre in genreTable {
        genreLines.append("\(genre.id) \(genre.name)")
    }
    return """
        You turn a movie wish into search filters for TMDB. The wish can be in any language.
        Answer only with JSON that follows the schema. Never name movies the wish does not name.

        Fields:
        - genreIds: ids from the genre list below, at most 3. \
        Light, funny or feel-good means Comedy.
        - fromYear, toYear: release years. 0 means no limit. \
        "from the 90s" means fromYear 1990 and toYear 1999. \
        Use 0 when the wish says nothing about years.
        - people: names of actors or directors, in English spelling, at most 3.
        - keywords: short English topics such as "time travel", at most 3. \
        Only topics the wish asks for.
        - title: only when the wish names one specific movie. Otherwise an empty string.

        Leave a field empty ([], 0 or "") when the wish says nothing about it.

        Genres:
        \(genreLines.joined(separator: "\n"))
        """
}

/// JSON Schema of `MovieFilters`, the same as `filtersSchema` in
/// supabase/functions/movie-filters/index.ts. The server must answer with this shape.
let movieFiltersSchema = """
    {
      "type": "object",
      "properties": {
        "genreIds": { "type": "array", "items": { "type": "integer" } },
        "fromYear": { "type": "integer" },
        "toYear": { "type": "integer" },
        "people": { "type": "array", "items": { "type": "string" } },
        "keywords": { "type": "array", "items": { "type": "string" } },
        "title": { "type": "string" }
      },
      "required": ["genreIds", "fromYear", "toYear", "people", "keywords", "title"],
      "additionalProperties": false
    }
    """

/// The JSON of the request to `/v1/chat/completions`: the instructions as the system
/// message, the wish as the user message, temperature 0 and the schema of the answer.
func localModelRequestBody(wish: String) throws -> Data {
    let schemaData = Data(movieFiltersSchema.utf8)
    let schema = try JSONSerialization.jsonObject(with: schemaData)
    let body: [String: Any] = [
        "temperature": 0,
        "max_tokens": localModelMaxAnswerTokens,
        "messages": [
            ["role": "system", "content": localModelInstructions()],
            ["role": "user", "content": wish],
        ],
        "response_format": [
            "type": "json_schema",
            "json_schema": [
                "name": localModelSchemaName,
                "strict": true,
                "schema": schema,
            ],
        ],
    ]
    return try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
}

// MARK: - Answer

/// The filters from the text of the first choice. Throws `LocalModelError`
/// when there is no choice or the text is not the JSON of `MovieFilters`.
func decodeLocalModelFilters(_ data: Data) throws -> MovieFilters {
    guard let completion = try? JSONDecoder().decode(ChatCompletion.self, from: data),
        let choice = completion.choices.first
    else {
        throw LocalModelError(message: localModelNoAnswerMessage)
    }
    let contentData = Data(choice.message.content.utf8)
    guard let filters = try? JSONDecoder().decode(MovieFilters.self, from: contentData) else {
        throw LocalModelError(message: localModelNoFiltersMessage)
    }
    return filters
}

/// What to tell when the server did not answer: a timeout means it works but is slow,
/// everything else means it is not running.
func localModelConnectionMessage(_ error: Error) -> String {
    if (error as? URLError)?.code == .timedOut {
        return localModelTimeoutMessage
    }
    return localModelNotRunningMessage
}

// MARK: - Parsers

/// A `MovieWishParser` that asks llama-server on this Mac.
func parseWishWithLocalModel(_ wish: String) async throws -> MovieFilters {
    guard let address = URL(string: localModelURL() + localModelChatPath),
        address.host() != nil
    else {
        throw LocalModelError(message: localModelMissingAddressMessage)
    }
    var request = URLRequest(url: address, timeoutInterval: localModelTimeoutSeconds)
    request.httpMethod = httpMethodPost
    request.setValue(contentTypeJSON, forHTTPHeaderField: httpHeaderContentType)
    request.httpBody = try localModelRequestBody(wish: wish)

    let data: Data
    let response: URLResponse
    do {
        (data, response) = try await URLSession.shared.data(for: request)
    } catch let error as URLError where error.code == .cancelled {
        throw error
    } catch {
        throw LocalModelError(message: localModelConnectionMessage(error))
    }
    let statusCode = (response as? HTTPURLResponse)?.statusCode ?? httpStatusOK
    if statusCode != httpStatusOK {
        throw LocalModelError(message: "The local model answered with status \(statusCode).")
    }
    return try decodeLocalModelFilters(data)
}

/// Both paths at once: the local model when `LOCAL_MODEL_URL` is set,
/// otherwise the function in Supabase.
func chosenWishParser() -> MovieWishParser {
    if localModelURL().isEmpty {
        return parseWishWithAI
    }
    return parseWishWithLocalModel
}
