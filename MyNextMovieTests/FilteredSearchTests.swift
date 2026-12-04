import Foundation
import Testing

@testable import MyNextMovie

private let personPath = "/3/search/person"
private let keywordPath = "/3/search/keyword"
private let moviePath = "/3/search/movie"
private let discoverPath = "/3/discover/movie"

private let discoverAnswer = """
    {"results":[{"id":603,"title":"The Matrix","overview":"","release_date":"1999-03-31",
    "poster_path":null,"vote_average":8.2,"genre_ids":[28,878]}]}
    """

/// Stands in for TMDB: writes down every request and answers with ready JSON.
/// A class, so the closure given to the search and the test see the same data.
@MainActor
private final class FakeTMDB {
    var requests: [TMDBRequest] = []
    /// Answers by path and the name sent in `query`, e.g. "/3/search/person|Keanu Reeves".
    var answers: [String: String] = [:]
    var requestsAtOnce = 0
    var mostRequestsAtOnce = 0

    func fetch(_ request: TMDBRequest) async throws -> Data {
        requests.append(request)
        requestsAtOnce += 1
        mostRequestsAtOnce = max(mostRequestsAtOnce, requestsAtOnce)
        // Gives the other lookups the time to start before this one ends.
        await Task.yield()
        requestsAtOnce -= 1
        return Data(answer(for: request).utf8)
    }

    func answerPerson(_ name: String, id: Int) {
        answers[personPath + "|" + name] = #"{"results":[{"id":\#(id)}]}"#
    }

    func answerKeyword(_ name: String, id: Int) {
        answers[keywordPath + "|" + name] = #"{"results":[{"id":\#(id)}]}"#
    }

    var discoverRequests: [TMDBRequest] {
        var found: [TMDBRequest] = []
        for request in requests where request.path == discoverPath {
            found.append(request)
        }
        return found
    }

    private func answer(for request: TMDBRequest) -> String {
        let key = request.path + "|" + nameOf(request)
        if let ready = answers[key] {
            return ready
        }
        if request.path == discoverPath {
            return discoverAnswer
        }
        return #"{"results":[]}"#
    }

    private func nameOf(_ request: TMDBRequest) -> String {
        for parameter in request.parameters where parameter.name == "query" {
            return parameter.value ?? ""
        }
        return ""
    }
}

@MainActor
private func makeFilters(
    genreIds: [Int] = [],
    fromYear: Int = noYear,
    toYear: Int = noYear,
    people: [String] = [],
    keywords: [String] = [],
    title: String = ""
) -> MovieFilters {
    return MovieFilters(
        genreIds: genreIds,
        fromYear: fromYear,
        toYear: toYear,
        people: people,
        keywords: keywords,
        title: title
    )
}

@MainActor
struct FilteredSearchTests {
    @Test func namesBecomeIdsInOneDiscoverRequest() async throws {
        let tmdb = FakeTMDB()
        tmdb.answerPerson("Keanu Reeves", id: 6384)
        tmdb.answerKeyword("time travel", id: 4379)
        let filters = makeFilters(
            genreIds: [genreIdComedy],
            fromYear: 1990,
            toYear: 1999,
            people: ["Keanu Reeves"],
            keywords: ["time travel"]
        )

        let movies = try await searchMoviesByFilters(filters, fetch: tmdb.fetch)

        let expectedRequest = tmdbDiscoverRequest(filters, personIds: [6384], keywordIds: [4379])
        #expect(tmdb.discoverRequests == [expectedRequest])
        #expect(tmdb.requests.count == 3)
        #expect(movies.count == 1)
        #expect(movies.first?.title == "The Matrix")
    }

    @Test func looksUpEveryNameAtOnce() async throws {
        let tmdb = FakeTMDB()
        tmdb.answerPerson("Keanu Reeves", id: 6384)
        tmdb.answerPerson("Carrie-Anne Moss", id: 530)
        tmdb.answerKeyword("hacker", id: 1)
        let filters = makeFilters(
            people: ["Keanu Reeves", "Carrie-Anne Moss"],
            keywords: ["hacker"]
        )

        _ = try await searchMoviesByFilters(filters, fetch: tmdb.fetch)

        #expect(tmdb.mostRequestsAtOnce > 1)
        // The ids keep the order of the names, whichever answer came first.
        let expectedRequest = tmdbDiscoverRequest(filters, personIds: [6384, 530], keywordIds: [1])
        #expect(tmdb.discoverRequests == [expectedRequest])
    }

