import Foundation

/// A parsed natural-language-ish query: "dog", "beach 2021", "receipt", "snow december", "screenshots 2020".
struct PhotoSearchQuery: Equatable {
    var terms: [String] = []
    var years: Set<Int> = []
    var months: Set<Int> = []
    var wantsScreenshots = false
    var wantsVideos = false

    var isEmpty: Bool { terms.isEmpty && years.isEmpty && months.isEmpty && !wantsScreenshots && !wantsVideos }

    private static let monthNames: [String: Int] = {
        var map: [String: Int] = [:]
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        for (index, name) in formatter.monthSymbols.enumerated() {
            map[name.lowercased()] = index + 1
            map[String(name.lowercased().prefix(3))] = index + 1
        }
        map["sept"] = 9
        return map
    }()

    private static let stopWords: Set<String> = ["a", "an", "the", "of", "in", "on", "at", "from", "with", "and", "my", "photos", "photo", "pics", "pictures", "picture", "images", "image", "shots"]

    init(_ text: String) {
        let tokens = text
            .lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        for token in tokens {
            if let year = Int(token), (1900...2100).contains(year) {
                years.insert(year)
            } else if let month = Self.monthNames[token] {
                months.insert(month)
            } else if token == "screenshot" || token == "screenshots" {
                wantsScreenshots = true
            } else if token == "video" || token == "videos" {
                wantsVideos = true
            } else if !Self.stopWords.contains(token) {
                terms.append(token)
            }
        }
    }
}

/// Matches queries against Vision labels, OCR text and dates.
enum PhotoSearchMatcher {
    /// Words people type, mapped to Vision classification identifiers (and themselves).
    private static let synonyms: [String: [String]] = [
        "dog": ["dog", "puppy", "canine"],
        "puppy": ["puppy", "dog"],
        "cat": ["cat", "kitten", "feline"],
        "pet": ["dog", "cat", "pet", "animal"],
        "animal": ["animal", "mammal", "dog", "cat", "bird", "horse"],
        "food": ["food", "meal", "dish", "dessert", "fruit", "vegetable", "baked_goods", "pizza", "burger", "sandwich", "salad", "sushi", "pasta", "bread", "cake"],
        "dinner": ["food", "meal", "dish", "dining_room", "restaurant"],
        "drink": ["drink", "beverage", "coffee", "wine", "beer", "cocktail"],
        "coffee": ["coffee", "latte", "cappuccino", "espresso", "cup"],
        "beach": ["beach", "shore", "sand", "ocean", "sea", "coast", "seashore"],
        "sea": ["sea", "ocean", "beach", "shore", "water"],
        "sunset": ["sunset_sunrise", "sunset", "sunrise", "dusk", "sky"],
        "sky": ["sky", "cloud", "sunset_sunrise"],
        "mountain": ["mountain", "hill", "cliff", "peak", "hiking"],
        "snow": ["snow", "winter", "ski", "skiing", "ice"],
        "flower": ["flower", "blossom", "plant", "rose", "tulip", "sunflower"],
        "tree": ["tree", "forest", "woodland", "plant"],
        "car": ["car", "automobile", "vehicle", "sports_car", "truck"],
        "baby": ["baby", "infant", "child", "toddler"],
        "kid": ["child", "baby", "toddler"],
        "people": ["people", "person", "adult", "crowd", "child"],
        "selfie": ["selfie", "people", "portrait"],
        "birthday": ["birthday_cake", "cake", "candle", "balloon", "celebration", "party"],
        "party": ["party", "celebration", "balloon", "concert", "crowd"],
        "wedding": ["wedding", "bride", "wedding_dress", "celebration"],
        "concert": ["concert", "stage", "crowd", "music"],
        "city": ["city", "cityscape", "skyscraper", "building", "street"],
        "night": ["night", "night_sky", "dark", "fireworks"],
        "receipt": ["receipt", "document", "paper", "text", "printed_page"],
        "receipts": ["receipt", "document", "paper", "text", "printed_page"],
        "document": ["document", "paper", "text", "printed_page", "receipt", "handwriting"],
        "documents": ["document", "paper", "text", "printed_page", "receipt", "handwriting"],
        "note": ["handwriting", "document", "paper", "text", "whiteboard"],
        "whiteboard": ["whiteboard", "blackboard", "handwriting"]
    ]

    private static let documentTerms: Set<String> = ["receipt", "receipts", "document", "documents", "invoice", "bill", "paper"]
    private static let receiptWords = ["total", "subtotal", "tax", "receipt", "visa", "mastercard", "change due", "amount"]

