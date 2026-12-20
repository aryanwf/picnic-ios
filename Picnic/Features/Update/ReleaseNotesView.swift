import SwiftUI

/// Renders release notes markdown block by block: headings as lime section headers, list items as bulleted
/// rows with a hanging indent, blank lines as spacing and everything else as paragraphs. Each line's inline
/// markdown (bold, italic, `code`, links, #PR refs) is styled with explicit Picnic fonts, because SwiftUI can't
/// derive bold or italic faces from the bundled custom fonts on its own. Links open in the browser.
struct ReleaseNotesView: View {
    let notes: ReleaseNotes

    init(markdown: String?) {
        notes = ReleaseNotes(markdown: markdown)
    }

    init(notes: ReleaseNotes) {
        self.notes = notes
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            ForEach(Array(notes.blocks.enumerated()), id: \.offset) { index, block in
                row(block, isFirst: index == 0)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .tint(PicnicColor.lime)
    }

    @ViewBuilder
    private func row(_ block: ReleaseNotes.Block, isFirst: Bool) -> some View {
        switch block {
        case .heading(let level, let text):
            heading(level: level, text: text)
                .padding(.top, isFirst ? 0 : Spacing.xxs)
        case .bullet(let depth, let text):
            listRow(depth: depth, text: text) {
                Text("\u{2022}")
                    .font(PicnicFont.ui(16, weight: .bold, relativeTo: .callout))
                    .foregroundStyle(depth == 0 ? PicnicColor.lime : PicnicColor.textSecondary)
            }
        case .numbered(let depth, let number, let text):
            listRow(depth: depth, text: text) {
                Text(number)
                    .font(PicnicFont.ui(15, weight: .semibold, relativeTo: .callout).monospacedDigit())
                    .foregroundStyle(PicnicColor.lime)
            }
        case .paragraph(let text):
            Text(Self.attributed(text, size: 16, relativeTo: .callout))
                .font(PicnicFont.callout)
                .foregroundStyle(PicnicColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        case .spacer:
            Color.clear.frame(height: Spacing.xxs)
        case .rule:
            Rectangle()
                .fill(PicnicColor.stroke)
                .frame(height: 1)
                .padding(.vertical, Spacing.xxs)
        }
    }

    @ViewBuilder
    private func heading(level: Int, text: String) -> some View {
        if level <= 2 {
            Text(Self.attributed(text, size: 26, weight: .semibold, relativeTo: .title2, serif: true))
                .font(PicnicFont.display(26, relativeTo: .title2))
                .foregroundStyle(PicnicColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
        } else {
            Text(Self.attributed(text, size: 17, weight: .semibold, relativeTo: .headline))
                .font(PicnicFont.headline)
                .foregroundStyle(PicnicColor.lime)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
        }
    }

    private func listRow<Marker: View>(depth: Int, text: String, @ViewBuilder marker: () -> Marker) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
            marker()
                .frame(minWidth: 10, alignment: .leading)
            Text(Self.attributed(text, size: 16, relativeTo: .callout))
                .font(PicnicFont.callout)
                .foregroundStyle(PicnicColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, CGFloat(depth) * Spacing.md)
        .accessibilityElement(children: .combine)
    }

    // MARK: Inline styling

    /// The line's inline markdown with an explicit font per run: Instrument Sans SemiBold/Bold for **bold**,
    /// Instrument Serif Italic for *italic*, monospaced for `code`, lime underlined links.
    static func attributed(
        _ text: String,
        size: CGFloat,
        weight: PicnicFont.Weight = .regular,
        relativeTo style: Font.TextStyle,
        serif: Bool = false
    ) -> AttributedString {
        var result = ReleaseNotes.inline(text)
        for run in result.runs {
            let range = run.range
            if let intent = run.inlinePresentationIntent {
                var font: Font?
                if intent.contains(.code) {
                    font = .system(size: size * 0.88, weight: .medium, design: .monospaced)
                    result[range][AttributeScopes.SwiftUIAttributes.BackgroundColorAttribute.self] = PicnicColor.surfaceGlass
                } else if intent.contains(.emphasized) {
                    font = PicnicFont.display(size + 1, italic: true, relativeTo: style)
                } else if intent.contains(.stronglyEmphasized) {
                    font = serif ? PicnicFont.display(size, relativeTo: style).bold() : PicnicFont.ui(size, weight: bolder(weight), relativeTo: style)
                }
                if let font {
                    result[range][AttributeScopes.SwiftUIAttributes.FontAttribute.self] = font
                }
                if intent.contains(.strikethrough) {
                    result[range][AttributeScopes.SwiftUIAttributes.StrikethroughStyleAttribute.self] = .single
                }
            }
            if run.link != nil {
                result[range][AttributeScopes.SwiftUIAttributes.ForegroundColorAttribute.self] = PicnicColor.lime
                result[range][AttributeScopes.SwiftUIAttributes.UnderlineStyleAttribute.self] = .single
            }
        }
        return result
    }

    private static func bolder(_ weight: PicnicFont.Weight) -> PicnicFont.Weight {
        switch weight {
        case .regular, .medium: return .semibold
        case .semibold, .bold: return .bold
        }
    }
}

/// "What's new in X": the release notes of one version on their own screen. Used for the post-update toast
/// and Settings.
struct WhatsNewView: View {
    let title: String
    let markdown: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text("What's new")
                        .font(PicnicFont.label)
                        .textCase(.uppercase)
                        .tracking(1.2)
                        .foregroundStyle(PicnicColor.lime)
                    Text(title)
                        .picnicDisplay(40)
                }
                GlassCard {
                    let notes = ReleaseNotes(markdown: markdown)
                    if notes.isEmpty {
                        Text("No release notes for this build.")
                            .font(PicnicFont.callout)
                            .foregroundStyle(PicnicColor.textSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        ReleaseNotesView(notes: notes)
                    }
                }
            }
            .padding(.horizontal, Spacing.screen)
            .padding(.top, Spacing.md)
            .padding(.bottom, Spacing.xl)
        }
        .scrollIndicators(.hidden)
        .picnicBackground(animated: false)
    }
}

/// `WhatsNewView` in a sheet with a Close button.
struct WhatsNewSheet: View {
    let title: String
    let markdown: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            WhatsNewView(title: title, markdown: markdown)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Close") { dismiss() }
                            .foregroundStyle(PicnicColor.textPrimary)
                    }
                }
        }
        .presentationDragIndicator(.visible)
        .tint(PicnicColor.lime)
    }
}