    @Test func unknownPersonFindsNothing() async throws {
        let tmdb = FakeTMDB()
        tmdb.answerPerson("Keanu Reeves", id: 6384)
        let filters = makeFilters(genreIds: [genreIdComedy], people: ["Keanu Reeves", "Nobody"])

        let movies = try await searchMoviesByFilters(filters, fetch: tmdb.fetch)

        #expect(movies.isEmpty)
        #expect(tmdb.discoverRequests.isEmpty)
    }

    @Test func onlyUnknownKeywordsFindNothing() async throws {
        let tmdb = FakeTMDB()
        let filters = makeFilters(keywords: ["something unknown"])

        let movies = try await searchMoviesByFilters(filters, fetch: tmdb.fetch)

        #expect(movies.isEmpty)
        #expect(tmdb.discoverRequests.isEmpty)
    }

    @Test func unknownKeywordNextToGenreStillSearches() async throws {
        let tmdb = FakeTMDB()
        let filters = makeFilters(genreIds: [genreIdComedy], keywords: ["something unknown"])

        let movies = try await searchMoviesByFilters(filters, fetch: tmdb.fetch)

        let expectedRequest = tmdbDiscoverRequest(filters, personIds: [], keywordIds: [])
        #expect(tmdb.discoverRequests == [expectedRequest])
        #expect(movies.count == 1)
    }

    @Test func titleSearchKeepsYearsAndGenres() async throws {
        let tmdb = FakeTMDB()
        tmdb.answers[moviePath + "|Matrix"] = """
            {"results":[
            {"id":603,"title":"The Matrix","overview":"","release_date":"1999-03-31",
             "poster_path":null,"vote_average":8.2,"genre_ids":[28,878]},
            {"id":604,"title":"The Matrix Reloaded","overview":"","release_date":"2003-05-15",
             "poster_path":null,"vote_average":7.0,"genre_ids":[28,878]},
            {"id":999,"title":"Matrix Party","overview":"","release_date":"2004-01-01",
             "poster_path":null,"vote_average":5.0,"genre_ids":[35]}
            ]}
            """
        let filters = makeFilters(
            genreIds: [genreIdAction], fromYear: 2000, title: "Matrix")

        let movies = try await searchMoviesByFilters(filters, fetch: tmdb.fetch)

        #expect(tmdb.requests.count == 1)
        #expect(tmdb.requests.first?.path == moviePath)
        #expect(movies.map(\.title) == ["The Matrix Reloaded"])
    }
}

@MainActor
struct MoviesMatchingFiltersTests {
    @Test func withoutGenresAndYearsAllMatch() {
        #expect(moviesMatchingFilters(testMovies, noMovieFilters) == testMovies)
    }

    @Test func anyOfTheGenresMatches() {
        let filters = makeFilters(genreIds: [genreIdAnimation, genreIdRomance])

        let foundMovies = moviesMatchingFilters(testMovies, filters)

        #expect(foundMovies.map(\.title) == ["Spirited Away", "Titanic"])
    }

    @Test func movieWithoutYearDoesNotMatchYears() {
        let unknownYear = Movie(
            id: 1,
            title: "Unknown Year",
            overview: "",
            releaseDate: "",
            posterPath: nil,
            voteAverage: 0,
            genreIds: []
        )

        #expect(moviesMatchingFilters([unknownYear], makeFilters(fromYear: 1990)).isEmpty)
        #expect(moviesMatchingFilters([unknownYear], makeFilters(toYear: 2020)).isEmpty)
        #expect(moviesMatchingFilters([unknownYear], noMovieFilters) == [unknownYear])
    }

    @Test func yearsIncludeBothEnds() {
        let filters = makeFilters(fromYear: 1997, toYear: 1999)

        let foundMovies = moviesMatchingFilters(testMovies, filters)

        #expect(foundMovies.map(\.title) == ["The Matrix", "Titanic"])
    }
}
