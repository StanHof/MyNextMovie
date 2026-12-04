import Foundation
import SwiftData

// Parts of every TMDB address.
private let tmdbScheme = "https"
private let tmdbHost = "api.themoviedb.org"
private let tmdbPopularPath = "/3/movie/popular"
private let tmdbSearchPath = "/3/search/movie"
private let tmdbDiscoverPath = "/3/discover/movie"
private let tmdbMoviePath = "/3/movie/"
let tmdbPathDiscoverMovies = "/3/discover/movie"
let tmdbPathSearchPeople = "/3/search/person"
let tmdbPathSearchKeywords = "/3/search/keyword"

/// Stands for "TMDB does not know the name" and for "there is no result".
let noTMDBId = 0

// Query parameter names.
private let tmdbParameterAPIKey = "api_key"
private let tmdbParameterQuery = "query"
private let tmdbParameterGenres = "with_genres"
private let tmdbParameterAppendToResponse = "append_to_response"
private let tmdbParameterPeople = "with_people"
private let tmdbParameterKeywords = "with_keywords"
private let tmdbParameterReleasedFrom = "primary_release_date.gte"
private let tmdbParameterReleasedTo = "primary_release_date.lte"

/// In `with_genres` and `with_keywords` "|" means any of them, in `with_people` "," means all.
private let tmdbAnyOfSeparator = "|"
private let tmdbAllOfSeparator = ","
private let tmdbFirstDayOfYear = "-01-01"
private let tmdbLastDayOfYear = "-12-31"

/// Extra parts of the movie details, fetched in the same request as the details.
private let tmdbDetailsAppendedParts =
    "credits,videos,release_dates,watch/providers,recommendations"

let httpStatusOK = 200
let httpStatusUnauthorized = 401

let missingTMDBAPIKeyMessage = "Missing TMDB API key. Add it to Config/Secrets.xcconfig."
private let invalidTMDBAPIKeyMessage = "TMDB rejected the API key. Check Config/Secrets.xcconfig."
private let invalidTMDBAddressMessage = "Could not build the TMDB address."

// Keys of the responses kept on the device, see `fetchWithCacheFallback`.
let popularMoviesCacheKey = "popular"
let movieDetailsCacheKeyPrefix = "movie/"

/// One page of a movie list from TMDB.
nonisolated struct TMDBMoviePage: Decodable {
    let results: [Movie]
}

/// An error from TMDB, shown on the screen as `localizedDescription`.
nonisolated struct TMDBError: LocalizedError {
    let message: String

    var errorDescription: String? { message }
}

// MARK: - Addresses

/// Address of a TMDB request: the API key first, then `parameters`.
func tmdbURL(path: String, parameters: [URLQueryItem], apiKey: String) -> URL? {
    var components = URLComponents()
    components.scheme = tmdbScheme
    components.host = tmdbHost
    components.path = path
    components.queryItems = [URLQueryItem(name: tmdbParameterAPIKey, value: apiKey)] + parameters
    return components.url
}

func tmdbPopularURL(apiKey: String) -> URL? {
    return tmdbURL(path: tmdbPopularPath, parameters: [], apiKey: apiKey)
}

/// With a query the search endpoint, which cannot filter by genre.
/// Without one the discover endpoint, which lists movies of a genre.
func tmdbSearchURL(query: String, genreId: Int, apiKey: String) -> URL? {
    let trimmedQuery = query.trimmingCharacters(in: .whitespaces)
    if trimmedQuery.isEmpty {
        let genreParameter = URLQueryItem(name: tmdbParameterGenres, value: String(genreId))
        return tmdbURL(path: tmdbDiscoverPath, parameters: [genreParameter], apiKey: apiKey)
    }
    let queryParameter = URLQueryItem(name: tmdbParameterQuery, value: trimmedQuery)
    return tmdbURL(path: tmdbSearchPath, parameters: [queryParameter], apiKey: apiKey)
}

func tmdbMovieDetailsURL(movieId: Int, apiKey: String) -> URL? {
    let appendParameter = URLQueryItem(
        name: tmdbParameterAppendToResponse,
        value: tmdbDetailsAppendedParts
    )
    let path = tmdbMoviePath + String(movieId)
    return tmdbURL(path: path, parameters: [appendParameter], apiKey: apiKey)
}

// MARK: - Decoding

private func makeTMDBDecoder() -> JSONDecoder {
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    return decoder
}

func decodeTMDBMovies(_ data: Data) throws -> [Movie] {
    return try makeTMDBDecoder().decode(TMDBMoviePage.self, from: data).results
}

func decodeTMDBMovieDetails(_ data: Data) throws -> MovieDetails {
    return try makeTMDBDecoder().decode(MovieDetails.self, from: data)
}

// MARK: - Requests

