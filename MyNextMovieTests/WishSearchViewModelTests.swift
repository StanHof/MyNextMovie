import Testing

@testable import MyNextMovie

private let testYear = 2026

private let keanuFilters = MovieFilters(
    genreIds: [genreIdComedy],
    fromYear: 1990,
    toYear: 1999,
    people: ["Keanu Reeves"],
    keywords: [],
    title: ""
)

@MainActor
private func makeViewModel(
    parseWish: @escaping MovieWishParser = { _ in keanuFilters },
    searchByFilters: @escaping FilteredMovieSearch = { _ in testMovies },
    searchByText: @escaping MovieSearch = { _, _ in [] }
) -> WishSearchViewModel {
    return WishSearchViewModel(
        parseWish: parseWish,
        searchByFilters: searchByFilters,
        searchByText: searchByText,
        currentYear: testYear
    )
}

@MainActor
struct WishSearchViewModelTests {
    @Test func searchesWithTheFiltersOfTheModel() async {
        var receivedWish = ""
        var receivedFilters = noMovieFilters
        let viewModel = makeViewModel(
            parseWish: { wish in
                receivedWish = wish
                return keanuFilters
            },
            searchByFilters: { filters in
                receivedFilters = filters
                return testMovies
            }
        )
        viewModel.wish = "  something light with Keanu from the 90s \n"

        await viewModel.search()

        #expect(receivedWish == "something light with Keanu from the 90s")
        #expect(receivedFilters == keanuFilters)
        #expect(viewModel.filters == keanuFilters)
        #expect(viewModel.movies == testMovies)
        #expect(viewModel.state == .loaded)
        #expect(!viewModel.isPlainSearch)
    }

    @Test func checksTheModelAnswerBeforeSearching() async {
        var receivedFilters = noMovieFilters
        let wrongFilters = MovieFilters(
            genreIds: [genreIdComedy, 99999],
            fromYear: 1500,
            toYear: 1999,
            people: [" Keanu Reeves ", "keanu reeves"],
            keywords: [],
            title: ""
        )
        let viewModel = makeViewModel(
            parseWish: { _ in wrongFilters },
            searchByFilters: { filters in
                receivedFilters = filters
                return []
            }
        )
        viewModel.wish = "comedy with Keanu"

        await viewModel.search()

        #expect(receivedFilters.genreIds == [genreIdComedy])
        #expect(receivedFilters.fromYear == noYear)
        #expect(receivedFilters.toYear == 1999)
        #expect(receivedFilters.people == ["Keanu Reeves"])
    }

    @Test func fallsBackToTextSearchWhenTheModelFails() async {
        var receivedQuery = ""
        var receivedGenreId = genreIdAction
        var filteredSearchCount = 0
        let viewModel = makeViewModel(
            parseWish: { _ in throw NoConnection() },
            searchByFilters: { _ in
                filteredSearchCount += 1
                return []
            },
            searchByText: { query, genreId in
                receivedQuery = query
                receivedGenreId = genreId
                return testMovies
            }
        )
        viewModel.wish = "matrix"

        await viewModel.search()

        #expect(receivedQuery == "matrix")
        #expect(receivedGenreId == noGenreId)
        #expect(filteredSearchCount == 0)
        #expect(viewModel.movies == testMovies)
        #expect(viewModel.state == .loaded)
        #expect(viewModel.isPlainSearch)
        #expect(viewModel.plainSearchReason == "No connection")
        #expect(viewModel.filters == noMovieFilters)
    }

    @Test func fallsBackToTextSearchWithoutFilters() async {
        var textSearchCount = 0
        let onlyUnknownGenres = MovieFilters(
            genreIds: [99999],
            fromYear: noYear,
            toYear: noYear,
            people: [],
            keywords: [],
            title: ""
        )
        let viewModel = makeViewModel(
            parseWish: { _ in onlyUnknownGenres },
            searchByText: { _, _ in
                textSearchCount += 1
                return testMovies
            }
        )
        viewModel.wish = "matrix"

        await viewModel.search()

        #expect(textSearchCount == 1)
        #expect(viewModel.isPlainSearch)
        #expect(viewModel.plainSearchReason == noFiltersReason)
        #expect(viewModel.movies == testMovies)
    }

    @Test func showsErrorWhenTheMovieSearchFails() async {
        let viewModel = makeViewModel(searchByFilters: { _ in throw NoConnection() })
        viewModel.wish = "something light with Keanu"

        await viewModel.search()

        #expect(viewModel.state == .failed)
        #expect(viewModel.errorMessage == "No connection")
    }

    @Test func emptyWishDoesNothing() async {
        var parseCount = 0
        let viewModel = makeViewModel(parseWish: { _ in
            parseCount += 1
            return keanuFilters
        })
        viewModel.wish = "  \n "

        await viewModel.search()

        #expect(parseCount == 0)
        #expect(viewModel.state == .idle)
        #expect(!viewModel.canSearch)

        viewModel.wish = "matrix"
        #expect(viewModel.canSearch)
    }

    @Test func nextSearchForgetsThePlainSearchReason() async {
        var searchCount = 0
        let viewModel = makeViewModel(parseWish: { _ in
            searchCount += 1
            if searchCount == 1 {
                throw NoConnection()
            }
            return keanuFilters
        })
        viewModel.wish = "something light with Keanu"

        await viewModel.search()
        #expect(viewModel.isPlainSearch)

        await viewModel.search()
        #expect(!viewModel.isPlainSearch)
        #expect(viewModel.plainSearchReason.isEmpty)
        #expect(viewModel.filters == keanuFilters)
    }
}