    /// Ranked asset IDs (best match first, newest first on ties).
    static func results(for query: PhotoSearchQuery, in assets: [AnalyzedAsset]) -> [String] {
        guard !query.isEmpty else { return [] }
        let calendar = Calendar.current
        var scored: [(id: String, score: Double, date: Date)] = []

        for asset in assets {
            if query.wantsScreenshots && !asset.isScreenshot { continue }
            if query.wantsVideos && !asset.isVideo { continue }
            if !query.years.isEmpty || !query.months.isEmpty {
                guard let date = asset.date else { continue }
                let components = calendar.dateComponents([.year, .month], from: date)
                if !query.years.isEmpty, !query.years.contains(components.year ?? 0) { continue }
                if !query.months.isEmpty, !query.months.contains(components.month ?? 0) { continue }
            }

            var total = 1.0
            var matchedAll = true
            for term in query.terms {
                let score = match(term, asset)
                if score <= 0 {
                    matchedAll = false
                    break
                }
                total *= score
            }
            guard matchedAll else { continue }
            let finalScore: Double = query.terms.isEmpty ? 1 : total
            scored.append((id: asset.id, score: finalScore, date: asset.date ?? Date.distantPast))
        }

        return scored
            .sorted { $0.score != $1.score ? $0.score > $1.score : $0.date > $1.date }
            .map(\.id)
    }

    /// 0 = no match. Labels score by confidence; text hits get a fixed score.
    static func match(_ term: String, _ asset: AnalyzedAsset) -> Double {
        var best = 0.0
        let singular = term.count > 3 && term.hasSuffix("s") ? String(term.dropLast()) : term
        let wanted = synonyms[term] ?? synonyms[singular] ?? [singular]

        for (index, label) in asset.labels.enumerated() {
            let confidence = index < asset.confidences.count ? asset.confidences[index] : 0.3
            for candidate in wanted where labelMatches(label, candidate) {
                // Direct hits beat synonyms a little.
                let weight = candidate == singular ? 1.0 : 0.85
                best = max(best, confidence * weight)
            }
        }

        if documentTerms.contains(term) {
            if asset.isDocument { best = max(best, 0.7) }
            if let text = asset.text, receiptWords.contains(where: { text.contains($0) }) { best = max(best, 0.6) }
        }

        if term.count >= 3, let text = asset.text, text.contains(term) {
            best = max(best, 0.5)
        }
        return best
    }

    private static func labelMatches(_ label: String, _ candidate: String) -> Bool {
        if label == candidate || label.hasPrefix(candidate) { return true }
        return label.split(separator: "_").contains { $0.hasPrefix(candidate) }
    }

    /// Readable label: "sunset_sunrise" → "sunset sunrise".
    static func displayName(_ label: String) -> String {
        label.replacingOccurrences(of: "_", with: " ")
    }

    private static let starters = ["dog", "cat", "beach", "food", "sunset", "receipt", "snow", "flower", "car", "baby", "mountain", "party"]
    private static let tooGeneric: Set<String> = ["structure", "material", "outdoor", "indoor", "people", "adult", "textile", "wood_processed", "liquid", "water_body", "machine", "conveyance", "consumer_electronics", "device", "clothing", "furniture", "screenshot", "text", "document"]

    /// Chips: starter vibes present in the library first, then the most common labels.
    static func suggestions(from assets: [AnalyzedAsset], limit: Int = 14) -> [String] {
        var counts: [String: Int] = [:]
        for asset in assets {
            for (index, label) in asset.labels.enumerated() where index < asset.confidences.count && asset.confidences[index] >= 0.3 {
                counts[label, default: 0] += 1
            }
        }
        var result: [String] = []
        for starter in starters {
            let hits = assets.contains { asset in asset.labels.contains { labelMatches($0, starter) } }
            if hits || starter == "receipt" { result.append(starter) }
            if result.count >= 6 { break }
        }
        let common = counts
            .filter { $0.value >= 3 && !tooGeneric.contains($0.key) }
            .sorted { $0.value > $1.value }
            .map { displayName($0.key) }
        for label in common where !result.contains(label) {
            result.append(label)
            if result.count >= limit { break }
        }
        if result.count < 4 {
            for starter in starters where !result.contains(starter) {
                result.append(starter)
                if result.count >= 8 { break }
            }
        }
        return result
    }
}
