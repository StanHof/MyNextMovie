import Foundation
import Testing

@testable import MyNextMovie

private let testCurrentYear = 2026

/// Filters with only the given fields set.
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
struct MovieFiltersValidationTests {
    @Test func keepsValidFilters() {
        let filters = makeFilters(
            genreIds: [genreIdComedy, genreIdAction],
            fromYear: 1990,
            toYear: 1999,
            people: ["Keanu Reeves"],
            keywords: ["time travel"],
            title: "Speed"
        )

        #expect(validatedFilters(filters, currentYear: testCurrentYear) == filters)
    }

    @Test func dropsUnknownAndRepeatedGenres() {
        let filters = makeFilters(
            genreIds: [genreIdComedy, 99999, genreIdComedy, genreIdAction]
        )

        let checkedFilters = validatedFilters(filters, currentYear: testCurrentYear)

        #expect(checkedFilters.genreIds == [genreIdComedy, genreIdAction])
    }

    @Test func keepsAtMostThreeOfEach() {
        let filters = makeFilters(
            genreIds: [genreIdComedy, genreIdAction, genreIdDrama, genreIdHorror],
            people: ["A", "B", "C", "D"],
            keywords: ["one", "two", "three", "four"]
        )

        let checkedFilters = validatedFilters(filters, currentYear: testCurrentYear)

        #expect(checkedFilters.genreIds == [genreIdComedy, genreIdAction, genreIdDrama])
        #expect(checkedFilters.people == ["A", "B", "C"])
        #expect(checkedFilters.keywords == ["one", "two", "three"])
    }

    @Test func dropsYearsOutOfRange() {
        let tooOld = makeFilters(fromYear: earliestMovieYear - 1, toYear: 1999)
        let tooNew = makeFilters(fromYear: 1990, toYear: testCurrentYear + yearsAheadOfToday + 1)
        let lastYear = makeFilters(toYear: testCurrentYear + yearsAheadOfToday)

        let checkedTooOld = validatedFilters(tooOld, currentYear: testCurrentYear)
        let checkedTooNew = validatedFilters(tooNew, currentYear: testCurrentYear)
        let checkedLastYear = validatedFilters(lastYear, currentYear: testCurrentYear)

        #expect(checkedTooOld.fromYear == noYear)
        #expect(checkedTooOld.toYear == 1999)
        #expect(checkedTooNew.fromYear == 1990)
        #expect(checkedTooNew.toYear == noYear)
        #expect(checkedLastYear.toYear == testCurrentYear + yearsAheadOfToday)
    }

    @Test func swapsYearsInWrongOrder() {
        let filters = makeFilters(fromYear: 1999, toYear: 1990)

        let checkedFilters = validatedFilters(filters, currentYear: testCurrentYear)

        #expect(checkedFilters.fromYear == 1990)
        #expect(checkedFilters.toYear == 1999)
    }

    @Test func trimsAndDropsEmptyOrRepeatedNames() {
        let filters = makeFilters(
            people: ["  Keanu Reeves ", "", "keanu reeves", "   ", "Carrie-Anne Moss"],
            keywords: ["\ntime travel\n", "time travel"],
            title: "  Speed "
        )

        let checkedFilters = validatedFilters(filters, currentYear: testCurrentYear)

        #expect(checkedFilters.people == ["Keanu Reeves", "Carrie-Anne Moss"])
        #expect(checkedFilters.keywords == ["time travel"])
        #expect(checkedFilters.title == "Speed")
    }

    @Test func emptyFiltersHaveNoFilter() {
        #expect(!hasAnyFilter(noMovieFilters))
        #expect(validatedFilters(noMovieFilters, currentYear: testCurrentYear) == noMovieFilters)
        #expect(hasAnyFilter(makeFilters(fromYear: 1990)))
        #expect(hasAnyFilter(makeFilters(people: ["Keanu Reeves"])))
        #expect(hasAnyFilter(makeFilters(title: "Speed")))
    }

    @Test func onlyUnknownGenresLeaveNoFilter() {
        let filters = makeFilters(genreIds: [99999, 12345])

        let checkedFilters = validatedFilters(filters, currentYear: testCurrentYear)

        #expect(!hasAnyFilter(checkedFilters))
    }
}

