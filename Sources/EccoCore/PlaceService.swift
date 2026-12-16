import CoreLocation
import Foundation
import MapKit

public enum PlaceService {
    public struct PlaceQuery: Equatable {
        public let searchTerm: String
        public let location: String
        public let explicitLocation: Bool

        public init(searchTerm: String, location: String, explicitLocation: Bool) {
            self.searchTerm = searchTerm
            self.location = location
            self.explicitLocation = explicitLocation
        }
    }

    private static let diningIntentCues: [String] = [
        "restaurant", "restaurants", "diner", "diners", "bistro", "eatery",
        "steakhouse", "pizzeria", "taqueria", "cafe", "cafes", "café",
        "coffee shop", "coffee shops", "bakery", "bakeries", "brewery",
        "breweries", "winery", "wineries", "cocktail bar", "wine bar",
        "pub", "pubs", "food hall", "food truck", "ice cream", "deli",
        "where to eat", "where should i eat", "where can i eat",
        "places to eat", "spots to eat", "good food", "best food",
        "eat out", "eating out", "dining out", "dinner spot", "dinner spots",
        "lunch spot", "lunch spots", "brunch spot", "brunch spots",
        "breakfast spot", "breakfast spots", "date night", "takeout",
        "carryout", "dining"
    ]

    private static let explicitVenueCues: [String] = [
        "restaurant", "restaurants", "cafe", "cafes", "café",
        "coffee shop", "coffee shops", "bakery", "bakeries",
        "diner", "diners", "bistro", "eatery", "steakhouse",
        "pizzeria", "taqueria", "bar", "bars", "brewery", "breweries",
        "winery", "pub", "pubs", "eat out", "eating out", "dining out",
        "takeout", "carryout", "where to eat", "where should i eat",
        "where can i eat", "places to eat", "spots to eat"
    ]

    private static let homeCookingBlockers: [String] = [
        "recipe", "recipes", "grocery", "groceries", "meal plan", "meal prep",
        "weeknight dinners", "dinners for this week", "cook", "cooking",
        "bake", "baking", "ingredients", "from scratch", "homemade",
        "make at home", "leftovers", "pantry", "fridge", "slow cooker",
        "instant pot", "air fryer"
    ]

    private static let cuisineAndVenueMap: [(cue: String, term: String)] = [
        ("cocktail bar", "cocktail bars"),
        ("wine bar", "wine bars"),
        ("coffee shop", "coffee shops"),
        ("coffee", "coffee shops"),
        ("ice cream", "ice cream shops"),
        ("dim sum", "dim sum restaurants"),
        ("food hall", "food halls"),
        ("food truck", "food trucks"),
        ("steakhouse", "steakhouses"),
        ("pizzeria", "pizzerias"),
        ("taqueria", "taquerias"),
        ("barbecue", "BBQ restaurants"),
        ("bbq", "BBQ restaurants"),
        ("mediterranean", "Mediterranean restaurants"),
        ("vietnamese", "Vietnamese restaurants"),
        ("ethiopian", "Ethiopian restaurants"),
        ("vegetarian", "vegetarian restaurants"),
        ("japanese", "Japanese restaurants"),
        ("mexican", "Mexican restaurants"),
        ("italian", "Italian restaurants"),
        ("chinese", "Chinese restaurants"),
        ("indian", "Indian restaurants"),
        ("korean", "Korean restaurants"),
        ("spanish", "Spanish restaurants"),
        ("french", "French restaurants"),
        ("greek", "Greek restaurants"),
        ("seafood", "seafood restaurants"),
        ("vegan", "vegan restaurants"),
        ("thai", "Thai restaurants"),
        ("sushi", "sushi restaurants"),
        ("ramen", "ramen restaurants"),
        ("pho", "pho restaurants"),
        ("tacos", "taco restaurants"),
        ("pizza", "pizza restaurants"),
        ("burgers", "burger restaurants"),
        ("burger", "burger restaurants"),
        ("tapas", "tapas restaurants"),
        ("dumplings", "dumpling restaurants"),
        ("sandwiches", "sandwich shops"),
        ("sandwich", "sandwich shops"),
        ("bagels", "bagel shops"),
        ("bagel", "bagel shops"),
        ("donuts", "donut shops"),
        ("donut", "donut shops"),
        ("breakfast", "breakfast restaurants"),
        ("brunch", "brunch restaurants"),
        ("bakery", "bakeries"),
        ("bakeries", "bakeries"),
        ("brewery", "breweries"),
        ("breweries", "breweries"),
        ("winery", "wineries"),
        ("wineries", "wineries"),
        ("cafe", "cafes"),
        ("cafes", "cafes"),
        ("café", "cafes"),
        ("deli", "delis"),
        ("diner", "diners"),
        ("diners", "diners"),
        ("bistro", "bistros"),
        ("pub", "pubs")
    ]

