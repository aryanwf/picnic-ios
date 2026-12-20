import SwiftData
import SwiftUI

/// People sorting (spec N7): faces found and grouped on device, which you can name and turn into decks.
/// Opt-in: face grouping only runs after the user turns it on here.
struct PeopleView: View {
    @Environment(\.modelContext) private var modelContext
    @AppStorage(AnalysisSettings.Key.peopleEnabled) private var peopleEnabled = false
    @AppStorage(AppSettings.Key.smartAnalysisEnabled) private var smartAnalysisEnabled = true

    @Query private var people: [Person]
    @State private var renaming: Person?
    @State private var nameDraft = ""

    private var monitor: AnalysisMonitor { AnalysisMonitor.shared }

    private let columns = [
        GridItem(.flexible(), spacing: Spacing.md),
        GridItem(.flexible(), spacing: Spacing.md),
        GridItem(.flexible(), spacing: Spacing.md)
    ]

    private var visiblePeople: [Person] {
        people
            .filter { $0.faces.count >= 2 }
            .sorted { lhs, rhs in
                if (lhs.name != nil) != (rhs.name != nil) { return lhs.name != nil }
                return lhs.faces.count > rhs.faces.count
            }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text("People")
                        .picnicDisplay(44)
                    Text("Faces are grouped on your iPhone. Name someone once, then sort their photos.")
                        .font(PicnicFont.callout)
                        .foregroundStyle(PicnicColor.textSecondary)
                }

                if !peopleEnabled || !smartAnalysisEnabled {
                    optInCard
                } else {
                    if monitor.isWorking || visiblePeople.isEmpty {
                        AnalysisProgressCard()
                    }
                    if visiblePeople.isEmpty {
                        emptyState
                    } else {
                        LazyVGrid(columns: columns, spacing: Spacing.lg) {
                            ForEach(visiblePeople) { person in
                                NavigationLink {
                                    PersonDetailView(person: person)
                                } label: {
                                    PeopleFaceTile(person: person)
                                }
                                .buttonStyle(SmartTilePressStyle())
                                .contextMenu {
                                    Button {
                                        startRenaming(person)
                                    } label: {
                                        Label(person.name == nil ? "Add name" : "Rename", systemImage: "pencil")
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, Spacing.screen)
            .padding(.vertical, Spacing.md)
        }
        .picnicBackground()
        .navigationTitle("People")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Who's this?", isPresented: Binding(
            get: { renaming != nil },
            set: { if !$0 { renaming = nil } }
        )) {
            TextField("Name", text: $nameDraft)
                .textInputAutocapitalization(.words)
            Button("Save") { saveName() }
            Button("Cancel", role: .cancel) { renaming = nil }
        } message: {
            Text("Names stay on this iPhone.")
        }
    }

    private var optInCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Spacing.md) {
                HStack(spacing: Spacing.sm) {
                    Image(systemName: "lock.shield")
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(PicnicColor.lime)
                    Text("Group faces, privately")
                        .font(PicnicFont.displaySmall)
                        .foregroundStyle(PicnicColor.textPrimary)
                }
                Text("Picnic looks for faces in your photos and groups the ones that look alike. It all happens on this iPhone: no face data is uploaded, shared or used for anything else. You can turn it off any time.")
                    .font(PicnicFont.subheadline)
                    .foregroundStyle(PicnicColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    Haptics.success()
                    smartAnalysisEnabled = true
                    peopleEnabled = true
                } label: {
                    Label("Turn on People", systemImage: "person.2.fill")
                }
                .buttonStyle(.picnicPrimary)
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: Spacing.sm) {
            Image(systemName: "person.2.crop.square.stack")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(PicnicColor.lime)
            Text(monitor.isWorking ? "Finding faces…" : "No people yet")
                .font(PicnicFont.headline)
                .foregroundStyle(PicnicColor.textPrimary)
            Text("Someone shows up here once they appear in a few photos.")
                .font(PicnicFont.footnote)
                .foregroundStyle(PicnicColor.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, Spacing.lg)
    }

    private func startRenaming(_ person: Person) {
        nameDraft = person.name ?? ""
        renaming = person
    }

    private func saveName() {
        guard let person = renaming else { return }
        let trimmed = nameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        person.name = trimmed.isEmpty ? nil : trimmed
        try? modelContext.save()
        Haptics.success()
        renaming = nil
    }
}

/// Round face crop with the person's name and photo count.
struct PeopleFaceTile: View {
    let person: Person

    private var cover: FaceObservationRecord? {
        if let id = person.coverFaceID, let face = person.faces.first(where: { $0.id == id }) { return face }
        return person.faces.max { ($0.quality ?? 0) < ($1.quality ?? 0) }
    }

    var body: some View {
        VStack(spacing: Spacing.xs) {
            Group {
                if let cover, let assetID = cover.asset?.assetID {
                    SmartFaceCrop(assetID: assetID, boundingBox: cover.boundingBox)
                } else {
                    Circle().fill(PicnicColor.surfaceGlass)
                }
            }
            .aspectRatio(1, contentMode: .fit)
            .overlay { Circle().strokeBorder(PicnicColor.stroke, lineWidth: 1) }
            .shadow(color: PicnicColor.glowViolet.opacity(0.25), radius: 10, y: 4)

            Text(person.name ?? "Add a name")
                .font(PicnicFont.ui(15, weight: .semibold, relativeTo: .subheadline))
                .foregroundStyle(person.name == nil ? PicnicColor.textSecondary : PicnicColor.textPrimary)
                .lineLimit(1)
            Text(photoCountText)
                .font(PicnicFont.caption)
                .foregroundStyle(PicnicColor.textTertiary)
        }
        .accessibilityElement(children: .combine)
    }

    private var photoCountText: String {
        let count = Set(person.faces.compactMap { $0.asset?.assetID }).count
        return count == 1 ? "1 photo" : "\(count.formatted()) photos"
    }
}

#Preview {
    NavigationStack { PeopleView() }
        .environment(AppState())
        .environment(PhotoLibraryService())
        .modelContainer(PicnicStore.preview)
        .preferredColorScheme(.dark)
}