/// Throws for every status other than 200. `URLSession` itself does not.
func checkTMDBResponse(_ response: URLResponse) throws {
    let statusCode = (response as? HTTPURLResponse)?.statusCode ?? httpStatusOK
    if statusCode == httpStatusUnauthorized {
        throw TMDBError(message: invalidTMDBAPIKeyMessage)
    }
    if statusCode != httpStatusOK {
        throw TMDBError(message: "TMDB answered with status \(statusCode).")
    }
}

/// The key from `Config/Secrets.xcconfig`, or an error that tells where to put it.
private func requireTMDBAPIKey() throws -> String {
    let apiKey = tmdbAPIKey()
    if apiKey.isEmpty {
        throw TMDBError(message: missingTMDBAPIKeyMessage)
    }
    return apiKey
}

/// Sends the request, checks the status and returns the body. Every TMDB request goes through here.
private func fetchTMDBData(_ address: URL?) async throws -> Data {
    guard let address else {
        throw TMDBError(message: invalidTMDBAddressMessage)
    }
    let (data, response) = try await URLSession.shared.data(from: address)
    try checkTMDBResponse(response)
    return data
}

/// A `MovieLoader` that asks TMDB for the popular movies.
func fetchPopularMovies() async throws -> [Movie] {
    let apiKey = try requireTMDBAPIKey()
    let data = try await fetchTMDBData(tmdbPopularURL(apiKey: apiKey))
    return try decodeTMDBMovies(data)
}

/// A `MovieSearch` that asks TMDB. The search endpoint ignores the genre,
/// so the result is filtered by genre here.
func searchTMDBMovies(query: String, genreId: Int) async throws -> [Movie] {
    let apiKey = try requireTMDBAPIKey()
    let trimmedQuery = query.trimmingCharacters(in: .whitespaces)
    let address = tmdbSearchURL(query: trimmedQuery, genreId: genreId, apiKey: apiKey)
    let foundMovies = try decodeTMDBMovies(try await fetchTMDBData(address))
    return filterMovies(foundMovies, query: "", genreId: genreId)
}

/// A `MovieDetailsLoader` that asks TMDB.
func fetchMovieDetails(movieId: Int) async throws -> MovieDetails {
    let apiKey = try requireTMDBAPIKey()
    let data = try await fetchTMDBData(tmdbMovieDetailsURL(movieId: movieId, apiKey: apiKey))
    return try decodeTMDBMovieDetails(data)
}

// MARK: - Requests with the cache

/// Like `fetchPopularMovies`, but keeps the last answer and shows it when the request fails.
func loadPopularMovies(cache: ModelContext) async throws -> [Movie] {
    let data = try await fetchWithCacheFallback(cache, key: popularMoviesCacheKey) {
        let apiKey = try requireTMDBAPIKey()
        return try await fetchTMDBData(tmdbPopularURL(apiKey: apiKey))
    }
    return try decodeTMDBMovies(data)
}

/// Like `fetchMovieDetails`, but keeps the last answer and shows it when the request fails.
func loadTMDBMovieDetails(movieId: Int, cache: ModelContext) async throws -> MovieDetails {
    let cacheKey = movieDetailsCacheKeyPrefix + String(movieId)
    let data = try await fetchWithCacheFallback(cache, key: cacheKey) {
        let apiKey = try requireTMDBAPIKey()
        return try await fetchTMDBData(tmdbMovieDetailsURL(movieId: movieId, apiKey: apiKey))
    }
    return try decodeTMDBMovieDetails(data)
}

// MARK: - Search by filters

/// A request as data: the path and the parameters, without the API key.
/// Tests compare it, no network needed.
nonisolated struct TMDBRequest: Equatable {
    let path: String
    let parameters: [URLQueryItem]
}

/// Sends a `TMDBRequest` and returns the body. The app passes `fetchTMDBRequest`,
/// tests pass a function with ready answers.
typealias TMDBFetch =
    @MainActor (_ request: TMDBRequest) async throws -> Data

func fetchTMDBRequest(_ request: TMDBRequest) async throws
    -> Data
{
    let apiKey = try requireTMDBAPIKey()
    let address = tmdbURL(
        path: request.path,
        parameters: request.parameters, apiKey: apiKey)
    return try await fetchTMDBData(address)
}

/// Id of a person or a keyword, from the first of the results.
private nonisolated struct TMDBNamedResult: Decodable {
    let id: Int
}

private nonisolated struct TMDBNamePage: Decodable {
    let results: [TMDBNamedResult]
}

