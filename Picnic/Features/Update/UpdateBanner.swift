import SwiftUI

/// Floating "update available" card: glass, lime accent, version and a preview of the notes.
/// Tap to open the update sheet; swipe up or tap × to dismiss it for this build.
struct UpdateBanner: View {
    let manifest: UpdateManifest
    var onOpen: () -> Void
    var onDismiss: () -> Void

    @State private var dragOffset: CGFloat = 0

    var body: some View {
        HStack(alignment: .center, spacing: Spacing.sm) {
            ZStack {
                Circle().fill(PicnicColor.lime)
                Image(systemName: "arrow.down")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(PicnicColor.onLime)
            }
            .frame(width: 38, height: 38)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text("Update available")
                    .font(PicnicFont.label)
                    .textCase(.uppercase)
                    .tracking(1.2)
                    .foregroundStyle(PicnicColor.lime)
                Text("Picnic \(manifest.displayVersion)")
                    .font(PicnicFont.headline)
                    .foregroundStyle(PicnicColor.textPrimary)
                if let preview = manifest.noteLines.first {
                    Text(UpdateManifest.markdown(preview))
                        .font(PicnicFont.footnote)
                        .foregroundStyle(PicnicColor.textSecondary)
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                Haptics.selection()
                onDismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(PicnicColor.textSecondary)
                    .frame(width: 30, height: 30)
                    .glassCircle()
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss update")
        }
        .padding(.vertical, Spacing.sm)
        .padding(.horizontal, Spacing.md)
        .glassBackground(cornerRadius: Radius.md)
        .overlay {
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .strokeBorder(PicnicColor.lime.opacity(0.45), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.35), radius: 20, y: 10)
        .contentShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .offset(y: min(dragOffset, 0))
        .onTapGesture {
            Haptics.selection()
            onOpen()
        }
        .gesture(
            DragGesture(minimumDistance: 12)
                .onChanged { value in dragOffset = value.translation.height }
                .onEnded { value in
                    if value.translation.height < -40 {
                        onDismiss()
                    }
                    withPicnicAnimation(Motion.snappy) { dragOffset = 0 }
                }
        )
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Opens the update details")
    }
}

/// "Updated to X" capsule shown once after an update. With notes, tapping it opens "What's new".
struct UpdateToast: View {
    let message: String
    var hasNotes = false
    var onTap: () -> Void = {}

    var body: some View {
        HStack(spacing: Spacing.xs) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(PicnicColor.lime)
            Text(message)
                .font(PicnicFont.subheadline)
                .foregroundStyle(PicnicColor.textPrimary)
            if hasNotes {
                Text("What's new")
                    .font(PicnicFont.ui(15, weight: .semibold, relativeTo: .subheadline))
                    .foregroundStyle(PicnicColor.lime)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(PicnicColor.lime)
            }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, Spacing.md)
        .glassCapsule()
        .shadow(color: .black.opacity(0.3), radius: 14, y: 6)
        .onTapGesture(perform: onTap)
        .accessibilityElement(children: .combine)
    }
}

/// Hosts the update banner, the "Updated" toast and the update sheet over the whole app, and starts the
/// launch check. Attach once in `RootView` with `.overlay(alignment: .top) { UpdateOverlay() }`.
struct UpdateOverlay: View {
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        @Bindable var updater = UpdateManager.shared

        VStack(spacing: Spacing.xs) {
            if let message = updater.toastMessage {
                UpdateToast(message: message, hasNotes: updater.runningNotes?.hasNotes == true) { updater.toastTapped() }
                    .picnicTransition(.move(edge: .top).combined(with: .opacity))
            }
            if updater.shouldShowBanner, let manifest = updater.manifest {
                UpdateBanner(
                    manifest: manifest,
                    onOpen: { updater.presentSheet() },
                    onDismiss: { withPicnicAnimation(Motion.card) { updater.dismissBanner() } }
                )
                .picnicTransition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .padding(.horizontal, Spacing.screen)
        .padding(.top, Spacing.xxs)
        .frame(maxWidth: .infinity)
        .picnicAnimation(Motion.card, value: updater.shouldShowBanner)
        .picnicAnimation(Motion.card, value: updater.toastMessage)
        .sheet(isPresented: $updater.isSheetPresented, onDismiss: { updater.sheetDidDismiss() }) {
            UpdateSheet()
        }
        .background {
            Color.clear
                .sheet(isPresented: $updater.isWhatsNewPresented) {
                    WhatsNewSheet(
                        title: "Picnic \(updater.runningNotes?.display ?? LocalVersion.display)",
                        markdown: updater.runningNotes?.notes
                    )
                }
        }
        .task {
            await updater.onLaunch()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await updater.autoCheckIfDue() }
            }
        }
    }
}
