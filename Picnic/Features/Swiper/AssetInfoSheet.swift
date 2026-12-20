import CoreLocation
import MapKit
import Photos
import SwiftUI

/// Details for one asset: date, place (with a small map), file size, dimensions and type.
struct AssetInfoSheet: View {
    let asset: PHAsset

    @Environment(\.dismiss) private var dismiss
    @State private var byteSize: Int64?
    @State private var fileName: String?
    @State private var placeName: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    if let date = asset.creationDate {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(date.formatted(.dateTime.weekday(.wide).day().month(.wide).year()))
                                .picnicDisplay(32, italic: true)
                            Text(date.formatted(date: .omitted, time: .shortened))
                                .font(PicnicFont.callout)
                                .foregroundStyle(PicnicColor.textSecondary)
                        }
                    }

                    if let location = asset.location {
                        locationCard(location)
                    }

                    GlassCard {
                        VStack(spacing: Spacing.sm) {
                            row("Size", value: byteSize.map { ByteFormatter.string($0) } ?? "…", systemImage: "internaldrive")
                            Divider().overlay(PicnicColor.stroke)
                            row("Dimensions", value: "\(asset.pixelWidth) × \(asset.pixelHeight)", systemImage: "aspectratio")
                            Divider().overlay(PicnicColor.stroke)
                            row("Type", value: typeDescription, systemImage: typeSymbol)
                            if let fileName {
                                Divider().overlay(PicnicColor.stroke)
                                row("File", value: fileName, systemImage: "doc")
                            }
                            if asset.isFavorite {
                                Divider().overlay(PicnicColor.stroke)
                                row("Favorite", value: "Yes", systemImage: "heart.fill")
                            }
                        }
                    }
                }
                .padding(Spacing.screen)
            }
            .background(PicnicColor.bg.ignoresSafeArea())
            .navigationTitle("Info")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .task(id: asset.localIdentifier) {
            await loadDetails()
        }
    }

    private func locationCard(_ location: CLLocation) -> some View {
        let coordinate = location.coordinate
        let region = MKCoordinateRegion(center: coordinate, latitudinalMeters: 1500, longitudinalMeters: 1500)
        return VStack(alignment: .leading, spacing: Spacing.xs) {
            Map(initialPosition: .region(region), interactionModes: []) {
                Marker("", coordinate: coordinate)
                    .tint(PicnicColor.lime)
            }
            .frame(height: 160)
            .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            .accessibilityHidden(true)

            Label(placeName ?? String(format: "%.4f, %.4f", coordinate.latitude, coordinate.longitude), systemImage: "mappin.and.ellipse")
                .font(PicnicFont.callout)
                .foregroundStyle(PicnicColor.textPrimary)
        }
    }

    private func row(_ title: String, value: String, systemImage: String) -> some View {
        HStack(spacing: Spacing.sm) {
            Image(systemName: systemImage)
                .foregroundStyle(PicnicColor.lime)
                .frame(width: 24)
            Text(title)
                .font(PicnicFont.callout)
                .foregroundStyle(PicnicColor.textSecondary)
            Spacer()
            Text(value)
                .font(PicnicFont.callout)
                .foregroundStyle(PicnicColor.textPrimary)
                .multilineTextAlignment(.trailing)
                .lineLimit(2)
        }
        .accessibilityElement(children: .combine)
    }

    private var typeDescription: String {
        if asset.isVideo { return "Video · \(SwipeCardView.durationString(asset.duration))" }
        if asset.isLivePhoto { return "Live Photo" }
        if asset.isScreenshot { return "Screenshot" }
        if asset.isBurst { return "Burst" }
        if asset.mediaSubtypes.contains(.photoPanorama) { return "Panorama" }
        if asset.mediaSubtypes.contains(.photoHDR) { return "HDR photo" }
        return "Photo"
    }

    private var typeSymbol: String {
        if asset.isVideo { return "video" }
        if asset.isLivePhoto { return "livephoto" }
        if asset.isScreenshot { return "camera.viewfinder" }
        return "photo"
    }

    private func loadDetails() async {
        let target = asset
        let details: (Int64, String?) = await Task.detached(priority: .userInitiated) { () -> (Int64, String?) in
            let size = PhotoLibraryService.byteSize(of: target)
            let name = PHAssetResource.assetResources(for: target).first?.originalFilename
            return (size, name)
        }.value
        byteSize = details.0
        fileName = details.1

        if let location = asset.location {
            let placemarks = try? await CLGeocoder().reverseGeocodeLocation(location)
            if let placemark = placemarks?.first {
                let parts = [placemark.name, placemark.locality, placemark.country].compactMap { $0 }
                var unique: [String] = []
                for part in parts where !unique.contains(part) {
                    unique.append(part)
                }
                if !unique.isEmpty {
                    placeName = unique.joined(separator: ", ")
                }
            }
        }
    }
}
