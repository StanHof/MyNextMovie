import SwiftData
import SwiftUI

/// How long to wait after the last keystroke before searching.
private let searchDelayAfterTyping = Duration.milliseconds(300)

private let searchInputKeySeparator = "|"

/// A longer sentence is cut, the model needs no more and the function refuses it.
private let maxWishLength = 200

struct SearchView: View {
    @State private var viewModel: SearchViewModel
    @State private var wishViewModel: WishSearchViewModel
    @State private var isShowingAIResults = false
    private let loadDetails: MovieDetailsLoader

    @Environment(\.modelContext) private var modelContext

    init(
        viewModel: SearchViewModel,
        wishViewModel: WishSearchViewModel,
        loadDetails: @escaping MovieDetailsLoader
    ) {
        _viewModel = State(initialValue: viewModel)
        _wishViewModel = State(initialValue: wishViewModel)
        self.loadDetails = loadDetails
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                genreFilter
                askAIBar
                content.frame(maxHeight: .infinity)
            }
            .navigationTitle("Search")
            .searchable(text: $viewModel.query, prompt: "Title or keyword")
            .onSubmit(of: .search, askAI)
            .onChange(of: viewModel.query) {
                isShowingAIResults = false
            }
            .onChange(of: viewModel.selectedGenreId) {
                isShowingAIResults = false
            }
            .navigationDestination(for: Movie.self) { movie in detailView(movie) }
            .task(id: searchInputKey(viewModel.query, viewModel.selectedGenreId)) {
                await searchAfterPause()
            }
        }
    }

    private func detailView(_ movie: Movie) -> some View {
        return MovieDetailView(movie: movie, loadDetails: loadDetails)
    }

    private var genreFilter: some View {
        GenreFilter(selectedGenreId: viewModel.selectedGenreId, toggleGenre: viewModel.toggleGenre)
    }

    /// The "Ask AI" button when there is a sentence, the filters of the AI above its results.
    @ViewBuilder
    private var askAIBar: some View {
        if isShowingAIResults {
            Text(wishLine)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal)
                .padding(.bottom, spacingSmall)
        } else if !viewModel.query.trimmingCharacters(in: .whitespaces).isEmpty {
            Button(action: askAI) {
                Label("Ask AI", systemImage: symbolNameWish)
            }
            .buttonStyle(.bordered)
            .padding(.bottom, spacingSmall)
        }
    }

    /// The filters the AI understood, or why the sentence was searched like a title.
    private var wishLine: String {
        if wishViewModel.isPlainSearch {
            return wishViewModel.plainSearchReason
        }
        return filtersSummary(wishViewModel.filters)
    }

    @ViewBuilder
    private var content: some View {
        if isShowingAIResults {
            wishContent
        } else {
            searchContent
        }
    }

    @ViewBuilder
    private var wishContent: some View {
        switch wishViewModel.state {
        case .idle, .loading:
            ProgressView()
        case .loaded:
            SearchResults(movies: wishViewModel.movies, query: wishViewModel.wish)
        case .failed:
            ErrorView(title: "Search failed", message: wishViewModel.errorMessage) {
                Task { await wishViewModel.search() }
            }
        }
    }

    @ViewBuilder
    private var searchContent: some View {
        switch viewModel.state {
        case .idle:
            SearchStartView(selectQuery: selectQuery)
        case .loading:
            ProgressView()
        case .loaded:
            SearchResults(movies: viewModel.movies, query: viewModel.query)
        case .failed:
            ErrorView(title: "Search failed", message: viewModel.errorMessage) {
                Task { await viewModel.search() }
            }
        }
    }

    /// Waits until the user stops typing. Every keystroke cancels the previous wait.
    private func searchAfterPause() async {
        try? await Task.sleep(for: searchDelayAfterTyping)
        if Task.isCancelled {
            return
        }
        await viewModel.search()
    }

    /// Searches the sentence with the AI. The button and the search key do the same.
    private func askAI() {
        if viewModel.query.trimmingCharacters(in: .whitespaces).isEmpty {
            return
        }
        recordCurrentSearch()
        wishViewModel.wish = String(viewModel.query.prefix(maxWishLength))
        isShowingAIResults = true
        Task { await wishViewModel.search() }
    }

    /// Only a search the user submits with Return goes to the history, not every keystroke.
    private func recordCurrentSearch() {
        recordSearch(modelContext, query: viewModel.query, now: Date.now)
    }

    /// A tapped entry of the history searches again.
    private func selectQuery(_ query: String) {
        viewModel.query = query
        recordSearch(modelContext, query: query, now: Date.now)
    }
}

/// Changes whenever the search input changes, which restarts the search task.
private func searchInputKey(_ query: String, _ selectedGenreId: Int) -> String {
    return String(selectedGenreId) + searchInputKeySeparator + query
}

/// Every genre from `genreTable` as a chip in one row that scrolls sideways.
/// Tapping a chip selects its genre, tapping it again clears the selection.
private struct GenreFilter: View {
    let selectedGenreId: Int
    let toggleGenre: (Int) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: spacingSmall) {
                ForEach(genreTable) { genre in genreFilterChip(genre.id) }
            }
            .padding(.horizontal)
            .padding(.vertical, spacingSmall)
        }
    }

    private func genreFilterChip(_ genreId: Int) -> some View {
        Button {
            toggleGenre(genreId)
        } label: {
            GenreChip(genreId: genreId, isSelected: genreId == selectedGenreId)
        }
        .buttonStyle(.plain)
    }
}

/// Before the first search: the recent searches, or a hint when there are none.
private struct SearchStartView: View {
    let selectQuery: (String) -> Void

    @Query(sort: \SearchHistoryEntry.searchedAt, order: .reverse)
    private var recentEntries: [SearchHistoryEntry]
    @Environment(\.modelContext) private var modelContext

    var body: some View {
        if recentEntries.isEmpty {
            ContentUnavailableView(
                "Find a movie",
                systemImage: symbolNameSearch,
                description: Text("Search by title or keyword, or pick a genre.")
            )
        } else {
            historyList
        }
    }

    private var historyList: some View {
        List {
            Section {
                ForEach(recentEntries) { entry in historyRow(entry.query) }
            } header: {
                historyHeader
            }
        }
        .listStyle(.plain)
    }

    private var historyHeader: some View {
        HStack {
            Text("Recent Searches")
            Spacer()
            Button("Clear") { clearSearchHistory(modelContext) }
                .font(.subheadline)
        }
    }

    private func historyRow(_ query: String) -> some View {
        Button {
            selectQuery(query)
        } label: {
            Label(query, systemImage: symbolNameSearchHistory)
        }
        .foregroundStyle(.primary)
    }
}

#Preview {
    SearchView(
        viewModel: SearchViewModel(searchMovies: searchTMDBMovies),
        wishViewModel: WishSearchViewModel(
            parseWish: parseWishWithAI,
            searchByFilters: searchTMDBMoviesByFilters,
            searchByText: searchTMDBMovies
        ),
        loadDetails: fetchMovieDetails
    )
    .modelContainer(for: storedModelTypes, inMemory: true)
}