@MainActor
struct MovieFiltersTextTests {
    @Test func summaryListsEveryFilter() {
        let filters = makeFilters(
            genreIds: [genreIdComedy, genreIdAction],
            fromYear: 1990,
            toYear: 1999,
            people: ["Keanu Reeves"],
            keywords: ["time travel"]
        )

        let expectedSummary =
            "Comedy \u{00B7} Action \u{00B7} 1990\u{2013}1999 \u{00B7} Keanu Reeves"
            + " \u{00B7} time travel"
        #expect(filtersSummary(filters) == expectedSummary)
        #expect(filtersSummary(noMovieFilters) == "")
    }

    @Test func yearRangeTextCoversEveryCase() {
        #expect(yearRangeText(fromYear: 1990, toYear: 1999) == "1990\u{2013}1999")
        #expect(yearRangeText(fromYear: 1990, toYear: noYear) == "1990 or later")
        #expect(yearRangeText(fromYear: noYear, toYear: 1999) == "up to 1999")
        #expect(yearRangeText(fromYear: 1999, toYear: 1999) == "1999")
        #expect(yearRangeText(fromYear: noYear, toYear: noYear) == "")
    }

    @Test func decodesAnswerOfTheFunction() throws {
        let answer = Data(
            #"""
            {"genreIds":[35],"fromYear":1990,"toYear":1999,
             "people":["Keanu Reeves"],"keywords":[],"title":""}
            """#.utf8)

        let filters = try JSONDecoder().decode(MovieFilters.self, from: answer)

        let expectedFilters = makeFilters(
            genreIds: [genreIdComedy],
            fromYear: 1990,
            toYear: 1999,
            people: ["Keanu Reeves"]
        )
        #expect(filters == expectedFilters)
    }

    @Test func errorAnswerShowsItsMessage() {
        let limitAnswer = Data(#"{"message":"You used all 50 AI searches of today."}"#.utf8)
        let message = functionErrorMessage(statusCode: 429, data: limitAnswer)
        #expect(message == "You used all 50 AI searches of today.")

        let otherMessage = functionErrorMessage(statusCode: 500, data: Data("oops".utf8))
        #expect(otherMessage.contains("500"))
    }
}

@MainActor
struct DiscoverRequestTests {
    @Test func withoutFiltersHasNoParameters() {
        let request = tmdbDiscoverRequest(noMovieFilters, personIds: [], keywordIds: [])

        #expect(request == TMDBRequest(path: tmdbPathDiscoverMovies, parameters: []))
    }

    @Test func anyGenreAndKeywordButEveryPerson() {
        let filters = makeFilters(genreIds: [genreIdComedy, genreIdDrama])

        let request = tmdbDiscoverRequest(filters, personIds: [6384, 1], keywordIds: [10, 20])

        #expect(request.path == tmdbPathDiscoverMovies)
        #expect(parameterValue(request, "with_genres") == "35|18")
        #expect(parameterValue(request, "with_people") == "6384,1")
        #expect(parameterValue(request, "with_keywords") == "10|20")
    }

    @Test func yearsCoverWholeYears() {
        let filters = makeFilters(fromYear: 1990, toYear: 1999)

        let request = tmdbDiscoverRequest(filters, personIds: [], keywordIds: [])

        #expect(parameterValue(request, "primary_release_date.gte") == "1990-01-01")
        #expect(parameterValue(request, "primary_release_date.lte") == "1999-12-31")
    }

    @Test func nameSearchSendsTheName() {
        let request = tmdbNameSearchRequest(path: tmdbPathSearchPeople, name: "Keanu Reeves")

        let expectedRequest = TMDBRequest(
            path: tmdbPathSearchPeople,
            parameters: [URLQueryItem(name: "query", value: "Keanu Reeves")]
        )
        #expect(request == expectedRequest)
    }

    @Test func firstIdIsTheBestMatch() throws {
        let twoResults = Data(#"{"results":[{"id":6384},{"id":1}]}"#.utf8)
        let noResults = Data(#"{"results":[]}"#.utf8)

        #expect(try decodeFirstTMDBId(twoResults) == 6384)
        #expect(try decodeFirstTMDBId(noResults) == noTMDBId)
    }
}

private func parameterValue(_ request: TMDBRequest, _ name: String) -> String? {
    for parameter in request.parameters where parameter.name == name {
        return parameter.value
    }
    return nil
}