    private static let locationCuePhrases: [String] = [
        "in ", "near ", "around ", "at ", "downtown ",
        "near me", "nearby", "around here", "there"
    ]

    private static let nonExplicitPrepositionTargets: Set<String> = [
        "me", "here", "there", "town", "the area", "area", "this area", "my city", "my neighborhood"
    ]

    private static let rejectedLocations: Set<String> = [
        "me", "here", "there", "home", "town", "area", "the", "my", "this",
        "mac", "dinner", "lunch", "breakfast", "brunch", "food", "eat",
        "tonight", "today", "tomorrow", "now", "someone", "anyone"
    ]

    private static let leadingCityStopWords: Set<String> = [
        "best", "good", "great", "top", "recommend", "recommended", "find",
        "some", "any", "nice", "cheap", "local", "the", "a", "an", "my",
        "where", "what", "are", "is", "can", "you", "suggest", "show",
        "give", "list", "popular", "favorite", "favourite", "cool", "fun",
        "authentic", "romantic", "family", "casual", "upscale", "outdoor"
    ]

    private static let trailingLocationClauses: [String] = [
        " for ", " tonight", " today", " tomorrow", " this ", " next ",
        " with ", " that ", " open ", " under ", " near ", " please",
        "?", "!"
    ]

    private static func containsPhrase(_ haystack: String, phrase: String) -> Bool {
        let escaped = NSRegularExpression.escapedPattern(for: phrase)
        let pattern = "(?<![a-z0-9])" + escaped + "(?![a-z0-9])"
        return haystack.range(of: pattern, options: .regularExpression) != nil
    }

