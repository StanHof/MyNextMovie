import Foundation

/// What an AI model understood from a sentence like "something light with Keanu from the 90s".
/// The model never names movies, only filters. TMDB finds the movies.
nonisolated struct MovieFilters: Codable, Equatable {
    let genreIds: [Int]
    let fromYear: Int  // noYear when there is no lower limit
    let toYear: Int
    let people: [String]
    let keywords: [String]
    let title: String
}

/// Stands for "no limit" in `fromYear` and `toYear`.
let noYear = 0

/// The oldest movie year the filters accept.
let earliestMovieYear = 1880

/// Movies are announced years before the premiere, so the newest accepted year is
/// the current year plus this many.
let yearsAheadOfToday = 5

/// A model may name many genres, people or keywords. Only the first ones are kept.
let maxFilterValues = 3

/// No filter at all.
let noMovieFilters = MovieFilters(
    genreIds: [],
    fromYear: noYear,
    toYear: noYear,
    people: [],
    keywords: [],
    title: ""
)

private let yearRangeSeparator = "\u{2013}"
private let filtersSeparator = " \u{00B7} "

// MARK: - Checking

/// The current year of the calendar.
func yearOfToday() -> Int {
    return Calendar.current.component(.year, from: Date.now)
}

/// Fixes the answer of a model: a model can name a genre TMDB does not have,
/// a year from the future or the same person twice.
/// - Genres only from `genreTable`, without repeats.
/// - Years from `earliestMovieYear` to `currentYear` plus `yearsAheadOfToday`, a year
///   outside the range becomes `noYear`. The lower year is `fromYear`.
/// - Names without spaces around, without empty and repeated ones.
/// - At most `maxFilterValues` genres, people and keywords.
func validatedFilters(_ filters: MovieFilters, currentYear: Int) -> MovieFilters {
    var fromYear = validatedYear(filters.fromYear, currentYear: currentYear)
    var toYear = validatedYear(filters.toYear, currentYear: currentYear)
    if fromYear != noYear && toYear != noYear && fromYear > toYear {
        swap(&fromYear, &toYear)
    }
    return MovieFilters(
        genreIds: validatedGenreIds(filters.genreIds),
        fromYear: fromYear,
        toYear: toYear,
        people: validatedNames(filters.people),
        keywords: validatedNames(filters.keywords),
        title: filters.title.trimmingCharacters(in: .whitespacesAndNewlines)
    )
}

private func validatedYear(_ year: Int, currentYear: Int) -> Int {
    if year < earliestMovieYear || year > currentYear + yearsAheadOfToday {
        return noYear
    }
    return year
}

private func validatedGenreIds(_ genreIds: [Int]) -> [Int] {
    var validIds: [Int] = []
    for genreId in genreIds {
        if validIds.count == maxFilterValues {
            break
        }
        if positionInGenreTable(genreId) != genreNotInTable && !validIds.contains(genreId) {
            validIds.append(genreId)
        }
    }
    return validIds
}

private func validatedNames(_ names: [String]) -> [String] {
    var validNames: [String] = []
    for name in names {
        if validNames.count == maxFilterValues {
            break
        }
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedName.isEmpty && !containsName(validNames, trimmedName) {
            validNames.append(trimmedName)
        }
    }
    return validNames
}

/// Whether the list has the name, ignoring case.
private func containsName(_ names: [String], _ searchedName: String) -> Bool {
    for name in names {
        if name.caseInsensitiveCompare(searchedName) == .orderedSame {
            return true
        }
    }
    return false
}

/// Whether at least one filter is set.
func hasAnyFilter(_ filters: MovieFilters) -> Bool {
    return !filters.genreIds.isEmpty
        || filters.fromYear != noYear
        || filters.toYear != noYear
        || !filters.people.isEmpty
        || !filters.keywords.isEmpty
        || !filters.title.isEmpty
}

// MARK: - Matching

/// Movies with any of the genres and with the premiere in the years.
/// No genres or no years match every movie. A movie without a release date
/// matches no years.
func moviesMatchingFilters(_ movies: [Movie], _ filters: MovieFilters) -> [Movie] {
    var matchingMovies: [Movie] = []
    for movie in movies {
        if matchesGenres(movie, filters) && matchesYears(movie, filters) {
            matchingMovies.append(movie)
        }
    }
    return matchingMovies
}

private func matchesGenres(_ movie: Movie, _ filters: MovieFilters) -> Bool {
    if filters.genreIds.isEmpty {
        return true
    }
    for genreId in filters.genreIds where movie.genreIds.contains(genreId) {
        return true
    }
    return false
}

private func matchesYears(_ movie: Movie, _ filters: MovieFilters) -> Bool {
    if filters.fromYear == noYear && filters.toYear == noYear {
        return true
    }
    guard let year = Int(releaseYear(movie)) else {
        return false
    }
    if filters.fromYear != noYear && year < filters.fromYear {
        return false
    }
    if filters.toYear != noYear && year > filters.toYear {
        return false
    }
    return true
}

// MARK: - Text

/// "Comedy · 1990–1999 · Keanu Reeves · time travel": every filter, shown above the results.
func filtersSummary(_ filters: MovieFilters) -> String {
    var parts: [String] = []
    for genreId in filters.genreIds {
        parts.append(genreName(genreId))
    }
    let years = yearRangeText(fromYear: filters.fromYear, toYear: filters.toYear)
    if !years.isEmpty {
        parts.append(years)
    }
    parts.append(contentsOf: filters.people)
    parts.append(contentsOf: filters.keywords)
    if !filters.title.isEmpty {
        parts.append(filters.title)
    }
    return parts.joined(separator: filtersSeparator)
}

/// "1990–1999", "1999" for one year, "1990 or later", "up to 1999", "" without years.
func yearRangeText(fromYear: Int, toYear: Int) -> String {
    if fromYear != noYear && toYear != noYear {
        if fromYear == toYear {
            return String(fromYear)
        }
        return String(fromYear) + yearRangeSeparator + String(toYear)
    }
    if fromYear != noYear {
        return "\(fromYear) or later"
    }
    if toYear != noYear {
        return "up to \(toYear)"
    }
    return ""
}