/// The request to `/discover/movie`. The filters and the ids found for the names:
/// - any of the genres and keywords, every person,
/// - the years as whole years: from 1 January to 31 December.
/// No filter, no parameter. Without parameters TMDB returns the popular movies.
func tmdbDiscoverRequest(_ filters: MovieFilters, personIds: [Int], keywordIds: [Int])
    -> TMDBRequest
{
    var parameters: [URLQueryItem] = []
    if !filters.genreIds.isEmpty {
        let genres = joinedIds(filters.genreIds, separator: tmdbAnyOfSeparator)
        parameters.append(URLQueryItem(name: tmdbParameterGenres, value: genres))
    }
    if filters.fromYear != noYear {
        let firstDay = String(filters.fromYear) + tmdbFirstDayOfYear
        parameters.append(URLQueryItem(name: tmdbParameterReleasedFrom, value: firstDay))
    }
    if filters.toYear != noYear {
        let lastDay = String(filters.toYear) + tmdbLastDayOfYear
        parameters.append(URLQueryItem(name: tmdbParameterReleasedTo, value: lastDay))
    }
    if !personIds.isEmpty {
        let people = joinedIds(personIds, separator: tmdbAllOfSeparator)
        parameters.append(URLQueryItem(name: tmdbParameterPeople, value: people))
    }
    if !keywordIds.isEmpty {
        let keywords = joinedIds(keywordIds, separator: tmdbAnyOfSeparator)
        parameters.append(URLQueryItem(name: tmdbParameterKeywords, value: keywords))
    }
    return TMDBRequest(path: tmdbPathDiscoverMovies, parameters: parameters)
}

private func joinedIds(_ ids: [Int], separator: String) -> String {
    var idTexts: [String] = []
    for id in ids {
        idTexts.append(String(id))
    }
    return idTexts.joined(separator: separator)
}

/// Searches a person (`tmdbPathSearchPeople`), a keyword (`tmdbPathSearchKeywords`)
/// or a movie title (`/3/search/movie`) by name.
func tmdbNameSearchRequest(path: String, name: String) -> TMDBRequest {
    let queryParameter = URLQueryItem(name: tmdbParameterQuery, value: name)
    return TMDBRequest(path: path, parameters: [queryParameter])
}

/// Id of the first result, the best match. `noTMDBId` when there are no results.
func decodeFirstTMDBId(_ data: Data) throws -> Int {
    let page = try JSONDecoder().decode(TMDBNamePage.self, from: data)
    return page.results.first?.id ?? noTMDBId
}

/// A `FilteredMovieSearch` that asks TMDB.
func searchTMDBMoviesByFilters(_ filters: MovieFilters) async throws -> [Movie] {
    return try await searchMoviesByFilters(filters, fetch: fetchTMDBRequest)
}

/// Finds movies for filters:
/// 1. With a title: searches the title, then keeps the movies with the genres and years.
/// 2. Without a title: looks up the ids of all people and keywords at once.
/// 3. An unknown person: no movies, because every person has to be in the movie.
/// 4. No filter left, e.g. only unknown keywords: no movies. Discover without filters
///    returns the popular movies, which is not an answer to the sentence.
/// 5. Otherwise one discover request. An unknown keyword is left out.
func searchMoviesByFilters(_ filters: MovieFilters, fetch: @escaping TMDBFetch) async throws
    -> [Movie]
{
    if !filters.title.isEmpty {
        let request = tmdbNameSearchRequest(path: tmdbSearchPath, name: filters.title)
        let titleMovies = try decodeTMDBMovies(await fetch(request))
        return moviesMatchingFilters(titleMovies, filters)
    }
    async let foundPersonIds = lookUpTMDBIds(
        path: tmdbPathSearchPeople, names: filters.people, fetch: fetch)
    async let foundKeywordIds = lookUpTMDBIds(
        path: tmdbPathSearchKeywords, names: filters.keywords, fetch: fetch)
    let personIds = try await foundPersonIds
    let keywordIds = knownIds(try await foundKeywordIds)
    if personIds.contains(noTMDBId) {
        return []
    }
    let hasYears = filters.fromYear != noYear || filters.toYear != noYear
    if filters.genreIds.isEmpty && !hasYears && personIds.isEmpty && keywordIds.isEmpty {
        return []
    }
    let request = tmdbDiscoverRequest(filters, personIds: personIds, keywordIds: keywordIds)
    return try decodeTMDBMovies(await fetch(request))
}

/// The id of every name, in the same order, `noTMDBId` for an unknown name.
/// All names are searched at the same time.
private func lookUpTMDBIds(path: String, names: [String], fetch: @escaping TMDBFetch)
    async throws -> [Int]
{
    return try await withThrowingTaskGroup(of: (Int, Int).self) { group in
        for (position, name) in names.enumerated() {
            group.addTask { @MainActor in
                let request = tmdbNameSearchRequest(path: path, name: name)
                let data = try await fetch(request)
                return (position, try decodeFirstTMDBId(data))
            }
        }
        var ids = [Int](repeating: noTMDBId, count: names.count)
        for try await (position, id) in group {
            ids[position] = id
        }
        return ids
    }
}

private func knownIds(_ ids: [Int]) -> [Int] {
    var foundIds: [Int] = []
    for id in ids where id != noTMDBId {
        foundIds.append(id)
    }
    return foundIds
}