    public static func containsDiningIntent(in text: String) -> Bool {
        let lower = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return false }
        return diningIntentCues.contains { containsPhrase(lower, phrase: $0) }
    }

    public static func extractCuisineOrVenueTerm(from text: String) -> String? {
        let lower = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return nil }
        for entry in cuisineAndVenueMap {
            if containsPhrase(lower, phrase: entry.cue) {
                return entry.term
            }
        }
        return nil
    }

    public static func extractPlaceQuery(
        from text: String,
        defaultLocation: String,
        recentLocation: String? = nil,
        hasAttachedDocuments: Bool = false
    ) -> PlaceQuery? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let lower = trimmed.lowercased()

        let hasExplicitVenue = explicitVenueCues.contains { containsPhrase(lower, phrase: $0) }
        if hasAttachedDocuments && !hasExplicitVenue {
            return nil
        }

        let hasHomeCooking = homeCookingBlockers.contains { containsPhrase(lower, phrase: $0) }
        let hasStrictDiningOut = ["restaurant", "restaurants", "eat out", "eating out", "dining out"]
            .contains { containsPhrase(lower, phrase: $0) }
        if hasHomeCooking && !hasStrictDiningOut {
            return nil
        }

        let cuisineTerm = extractCuisineOrVenueTerm(from: trimmed)
        let hasDining = containsDiningIntent(in: trimmed)
        let hasLocCue = locationCuePhrases.contains { lower.contains($0) }

        guard hasDining || (cuisineTerm != nil && hasLocCue) else {
            return nil
        }

        var extractedLocation: String? = extractExplicitLocation(from: trimmed)
        let explicitLoc = extractedLocation != nil

        if extractedLocation == nil {
            let asksNearMe = containsPhrase(lower, phrase: "near me")
                || containsPhrase(lower, phrase: "around here")
                || containsPhrase(lower, phrase: "in my city")
                || containsPhrase(lower, phrase: "local")
            let trimmedDefault = defaultLocation.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedRecent = (recentLocation ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

            if asksNearMe {
                extractedLocation = !trimmedDefault.isEmpty ? trimmedDefault : (!trimmedRecent.isEmpty ? trimmedRecent : nil)
            } else {
                extractedLocation = !trimmedRecent.isEmpty ? trimmedRecent : (!trimmedDefault.isEmpty ? trimmedDefault : nil)
            }
        }

        guard let finalLocation = extractedLocation?.trimmingCharacters(in: .whitespacesAndNewlines),
              !finalLocation.isEmpty else {
            return nil
        }

        return PlaceQuery(
            searchTerm: cuisineTerm ?? "restaurants",
            location: finalLocation,
            explicitLocation: explicitLoc
        )
    }

    private static func extractExplicitLocation(from text: String) -> String? {
        // 1. Preposition patterns: "in <place>", "near <place>", "around <place>", "at <place>"
        if let regex = try? NSRegularExpression(pattern: #"\b(?:in|near|around|at)\s+([^?.!]+)"#, options: [.caseInsensitive]) {
            let ns = text as NSString
            let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
            for match in matches {
                let candidateRaw = ns.substring(with: match.range(at: 1))
                let cleaned = cleanLocationFragment(candidateRaw)
                if !cleaned.isEmpty,
                   !nonExplicitPrepositionTargets.contains(cleaned.lowercased()),
                   !rejectedLocations.contains(cleaned.lowercased()) {
                    return cleaned
                }
            }
        }

        // 2. "downtown <place>"
        if let regex = try? NSRegularExpression(pattern: #"\bdowntown\s+([^?.!]+)"#, options: [.caseInsensitive]) {
            let ns = text as NSString
            if let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) {
                let cleaned = cleanLocationFragment(ns.substring(with: match.range(at: 1)))
                if !cleaned.isEmpty && !rejectedLocations.contains(cleaned.lowercased()) {
                    return cleaned
                }
            }
        }

        // 3. Leading city + venue/cuisine pattern (e.g., "Chicago restaurants", "Austin BBQ", "Denver coffee shops")
        let anchorNouns = [
            "restaurants", "restaurant", "dining", "food", "eateries", "bistros",
            "cafes", "cafe", "coffee shops", "coffee", "bakeries", "bakery",
            "breweries", "brewery", "bars", "bbq", "tacos", "sushi", "pizza",
            "ramen", "brunch", "breakfast"
        ]
        let lower = text.lowercased()
        for noun in anchorNouns {
            let escaped = NSRegularExpression.escapedPattern(for: noun)
            if let range = lower.range(of: #"(?<![a-z0-9])"# + escaped + #"(?![a-z0-9])"#, options: .regularExpression) {
                let prefixRaw = String(text[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                let words = prefixRaw.split(whereSeparator: { $0.isWhitespace }).map(String.init)
                if !words.isEmpty && words.count <= 3 {
                    let allValid = words.allSatisfy { w in
                        let clean = w.trimmingCharacters(in: .punctuationCharacters).lowercased()
                        return !clean.isEmpty
                            && !leadingCityStopWords.contains(clean)
                            && !rejectedLocations.contains(clean)
                            && !cuisineAndVenueMap.contains(where: { $0.cue == clean })
                    }
                    if allValid {
                        let candidate = cleanLocationFragment(prefixRaw)
                        if !candidate.isEmpty {
                            return candidate
                        }
                    }
                }
            }
        }

        return nil
    }

    private static func cleanLocationFragment(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = s.lowercased()

        var earliestCut: String.Index? = nil
        for clause in trailingLocationClauses {
            if let r = lower.range(of: clause) {
                let idx = s.index(s.startIndex, offsetBy: lower.distance(from: lower.startIndex, to: r.lowerBound))
                if earliestCut == nil || idx < earliestCut! {
                    earliestCut = idx
                }
            }
        }
        if let cut = earliestCut {
            s = String(s[..<cut])
        }

        // Preserve "City, ST" or "City, Country", otherwise strip trailing ", ..." clauses
        if let commaIdx = s.firstIndex(of: ",") {
            let afterComma = s[s.index(after: commaIdx)...].trimmingCharacters(in: .whitespacesAndNewlines)
            let tokens = afterComma.split(whereSeparator: { $0.isWhitespace })
            if tokens.count > 2 || afterComma.lowercased().hasPrefix("and ") || afterComma.lowercased().hasPrefix("or ") {
                s = String(s[..<commaIdx])
            }
        }

        // Strip trailing meal/time nouns if leftover (e.g. "Chicago for dinner" already cut, "Austin tonight" already cut)
        s = s.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
        if s.lowercased().hasPrefix("the ") && s.count > 4 {
            let rest = String(s.dropFirst(4))
            if rest.lowercased() == "area" || rest.lowercased() == "city" {
                return ""
            }
        }
        guard s.count <= 60 else { return "" }
        return s
    }

    public static func searchPlaces(for query: PlaceQuery, limit: Int = 6) async throws -> PlacesSnapshot {
        let resolved = try await TripService.resolvePlace(query.location)
        if let snapshot = await searchPlacesNear(
            query: query.searchTerm,
            locationName: resolved.displayName,
            latitude: resolved.latitude,
            longitude: resolved.longitude,
            isRegion: resolved.isRegion,
            limit: limit
        ) {
            return snapshot
        }
        throw TripError.placeNotFound("\(query.searchTerm) in \(resolved.displayName)")
    }

    public static func searchPlacesNear(
        query: String,
        locationName: String,
        latitude: Double,
        longitude: Double,
        isRegion: Bool = false,
        limit: Int = 6
    ) async -> PlacesSnapshot? {
        guard limit > 0 else { return nil }
        let center = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        let spanMeters: CLLocationDistance = isRegion ? 80_000 : 16_000
        let region = MKCoordinateRegion(
            center: center,
            latitudinalMeters: spanMeters,
            longitudinalMeters: spanMeters
        )

        var mapItems = await runLocalSearch(
            naturalQuery: query,
            region: region,
            useFoodFilter: true
        )

        if mapItems.isEmpty {
            mapItems = await runLocalSearch(
                naturalQuery: "\(query) in \(locationName)",
                region: region,
                useFoodFilter: false
            )
        }

        let maxMiles = isRegion ? 250.0 : 60.0
        var seenKeys = Set<String>()
        var verified: [VerifiedPlace] = []

        for item in mapItems {
            guard let rawName = item.name?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !rawName.isEmpty,
                  let loc = item.placemark.location else {
                continue
            }

            let dist = TripService.haversineMiles(
                lat1: latitude,
                lon1: longitude,
                lat2: loc.coordinate.latitude,
                lon2: loc.coordinate.longitude
            )
            guard dist <= maxMiles else { continue }

            let pm = item.placemark
            let street = [pm.subThoroughfare, pm.thoroughfare]
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: " ")

            let dedupKey = "\(rawName.lowercased())|\(street.lowercased())"
            guard seenKeys.insert(dedupKey).inserted else { continue }

            let addressParts = [
                street.isEmpty ? nil : street,
                pm.locality,
                pm.administrativeArea
            ]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            let formattedAddress = addressParts.isEmpty ? locationName : addressParts.joined(separator: ", ")

            let categoryLabel = readableCategory(item.pointOfInterestCategory)
            let website = item.url?.absoluteString
            let phone = item.phoneNumber?.trimmingCharacters(in: .whitespacesAndNewlines)

            verified.append(VerifiedPlace(
                name: rawName,
                category: categoryLabel,
                address: formattedAddress,
                city: pm.locality,
                latitude: loc.coordinate.latitude,
                longitude: loc.coordinate.longitude,
                phoneNumber: (phone?.isEmpty == false) ? phone : nil,
                websiteURL: website
            ))

            if verified.count >= limit {
                break
            }
        }

        guard !verified.isEmpty else { return nil }
        return PlacesSnapshot(
            query: query,
            locationName: locationName,
            centerLatitude: latitude,
            centerLongitude: longitude,
            places: verified,
            source: "Apple Maps"
        )
    }

    private static func runLocalSearch(
        naturalQuery: String,
        region: MKCoordinateRegion,
        useFoodFilter: Bool
    ) async -> [MKMapItem] {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = naturalQuery
        request.region = region
        request.resultTypes = .pointOfInterest
        if useFoodFilter {
            request.pointOfInterestFilter = MKPointOfInterestFilter(including: [
                .restaurant, .cafe, .bakery, .brewery, .winery, .foodMarket, .nightlife
            ])
        }
        let search = MKLocalSearch(request: request)
        guard let response = try? await search.start() else {
            return []
        }
        return response.mapItems
    }

    private static func readableCategory(_ category: MKPointOfInterestCategory?) -> String {
        guard let category else { return "Dining" }
        switch category {
        case .restaurant: return "Restaurant"
        case .cafe: return "Cafe"
        case .bakery: return "Bakery"
        case .brewery: return "Brewery"
        case .winery: return "Winery"
        case .foodMarket: return "Food Market"
        case .nightlife: return "Bar & Nightlife"
        default: return "Dining"
        }
    }
}
