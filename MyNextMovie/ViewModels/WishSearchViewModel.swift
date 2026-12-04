import Foundation
import Observation

let noFiltersReason = "The AI found no filters in your sentence."

/// Searches movies by a sentence ("something light with Keanu from the 90s").
/// A model turns the sentence into filters, TMDB finds the movies.
/// When the model fails or finds no filters, the sentence is searched like a title.
/// A class only because SwiftUI's @Observable requires one.
@Observable
final class WishSearchViewModel {
    var wish = ""
    private(set) var state = LoadState.idle
    private(set) var movies: [Movie] = []
    private(set) var errorMessage = ""
    /// The filters of the last search, `noMovieFilters` after a plain search.
    private(set) var filters = noMovieFilters
    /// Why the last search was a plain text search, "" when the filters were used.
    private(set) var plainSearchReason = ""

    private let parseWish: MovieWishParser
    private let searchByFilters: FilteredMovieSearch
    private let searchByText: MovieSearch
    private let currentYear: Int

    init(
        parseWish: @escaping MovieWishParser,
        searchByFilters: @escaping FilteredMovieSearch,
        searchByText: @escaping MovieSearch,
        currentYear: Int = yearOfToday()
    ) {
        self.parseWish = parseWish
        self.searchByFilters = searchByFilters
        self.searchByText = searchByText
        self.currentYear = currentYear
    }

    var isPlainSearch: Bool {
        return !plainSearchReason.isEmpty
    }

    var canSearch: Bool {
        return !trimmedWish.isEmpty && state != .loading
    }

    private var trimmedWish: String {
        return wish.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func search() async {
        let searchedWish = trimmedWish
        if searchedWish.isEmpty {
            return
        }
        state = .loading
        plainSearchReason = ""
        filters = noMovieFilters
        do {
            let foundFilters = await askModel(searchedWish)
            if plainSearchReason.isEmpty {
                filters = foundFilters
                movies = try await searchByFilters(foundFilters)
            } else {
                movies = try await searchByText(searchedWish, noGenreId)
            }
            state = .loaded
        } catch {
            errorMessage = error.localizedDescription
            state = .failed
        }
    }

    /// The checked filters of the model. When the model fails or finds no filter,
    /// `plainSearchReason` says why and the result is `noMovieFilters`.
    private func askModel(_ searchedWish: String) async -> MovieFilters {
        do {
            let answer = try await parseWish(searchedWish)
            let checkedFilters = validatedFilters(answer, currentYear: currentYear)
            if !hasAnyFilter(checkedFilters) {
                plainSearchReason = noFiltersReason
                return noMovieFilters
            }
            return checkedFilters
        } catch {
            plainSearchReason = error.localizedDescription
            return noMovieFilters
        }
    }
}
