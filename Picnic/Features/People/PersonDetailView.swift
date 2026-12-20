import SwiftData
import SwiftUI

/// One person's photos, with renaming, "Sort these" and "Not them" to fix mistakes.
struct PersonDetailView: View {
    let person: Person

    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @State private var isRenaming = false
    @State private var nameDraft = ""

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 3), count: 3)

    private var displayName: String { person.name ?? "Unnamed" }

    /// Newest first, one entry per photo.
    private var assetIDs: [String] {
        let assets = person.faces.compactMap(\.asset)
        var seen = Set<String>()
        return assets
            .sorted { ($0.creationDate ?? .distantPast) > ($1.creationDate ?? .distantPast) }
            .compactMap { seen.insert($0.assetID).inserted ? $0.assetID : nil }
    }

    private var cover: FaceObservationRecord? {
        if let id = person.coverFaceID, let face = person.faces.first(where: { $0.id == id }) { return face }
        return person.faces.max { ($0.quality ?? 0) < ($1.quality ?? 0) }
    }

    var body: some View {
        let ids = assetIDs
        ScrollView {
            VStack(spacing: Spacing.lg) {
                VStack(spacing: Spacing.sm) {
                    Group {
                        if let cover, let assetID = cover.asset?.assetID {
                            SmartFaceCrop(assetID: assetID, boundingBox: cover.boundingBox)
                        } else {
                            Circle().fill(PicnicColor.surfaceGlass)
                        }
                    }
                    .frame(width: 132, height: 132)
                    .overlay { Circle().strokeBorder(PicnicColor.lime.opacity(0.6), lineWidth: 2) }
                    .shadow(color: PicnicColor.glowViolet.opacity(0.4), radius: 18, y: 6)

                    Button {
                        startRenaming()
                    } label: {
                        HStack(spacing: 6) {
                            Text(person.name ?? "Add a name")
                                .picnicDisplay(36, italic: person.name == nil)
                            Image(systemName: "pencil")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(PicnicColor.textTertiary)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(person.name == nil ? "Add a name" : "Rename \(displayName)")

                    Text(ids.count == 1 ? "1 photo" : "\(ids.count.formatted()) photos")
                        .picnicLabel()

                    Button {
                        Haptics.impact(.medium)
                        appState.openDeck(.assets(kind: .person, title: person.name ?? "Person", ref: person.id.uuidString, assetIDs: ids))
                    } label: {
                        Label("Sort these", systemImage: "rectangle.stack")
                    }
                    .buttonStyle(.picnicPrimary(fullWidth: false))
                    .disabled(ids.isEmpty)
                    .padding(.top, Spacing.xs)
                }
                .padding(.horizontal, Spacing.screen)

                LazyVGrid(columns: columns, spacing: 3) {
                    ForEach(ids, id: \.self) { id in
                        SmartThumbnail(assetID: id, cornerRadius: 4, side: 130)
                            .aspectRatio(1, contentMode: .fit)
                            .contextMenu {
                                Button(role: .destructive) {
                                    remove(assetID: id)
                                } label: {
                                    Label("Not \(displayName)", systemImage: "person.crop.circle.badge.xmark")
                                }
                            }
                    }
                }
                .padding(.horizontal, 3)

                Text("Long-press a photo to remove it from \(displayName).")
                    .font(PicnicFont.footnote)
                    .foregroundStyle(PicnicColor.textTertiary)
            }
            .padding(.vertical, Spacing.md)
        }
        .picnicBackground()
        .navigationTitle(displayName)
        .navigationBarTitleDisplayMode(.inline)
        .alert("Who's this?", isPresented: $isRenaming) {
            TextField("Name", text: $nameDraft)
                .textInputAutocapitalization(.words)
            Button("Save") { saveName() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Names stay on this iPhone.")
        }
    }

    private func startRenaming() {
        nameDraft = person.name ?? ""
        isRenaming = true
    }

    private func saveName() {
        let trimmed = nameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        person.name = trimmed.isEmpty ? nil : trimmed
        try? modelContext.save()
        Haptics.success()
    }

    /// Deletes this person's face(s) in that photo so clustering won't put them back.
    private func remove(assetID: String) {
        let faces = person.faces.filter { $0.asset?.assetID == assetID }
        for face in faces {
            if person.coverFaceID == face.id { person.coverFaceID = nil }
            modelContext.delete(face)
        }
        try? modelContext.save()
        Haptics.selection()
        if person.faces.isEmpty {
            dismiss()
        }
    }
}
