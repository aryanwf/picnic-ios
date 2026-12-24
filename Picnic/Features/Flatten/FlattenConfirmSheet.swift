import SwiftUI

/// "Keep only edits", step 2: says plainly what will happen, then needs a deliberate press and hold.
struct FlattenConfirmSheet: View {
    let items: [EditedPhotoItem]
    let onConfirm: () -> Void

    @Environment(\.dismiss) private var dismiss

    private var saving: Int64 { items.reduce(Int64(0)) { $0 + $1.estimatedSaving } }
    private var noun: String { items.count == 1 ? "photo" : "photos" }

    private var spaceIsTight: Bool {
        guard let available = FlattenService.availableCapacity() else { return false }
        return available < FlattenService.requiredSpace(for: items)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("≈ \(ByteFormatter.string(saving))")
                            .font(PicnicFont.display(52))
                            .foregroundStyle(PicnicColor.textPrimary)
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                        Text("to free across \(items.count) \(noun), once you empty the Archive")
                            .picnicLabel()
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("About \(ByteFormatter.spoken(saving)) to free across \(items.count) \(noun), once you empty the Archive")

                    VStack(alignment: .leading, spacing: Spacing.md) {
                        point(
                            "lock",
                            PicnicColor.archive,
                            "The edit becomes permanent. You won't be able to revert to the original in Photos."
                        )
                        point(
                            "archivebox",
                            PicnicColor.lime,
                            "Originals go to the Archive; nothing is deleted until you empty it."
                        )
                        point(
                            "photo.on.rectangle",
                            PicnicColor.lavender,
                            "Each edit is saved as a new photo with the same date, place, favorite and albums."
                        )
                        point(
                            "icloud.and.arrow.down",
                            PicnicColor.textSecondary,
                            "Edits stored only in iCloud are downloaded first."
                        )
                    }
                    .glassCard()

                    FlattenFineprint()

                    if spaceIsTight {
                        Label("Space is tight. Picnic checks before each photo and stops safely if it runs out.", systemImage: "externaldrive.badge.exclamationmark")
                            .font(PicnicFont.footnote)
                            .foregroundStyle(PicnicColor.archive)
                    }

                    VStack(spacing: Spacing.sm) {
                        HoldToConfirmButton(
                            title: "Hold to keep \(items.count) \(items.count == 1 ? "edit" : "edits")",
                            accessibilityHint: "Saves \(items.count) edited \(noun) as new photos and moves the originals to the Archive.",
                            action: onConfirm
                        )
                        Button("Not now") { dismiss() }
                            .buttonStyle(.picnicSecondary)
                    }
                }
                .padding(.horizontal, Spacing.screen)
                .padding(.vertical, Spacing.md)
            }
            .picnicBackground(animated: false)
            .navigationTitle("Keep only the edits?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
    }

    private func point(_ symbol: String, _ tint: Color, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
            Image(systemName: symbol)
                .foregroundStyle(tint)
                .frame(width: 24)
                .accessibilityHidden(true)
            Text(text)
                .font(PicnicFont.subheadline)
                .foregroundStyle(PicnicColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A lime capsule that only fires after being held for `duration`. Letting go early resets it.
/// VoiceOver users confirm with a double-tap on the clearly labelled button instead.
struct HoldToConfirmButton: View {
    let title: String
    var accessibilityHint: String = ""
    var duration: Double = 1.6
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled
    @State private var progress: CGFloat = 0
    @State private var isPressing = false
    @State private var didFire = false

    var body: some View {
        Text(isPressing ? "Keep holding…" : title)
            .font(PicnicFont.button)
            .foregroundStyle(PicnicColor.onLime)
            .multilineTextAlignment(.center)
            .lineLimit(3)
            .padding(.vertical, 16)
            .padding(.horizontal, 28)
            .frame(maxWidth: .infinity, minHeight: 56)
            .background {
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        PicnicColor.lime
                        PicnicColor.onLime.opacity(0.22)
                            .frame(width: proxy.size.width * progress)
                    }
                }
            }
            .clipShape(Capsule(style: .continuous))
            .opacity(isEnabled ? 1 : 0.4)
            .contentShape(Capsule(style: .continuous))
            .onLongPressGesture(minimumDuration: duration, maximumDistance: 40) {
                fire()
            } onPressingChanged: { pressing in
                isPressing = pressing
                if pressing {
                    Haptics.impact(.light)
                    withAnimation(.linear(duration: duration)) { progress = 1 }
                } else if !didFire {
                    withAnimation(.easeOut(duration: 0.2)) { progress = 0 }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
            .accessibilityHint(accessibilityHint)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { fire() }
    }

    private func fire() {
        guard isEnabled, !didFire else { return }
        didFire = true
        progress = 1
        Haptics.success()
        action()
    }
}
