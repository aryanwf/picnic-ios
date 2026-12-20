import SwiftData
import SwiftUI

/// Semantic search & Swipe by vibe (spec N3): on-device Vision labels + OCR text + dates.
/// "dog", "beach 2021", "receipt", "snow december". Results can become a swipe deck.
struct SearchView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var modelContext

    @State private var text: String
    @State private var index: [AnalyzedAsset] = []
    @State private var isIndexLoaded = false
    @State private var suggestions: [String] = []
    @State private var results: [String] = []
    @State private var isSearching = false
    @FocusState private var isFieldFocused: Bool

    private var monitor: AnalysisMonitor { AnalysisMonitor.shared }
    private var query: PhotoSearchQuery { PhotoSearchQuery(text) }

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 3), count: 3)

    init(initialQuery: String = "") {
        _text = State(initialValue: initialQuery)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                VStack(alignment: .leading, spacing: Spacing.md) {
                    Text("Search")
                        .picnicDisplay(44)
                    searchField
                    chips
                }
                .padding(.horizontal, Spacing.screen)

                if query.isEmpty {
                    idleContent
                        .padding(.horizontal, Spacing.screen)
                } else {
                    resultsContent
                }
            }
            .padding(.vertical, Spacing.md)
        }
        .scrollDismissesKeyboard(.interactively)
        .picnicBackground()
        .navigationTitle("Search")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: monitor.dataRevision) { await loadIndex() }
        .task(id: "\(text)|\(index.count)|\(monitor.dataRevision)") { await runSearch() }
    }

    // MARK: Pieces

    private var searchField: some View {
        HStack(spacing: Spacing.sm) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(PicnicColor.textSecondary)
            TextField("Dog, beach 2021, receipt…", text: $text)
                .font(PicnicFont.body)
                .foregroundStyle(PicnicColor.textPrimary)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($isFieldFocused)
            if isSearching {
                ProgressView().controlSize(.small).tint(PicnicColor.lime)
            }
            if !text.isEmpty {
                Button {
                    Haptics.selection()
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(PicnicColor.textTertiary)
                }
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.vertical, 14)
        .padding(.horizontal, Spacing.md)
        .glassCapsule()
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Spacing.xs) {
                ForEach(suggestions, id: \.self) { suggestion in
                    Button {
                        Haptics.selection()
                        text = suggestion
                        isFieldFocused = false
                    } label: {
                        Text(suggestion.capitalized)
                    }
                    .buttonStyle(.picnicChip(selected: text.lowercased() == suggestion.lowercased()))
                }
            }
            .padding(.vertical, 2)
        }
        .scrollClipDisabled()
    }

    @ViewBuilder
    private var idleContent: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            if smartAnalysisNeeded {
                AnalysisProgressCard()
            }
            GlassCard {
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    Text("Swipe by vibe")
                        .font(PicnicFont.displaySmall)
                        .foregroundStyle(PicnicColor.textPrimary)
                    Text("Search what's in your photos, the words inside them, and when you took them. Then sort the results like any other deck.")
                        .font(PicnicFont.subheadline)
                        .foregroundStyle(PicnicColor.textSecondary)
                    VStack(alignment: .leading, spacing: 6) {
                        tip("“beach 2021”", "a place or thing plus a year")
                        tip("“receipt”", "paperwork found by reading the text")
                        tip("“wifi”", "any word written in a photo")
                        tip("“screenshots 2020”", "screenshots from a year")
                    }
                    .padding(.top, Spacing.xxs)
                }
            }
        }
    }

    private func tip(_ example: String, _ detail: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
            Text(example)
                .font(PicnicFont.ui(15, weight: .semibold, relativeTo: .subheadline))
                .foregroundStyle(PicnicColor.lime)
            Text(detail)
                .font(PicnicFont.footnote)
                .foregroundStyle(PicnicColor.textSecondary)
        }
    }

    private var smartAnalysisNeeded: Bool {
        monitor.phase != .finished || !isIndexLoaded
    }

    @ViewBuilder
    private var resultsContent: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(results.count.formatted())
                        .font(PicnicFont.display(34))
                        .foregroundStyle(PicnicColor.textPrimary)
                        .contentTransition(.numericText())
                    Text(results.count == 1 ? "match" : "matches")
                        .picnicLabel()
                }
                Spacer()
                if !results.isEmpty {
                    Button {
                        sortResults(startingAt: nil)
                    } label: {
                        Label("Sort these", systemImage: "rectangle.stack")
                    }
                    .buttonStyle(.picnicPrimary(fullWidth: false))
                    .layoutPriority(1)
                }
            }
            .padding(.horizontal, Spacing.screen)

            if results.isEmpty && !isSearching {
                VStack(spacing: Spacing.sm) {
                    Image(systemName: "binoculars")
                        .font(.system(size: 36, weight: .light))
                        .foregroundStyle(PicnicColor.lime)
                    Text(monitor.isWorking ? "Nothing yet. Picnic is still looking through your library." : "No photos match “\(text)”.")
                        .font(PicnicFont.callout)
                        .foregroundStyle(PicnicColor.textSecondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, Spacing.lg)
                .padding(.horizontal, Spacing.screen)
            } else {
                LazyVGrid(columns: columns, spacing: 3) {
                    ForEach(results.prefix(1_500), id: \.self) { id in
                        Button {
                            sortResults(startingAt: id)
                        } label: {
                            SmartThumbnail(assetID: id, cornerRadius: 4, side: 130)
                                .aspectRatio(1, contentMode: .fit)
                        }
                        .buttonStyle(SmartTilePressStyle())
                    }
                }
                .padding(.horizontal, 3)
                if results.count > 1_500 {
                    Text("Showing the best 1,500. “Sort these” includes all \(results.count.formatted()).")
                        .font(PicnicFont.footnote)
                        .foregroundStyle(PicnicColor.textTertiary)
                        .frame(maxWidth: .infinity)
                }
            }
        }
    }

    // MARK: Actions

    private func sortResults(startingAt id: String?) {
        guard !results.isEmpty else { return }
        var ids = results
        if let id, let position = ids.firstIndex(of: id) {
            ids = Array(ids[position...]) + Array(ids[..<position])
        }
        let title = text.trimmingCharacters(in: .whitespacesAndNewlines)
        Haptics.impact(.medium)
        appState.openDeck(.assets(kind: .search, title: "“\(title)”", ref: "search:\(title.lowercased())", assetIDs: ids))
    }

    private func loadIndex() async {
        let container = modelContext.container
        let loaded = await AnalysisSnapshot.load(container: container)
        let chips = await Task.detached(priority: .userInitiated) {
            PhotoSearchMatcher.suggestions(from: loaded)
        }.value
        index = loaded
        isIndexLoaded = true
        withPicnicAnimation(Motion.smooth) { suggestions = chips }
    }

    private func runSearch() async {
        let parsed = PhotoSearchQuery(text)
        guard !parsed.isEmpty else {
            results = []
            isSearching = false
            return
        }
        try? await Task.sleep(nanoseconds: 220_000_000)
        if Task.isCancelled { return }
        isSearching = true
        let snapshot = index
        let found = await Task.detached(priority: .userInitiated) {
            PhotoSearchMatcher.results(for: parsed, in: snapshot)
        }.value
        isSearching = false
        if Task.isCancelled { return }
        withPicnicAnimation(Motion.smooth) { results = found }
    }
}

#Preview {
    NavigationStack { SearchView() }
        .environment(AppState())
        .environment(PhotoLibraryService())
        .modelContainer(PicnicStore.preview)
        .preferredColorScheme(.dark)
}
