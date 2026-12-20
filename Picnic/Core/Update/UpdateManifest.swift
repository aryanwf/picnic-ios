import Foundation

/// `version.json`, published by CI next to `Picnic.ipa` on the rolling `latest` release.
struct UpdateManifest: Codable, Equatable {
    let version: String
    let build: Int
    let versionString: String?
    let notes: String?
    let size: Int64
    let sha256: String
    let bundleID: String?
    let ipaURL: String?
    let ipaAssetAPIURL: String?
    let publishedAt: String?
    let commit: String?

    private enum CodingKeys: String, CodingKey {
        case version, build, versionString, notes, size, sha256, bundleID, ipaURL, ipaAssetAPIURL, publishedAt, commit
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decode(String.self, forKey: .version)
        if let number = try? container.decode(Int.self, forKey: .build) {
            build = number
        } else if let text = try? container.decode(String.self, forKey: .build), let number = Int(text) {
            build = number
        } else {
            throw DecodingError.dataCorruptedError(forKey: .build, in: container, debugDescription: "build is not a number")
        }
        if let number = try? container.decode(Int64.self, forKey: .size) {
            size = number
        } else if let text = try? container.decode(String.self, forKey: .size), let number = Int64(text) {
            size = number
        } else {
            throw DecodingError.dataCorruptedError(forKey: .size, in: container, debugDescription: "size is not a number")
        }
        sha256 = try container.decode(String.self, forKey: .sha256).lowercased()
        versionString = try container.decodeIfPresent(String.self, forKey: .versionString)
        notes = try container.decodeIfPresent(String.self, forKey: .notes)
        bundleID = try container.decodeIfPresent(String.self, forKey: .bundleID)
        ipaURL = try container.decodeIfPresent(String.self, forKey: .ipaURL)
        ipaAssetAPIURL = try container.decodeIfPresent(String.self, forKey: .ipaAssetAPIURL)
        publishedAt = try container.decodeIfPresent(String.self, forKey: .publishedAt)
        commit = try container.decodeIfPresent(String.self, forKey: .commit)
    }

    /// "1.0.0 (42)"
    var displayVersion: String {
        if let versionString, !versionString.isEmpty { return versionString }
        return "\(version) (\(build))"
    }

    /// Identifies one published build (used to remember a dismissed banner).
    var identity: String { "\(version)+\(build)" }

    /// One group of the release notes, e.g. "✨ Features" and its bullet items (still inline markdown).
    struct NoteSection: Identifiable {
        let id: Int
        let title: String?
        let items: [String]
    }

    /// Release notes grouped by their "### Heading" lines. CI writes markdown like
    /// "### ✨ Features\n- **swiper:** size pill". Older notes without headings become one untitled section.
    var noteSections: [NoteSection] {
        var sections: [NoteSection] = []
        var title: String?
        var items: [String] = []
        func flush() {
            if !items.isEmpty {
                sections.append(NoteSection(id: sections.count, title: title, items: items))
            }
            items = []
        }
        for raw in (notes ?? "").split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line.hasPrefix("#") {
                flush()
                let heading = line.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces)
                title = heading.isEmpty ? nil : heading
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                items.append(String(line.dropFirst(2)))
            } else {
                items.append(line)
            }
        }
        flush()
        return sections
    }

    /// Release note items without the section headings.
    var noteLines: [String] {
        noteSections.flatMap(\.items)
    }

    /// Renders one note line's inline markdown (bold scopes, code, links); falls back to the plain text.
    static func markdown(_ line: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: line, options: options)) ?? AttributedString(line)
    }

    /// The notes split into headings, list items and paragraphs, each keeping its inline markdown. CI writes
    /// markdown like "### ✨ Features\n- **swiper:** size pill". Older plain notes become list items or paragraphs.
    var releaseNotes: ReleaseNotes { ReleaseNotes(markdown: notes) }

    /// The first note item as plain text, without the "- " and ** markers. Used by the banner.
    var notesPreview: String? { releaseNotes.plainPreview }

    var publishedDate: Date? {
        guard let publishedAt else { return nil }
        let formatter = ISO8601DateFormatter()
        return formatter.date(from: publishedAt)
    }

    var sizeText: String { ByteCountFormatter.string(fromByteCount: size, countStyle: .file) }

    var shortCommit: String? {
        guard let commit, !commit.isEmpty else { return nil }
        return String(commit.prefix(7))
    }

    var browserIPAURLString: String {
        if let ipaURL, !ipaURL.isEmpty { return ipaURL }
        return UpdateConfig.browserIPAURLString
    }

    var isValidChecksum: Bool {
        sha256.count == 64 && sha256.allSatisfy { $0.isHexDigit }
    }

    func isNewer(thanVersion localVersion: String, build localBuild: String) -> Bool {
        VersionComparison.isRemoteNewer(remoteVersion: version, remoteBuild: build, localVersion: localVersion, localBuild: localBuild)
    }

    var isNewerThanRunningApp: Bool {
        isNewer(thanVersion: LocalVersion.version, build: LocalVersion.build)
    }
}
