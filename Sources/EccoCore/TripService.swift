import Foundation
import MapKit

public struct TripQuery: Equatable {
    public let origin: String
    public let destination: String

    public init(origin: String, destination: String) {
        self.origin = origin
        self.destination = destination
    }
}

public struct TripPlace: Equatable {
    public let displayName: String
    public let latitude: Double
    public let longitude: Double
    public let isRegion: Bool

    public init(displayName: String, latitude: Double, longitude: Double, isRegion: Bool = false) {
        self.displayName = displayName
        self.latitude = latitude
        self.longitude = longitude
        self.isRegion = isRegion
    }
}

public enum TripError: LocalizedError {
    case placeNotFound(String)

    public var errorDescription: String? {
        switch self {
        case .placeNotFound(let place):
            return "Could not find location \"\(place)\"."
        }
    }
}

public enum TripService {
    private static let travelCues: [String] = [
        "road trip", "roadtrip", "trip", "itinerary", "driving", "drive",
        "flying", "fly", "flight", "travel", "how far", "distance",
        "vacation", "getaway", "route"
    ]

    private static let nonTravelDrivePhrases: [String] = [
        "hard drive", "flash drive", "usb drive", "thumb drive",
        "google drive", "onedrive", "external drive", "disk drive"
    ]

    private static let rejectedPlaceNames: Set<String> = [
        "here", "there", "home", "work", "school", "folder", "folders",
        "file", "files", "desktop", "documents", "downloads", "pdf",
        "mac", "macos", "iphone", "ipad", "icloud", "settings",
        "sleep", "bed", "me", "you", "us", "now", "today", "tomorrow"
    ]

    private static let trailingClauses: [String] = [
        " for ", " in ", " on ", " this ", " next ", " with ",
        " by ", " during ", " over ", " and ", " take", " cost",
        " look like", " please", "?", "!"
    ]

    public static func extractTripQuery(from text: String, defaultOrigin: String) -> TripQuery? {
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedText.isEmpty else { return nil }

        var cueCheck = trimmedText.lowercased()
        for phrase in nonTravelDrivePhrases {
            cueCheck = cueCheck.replacingOccurrences(of: phrase, with: "")
        }

        let hasCue = travelCues.contains { cue in
            containsPhrase(cueCheck, phrase: cue)
        }
        guard hasCue else { return nil }

        let fallbackOrigin = defaultOrigin.trimmingCharacters(in: .whitespacesAndNewlines)

        // 1. "from <origin> to <destination>"
        if let fromRange = trimmedText.range(of: #"\bfrom\s+"#, options: [.regularExpression, .caseInsensitive]) {
            let afterFrom = String(trimmedText[fromRange.upperBound...])
            if let toRange = afterFrom.range(of: #"\s+to\s+"#, options: [.regularExpression, .caseInsensitive]) {
                let rawOrigin = String(afterFrom[..<toRange.lowerBound])
                let rawDest = String(afterFrom[toRange.upperBound...])
                if let pair = validatedPair(origin: rawOrigin, destination: rawDest) {
                    return pair
                }
            }
        }

        // 2. "between <origin> and <destination>"
        if let betweenRange = trimmedText.range(of: #"\bbetween\s+"#, options: [.regularExpression, .caseInsensitive]) {
            let afterBetween = String(trimmedText[betweenRange.upperBound...])
            if let andRange = afterBetween.range(of: #"\s+and\s+"#, options: [.regularExpression, .caseInsensitive]) {
                let rawOrigin = String(afterBetween[..<andRange.lowerBound])
                let rawDest = String(afterBetween[andRange.upperBound...])
                if let pair = validatedPair(origin: rawOrigin, destination: rawDest) {
                    return pair
                }
            }
        }

        // 3. "<origin> to <destination>" (e.g., "plan a Dallas to California road trip")
        if let toRange = trimmedText.range(of: #"\s+to\s+"#, options: [.regularExpression, .caseInsensitive]) {
            let leftRaw = String(trimmedText[..<toRange.lowerBound])
            let rightRaw = String(trimmedText[toRange.upperBound...])
            let cleanedLeft = stripLeadingTravelFiller(leftRaw)
            if !cleanedLeft.isEmpty,
               !travelCues.contains(cleanedLeft.lowercased()),
               let pair = validatedPair(origin: cleanedLeft, destination: rightRaw) {
                return pair
            }
        }

        // 4. Destination-only when defaultOrigin is configured
        if !fallbackOrigin.isEmpty {
            let destPatterns = [
                #"(?:road\s*trip|trip|drive|driving|fly|flying|flight|travel)\s+to\s+"#,
                #"\b(?:visit|visiting)\s+"#,
                #"\bhow\s+far\s+is\s+"#
            ]
            for pattern in destPatterns {
                if let range = trimmedText.range(of: pattern, options: [.regularExpression, .caseInsensitive]) {
                    let rawDest = String(trimmedText[range.upperBound...])
                    if let pair = validatedPair(origin: fallbackOrigin, destination: rawDest) {
                        return pair
                    }
                }
            }
        }

        return nil
    }

    private static func containsPhrase(_ haystack: String, phrase: String) -> Bool {
        let escaped = NSRegularExpression.escapedPattern(for: phrase)
        let pattern = "(?<![a-z0-9])" + escaped + "(?![a-z0-9])"
        return haystack.range(of: pattern, options: .regularExpression) != nil
    }

    private static func stripLeadingTravelFiller(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefixes = [
            "please ", "can you ", "could you ", "help me ",
            "plan ", "create ", "make ", "build ",
            "how far is ", "how long is ", "how long does it take to get ",
            "how long to ", "what is the distance ", "what's the distance ",
            "a ", "an ", "the ", "my ", "our ",
            "road trip ", "roadtrip ", "trip ", "drive ", "flight ", "vacation ", "getaway "
        ]
        var changed = true
        while changed {
            changed = false
            // Strip duration adjectives like "5-day " or "3 day "
            if let durRange = s.range(of: #"^\d+[-\s]+days?\s+"#, options: [.regularExpression, .caseInsensitive]) {
                s = String(s[durRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                changed = true
                continue
            }
            let lower = s.lowercased()
            for prefix in prefixes {
                if lower.hasPrefix(prefix) {
                    s = String(s.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                    changed = true
                    break
                }
            }
        }
        if travelCues.contains(s.lowercased()) {
            return ""
        }
        return s
    }

    private static func cleanPlaceFragment(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // Strip leading "the " only when followed by non-country words? Keep "The Hague", etc., just strip quotes.
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: "\"'“”"))

        // Cut at earliest trailing clause marker
        var earliestCut: String.Index? = nil
        let lower = s.lowercased()
        for clause in trailingClauses {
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

        // Strip trailing travel nouns like "road trip", "trip", "itinerary", "drive", "flight", "vacation"
        let trailingNouns = [
            "road trip", "roadtrip", "itinerary", "vacation", "getaway",
            "trip", "drive", "flight", "route"
        ]
        var trimmedLoop = true
        while trimmedLoop {
            trimmedLoop = false
            s = s.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
            let low = s.lowercased()
            for noun in trailingNouns {
                if low.hasSuffix(" " + noun) {
                    s = String(s.dropLast(noun.count + 1))
                    trimmedLoop = true
                    break
                }
            }
        }

        // Remove leading articles like "a " or "my " if leftover
        for art in ["my ", "our "] {
            if s.lowercased().hasPrefix(art) {
                s = String(s.dropFirst(art.count))
            }
        }

        return s.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
    }

    private static func validatedPair(origin rawOrigin: String, destination rawDest: String) -> TripQuery? {
        let origin = cleanPlaceFragment(rawOrigin)
        let dest = cleanPlaceFragment(rawDest)
        guard !origin.isEmpty, !dest.isEmpty,
              origin.count <= 60, dest.count <= 60 else {
            return nil
        }
        let oLow = origin.lowercased()
        let dLow = dest.lowercased()
        guard oLow != dLow,
              !rejectedPlaceNames.contains(oLow),
              !rejectedPlaceNames.contains(dLow) else {
            return nil
        }
        return TripQuery(origin: origin, destination: dest)
    }

    // MARK: - 3-Tier Geocoding

    private struct BuiltInEntry {
        let keys: [String]
        let place: TripPlace
    }

    private static let builtInPlaces: [BuiltInEntry] = [
        // 50 US States + DC (primary travel hubs, isRegion: true)
        BuiltInEntry(keys: ["alabama", "al"], place: TripPlace(displayName: "Alabama (Birmingham area)", latitude: 33.5186, longitude: -86.8104, isRegion: true)),
        BuiltInEntry(keys: ["alaska", "ak"], place: TripPlace(displayName: "Alaska (Anchorage, AK)", latitude: 61.2181, longitude: -149.9003, isRegion: true)),
        BuiltInEntry(keys: ["arizona", "az"], place: TripPlace(displayName: "Arizona (Phoenix area)", latitude: 33.4484, longitude: -112.0740, isRegion: true)),
        BuiltInEntry(keys: ["arkansas", "ar"], place: TripPlace(displayName: "Arkansas (Little Rock area)", latitude: 34.7465, longitude: -92.2896, isRegion: true)),
        BuiltInEntry(keys: ["california", "ca", "calif", "socal", "southern california"], place: TripPlace(displayName: "California (Los Angeles area)", latitude: 34.0522, longitude: -118.2437, isRegion: true)),
        BuiltInEntry(keys: ["northern california", "norcal", "bay area"], place: TripPlace(displayName: "Northern California (San Francisco area)", latitude: 37.7749, longitude: -122.4194, isRegion: true)),
        BuiltInEntry(keys: ["colorado", "co"], place: TripPlace(displayName: "Colorado (Denver area)", latitude: 39.7392, longitude: -104.9903, isRegion: true)),
        BuiltInEntry(keys: ["connecticut", "ct"], place: TripPlace(displayName: "Connecticut (Hartford area)", latitude: 41.7658, longitude: -72.6734, isRegion: true)),
        BuiltInEntry(keys: ["delaware", "de"], place: TripPlace(displayName: "Delaware (Wilmington area)", latitude: 39.7391, longitude: -75.5398, isRegion: true)),
        BuiltInEntry(keys: ["florida", "fl"], place: TripPlace(displayName: "Florida (Orlando area)", latitude: 28.5383, longitude: -81.3792, isRegion: true)),
        BuiltInEntry(keys: ["georgia", "ga"], place: TripPlace(displayName: "Georgia (Atlanta area)", latitude: 33.7490, longitude: -84.3880, isRegion: true)),
        BuiltInEntry(keys: ["hawaii", "hi"], place: TripPlace(displayName: "Hawaii (Honolulu, HI)", latitude: 21.3069, longitude: -157.8583, isRegion: true)),
        BuiltInEntry(keys: ["idaho", "id"], place: TripPlace(displayName: "Idaho (Boise area)", latitude: 43.6150, longitude: -116.2023, isRegion: true)),
        BuiltInEntry(keys: ["illinois", "il"], place: TripPlace(displayName: "Illinois (Chicago area)", latitude: 41.8781, longitude: -87.6298, isRegion: true)),
        BuiltInEntry(keys: ["indiana", "in"], place: TripPlace(displayName: "Indiana (Indianapolis area)", latitude: 39.7684, longitude: -86.1581, isRegion: true)),
        BuiltInEntry(keys: ["iowa", "ia"], place: TripPlace(displayName: "Iowa (Des Moines area)", latitude: 41.5868, longitude: -93.6250, isRegion: true)),
        BuiltInEntry(keys: ["kansas", "ks"], place: TripPlace(displayName: "Kansas (Wichita area)", latitude: 37.6872, longitude: -97.3301, isRegion: true)),
        BuiltInEntry(keys: ["kentucky", "ky"], place: TripPlace(displayName: "Kentucky (Louisville area)", latitude: 38.2527, longitude: -85.7585, isRegion: true)),
        BuiltInEntry(keys: ["louisiana", "la state"], place: TripPlace(displayName: "Louisiana (New Orleans area)", latitude: 29.9511, longitude: -90.0715, isRegion: true)),
        BuiltInEntry(keys: ["maine", "me"], place: TripPlace(displayName: "Maine (Portland, ME area)", latitude: 43.6591, longitude: -70.2568, isRegion: true)),
        BuiltInEntry(keys: ["maryland", "md"], place: TripPlace(displayName: "Maryland (Baltimore area)", latitude: 39.2904, longitude: -76.6122, isRegion: true)),
        BuiltInEntry(keys: ["massachusetts", "ma"], place: TripPlace(displayName: "Massachusetts (Boston area)", latitude: 42.3601, longitude: -71.0589, isRegion: true)),
        BuiltInEntry(keys: ["michigan", "mi"], place: TripPlace(displayName: "Michigan (Detroit area)", latitude: 42.3314, longitude: -83.0458, isRegion: true)),
        BuiltInEntry(keys: ["minnesota", "mn"], place: TripPlace(displayName: "Minnesota (Minneapolis area)", latitude: 44.9778, longitude: -93.2650, isRegion: true)),
        BuiltInEntry(keys: ["mississippi", "ms"], place: TripPlace(displayName: "Mississippi (Jackson area)", latitude: 32.2988, longitude: -90.1848, isRegion: true)),
        BuiltInEntry(keys: ["missouri", "mo"], place: TripPlace(displayName: "Missouri (St. Louis area)", latitude: 38.6270, longitude: -90.1994, isRegion: true)),
        BuiltInEntry(keys: ["montana", "mt"], place: TripPlace(displayName: "Montana (Bozeman area)", latitude: 45.6770, longitude: -111.0429, isRegion: true)),
        BuiltInEntry(keys: ["nebraska", "ne"], place: TripPlace(displayName: "Nebraska (Omaha area)", latitude: 41.2565, longitude: -95.9345, isRegion: true)),
        BuiltInEntry(keys: ["nevada", "nv"], place: TripPlace(displayName: "Nevada (Las Vegas area)", latitude: 36.1699, longitude: -115.1398, isRegion: true)),
        BuiltInEntry(keys: ["new hampshire", "nh"], place: TripPlace(displayName: "New Hampshire (Concord area)", latitude: 43.2081, longitude: -71.5376, isRegion: true)),
        BuiltInEntry(keys: ["new jersey", "nj"], place: TripPlace(displayName: "New Jersey (Newark area)", latitude: 40.7357, longitude: -74.1724, isRegion: true)),
        BuiltInEntry(keys: ["new mexico", "nm"], place: TripPlace(displayName: "New Mexico (Santa Fe area)", latitude: 35.6870, longitude: -105.9378, isRegion: true)),
        BuiltInEntry(keys: ["new york state", "ny state", "upstate new york"], place: TripPlace(displayName: "New York State (Albany area)", latitude: 42.6526, longitude: -73.7562, isRegion: true)),
        BuiltInEntry(keys: ["north carolina", "nc"], place: TripPlace(displayName: "North Carolina (Charlotte area)", latitude: 35.2271, longitude: -80.8431, isRegion: true)),
        BuiltInEntry(keys: ["north dakota", "nd"], place: TripPlace(displayName: "North Dakota (Fargo area)", latitude: 46.8772, longitude: -96.7898, isRegion: true)),
        BuiltInEntry(keys: ["ohio", "oh"], place: TripPlace(displayName: "Ohio (Columbus area)", latitude: 39.9612, longitude: -82.9988, isRegion: true)),
        BuiltInEntry(keys: ["oklahoma", "ok"], place: TripPlace(displayName: "Oklahoma (Oklahoma City area)", latitude: 35.4676, longitude: -97.5164, isRegion: true)),
        BuiltInEntry(keys: ["oregon", "or"], place: TripPlace(displayName: "Oregon (Portland area)", latitude: 45.5152, longitude: -122.6784, isRegion: true)),
        BuiltInEntry(keys: ["pennsylvania", "pa"], place: TripPlace(displayName: "Pennsylvania (Philadelphia area)", latitude: 39.9526, longitude: -75.1652, isRegion: true)),
        BuiltInEntry(keys: ["rhode island", "ri"], place: TripPlace(displayName: "Rhode Island (Providence area)", latitude: 41.8240, longitude: -71.4128, isRegion: true)),
        BuiltInEntry(keys: ["south carolina", "sc"], place: TripPlace(displayName: "South Carolina (Charleston area)", latitude: 32.7765, longitude: -79.9311, isRegion: true)),
        BuiltInEntry(keys: ["south dakota", "sd"], place: TripPlace(displayName: "South Dakota (Rapid City area)", latitude: 44.0805, longitude: -103.2310, isRegion: true)),
        BuiltInEntry(keys: ["tennessee", "tn"], place: TripPlace(displayName: "Tennessee (Nashville area)", latitude: 36.1627, longitude: -86.7816, isRegion: true)),
        BuiltInEntry(keys: ["texas", "tx"], place: TripPlace(displayName: "Texas (Austin area)", latitude: 30.2672, longitude: -97.7431, isRegion: true)),
        BuiltInEntry(keys: ["utah", "ut"], place: TripPlace(displayName: "Utah (Salt Lake City area)", latitude: 40.7608, longitude: -111.8910, isRegion: true)),
        BuiltInEntry(keys: ["vermont", "vt"], place: TripPlace(displayName: "Vermont (Burlington area)", latitude: 44.4759, longitude: -73.2121, isRegion: true)),
        BuiltInEntry(keys: ["virginia", "va"], place: TripPlace(displayName: "Virginia (Richmond area)", latitude: 37.5407, longitude: -77.4360, isRegion: true)),
        BuiltInEntry(keys: ["washington state", "wa state"], place: TripPlace(displayName: "Washington State (Seattle area)", latitude: 47.6062, longitude: -122.3321, isRegion: true)),
        BuiltInEntry(keys: ["west virginia", "wv"], place: TripPlace(displayName: "West Virginia (Charleston area)", latitude: 38.3498, longitude: -81.6326, isRegion: true)),
        BuiltInEntry(keys: ["wisconsin", "wi"], place: TripPlace(displayName: "Wisconsin (Madison area)", latitude: 43.0731, longitude: -89.4012, isRegion: true)),
        BuiltInEntry(keys: ["wyoming", "wy"], place: TripPlace(displayName: "Wyoming (Jackson area)", latitude: 43.4799, longitude: -110.7624, isRegion: true)),
        BuiltInEntry(keys: ["washington dc", "washington d.c.", "dc", "district of columbia"], place: TripPlace(displayName: "Washington, DC", latitude: 38.9072, longitude: -77.0369, isRegion: false)),

        // Major US Cities & Parks
        BuiltInEntry(keys: ["dallas", "dallas tx", "dallas texas", "dfw"], place: TripPlace(displayName: "Dallas, TX", latitude: 32.7767, longitude: -96.7970, isRegion: false)),
        BuiltInEntry(keys: ["fort worth", "fort worth tx", "fort worth texas"], place: TripPlace(displayName: "Fort Worth, TX", latitude: 32.7555, longitude: -97.3308, isRegion: false)),
        BuiltInEntry(keys: ["austin", "austin tx", "austin texas"], place: TripPlace(displayName: "Austin, TX", latitude: 30.2672, longitude: -97.7431, isRegion: false)),
        BuiltInEntry(keys: ["houston", "houston tx", "houston texas"], place: TripPlace(displayName: "Houston, TX", latitude: 29.7604, longitude: -95.3698, isRegion: false)),
        BuiltInEntry(keys: ["san antonio", "san antonio tx", "san antonio texas"], place: TripPlace(displayName: "San Antonio, TX", latitude: 29.4241, longitude: -98.4936, isRegion: false)),
        BuiltInEntry(keys: ["chicago", "chicago il", "chicago illinois"], place: TripPlace(displayName: "Chicago, IL", latitude: 41.8781, longitude: -87.6298, isRegion: false)),
        BuiltInEntry(keys: ["new york", "nyc", "new york city", "manhattan", "ny"], place: TripPlace(displayName: "New York, NY", latitude: 40.7128, longitude: -74.0060, isRegion: false)),
        BuiltInEntry(keys: ["los angeles", "la", "los angeles ca", "los angeles california"], place: TripPlace(displayName: "Los Angeles, CA", latitude: 34.0522, longitude: -118.2437, isRegion: false)),
        BuiltInEntry(keys: ["san francisco", "sf", "san francisco ca", "san francisco california"], place: TripPlace(displayName: "San Francisco, CA", latitude: 37.7749, longitude: -122.4194, isRegion: false)),
        BuiltInEntry(keys: ["san diego", "san diego ca", "san diego california"], place: TripPlace(displayName: "San Diego, CA", latitude: 32.7157, longitude: -117.1611, isRegion: false)),
        BuiltInEntry(keys: ["sacramento", "sacramento ca"], place: TripPlace(displayName: "Sacramento, CA", latitude: 38.5816, longitude: -121.4944, isRegion: false)),
        BuiltInEntry(keys: ["san jose", "san jose ca"], place: TripPlace(displayName: "San Jose, CA", latitude: 37.3382, longitude: -121.8863, isRegion: false)),
        BuiltInEntry(keys: ["seattle", "seattle wa", "seattle washington"], place: TripPlace(displayName: "Seattle, WA", latitude: 47.6062, longitude: -122.3321, isRegion: false)),
        BuiltInEntry(keys: ["portland", "portland or", "portland oregon"], place: TripPlace(displayName: "Portland, OR", latitude: 45.5152, longitude: -122.6784, isRegion: false)),
        BuiltInEntry(keys: ["denver", "denver co", "denver colorado"], place: TripPlace(displayName: "Denver, CO", latitude: 39.7392, longitude: -104.9903, isRegion: false)),
        BuiltInEntry(keys: ["miami", "miami fl", "miami florida"], place: TripPlace(displayName: "Miami, FL", latitude: 25.7617, longitude: -80.1918, isRegion: false)),
        BuiltInEntry(keys: ["orlando", "orlando fl", "orlando florida"], place: TripPlace(displayName: "Orlando, FL", latitude: 28.5383, longitude: -81.3792, isRegion: false)),
        BuiltInEntry(keys: ["tampa", "tampa fl", "tampa florida"], place: TripPlace(displayName: "Tampa, FL", latitude: 27.9506, longitude: -82.4572, isRegion: false)),
        BuiltInEntry(keys: ["atlanta", "atlanta ga", "atlanta georgia"], place: TripPlace(displayName: "Atlanta, GA", latitude: 33.7490, longitude: -84.3880, isRegion: false)),
        BuiltInEntry(keys: ["boston", "boston ma", "boston massachusetts"], place: TripPlace(displayName: "Boston, MA", latitude: 42.3601, longitude: -71.0589, isRegion: false)),
        BuiltInEntry(keys: ["phoenix", "phoenix az", "phoenix arizona"], place: TripPlace(displayName: "Phoenix, AZ", latitude: 33.4484, longitude: -112.0740, isRegion: false)),
        BuiltInEntry(keys: ["scottsdale", "scottsdale az"], place: TripPlace(displayName: "Scottsdale, AZ", latitude: 33.4942, longitude: -111.9261, isRegion: false)),
        BuiltInEntry(keys: ["las vegas", "vegas", "las vegas nv", "las vegas nevada"], place: TripPlace(displayName: "Las Vegas, NV", latitude: 36.1699, longitude: -115.1398, isRegion: false)),
        BuiltInEntry(keys: ["nashville", "nashville tn", "nashville tennessee"], place: TripPlace(displayName: "Nashville, TN", latitude: 36.1627, longitude: -86.7816, isRegion: false)),
        BuiltInEntry(keys: ["new orleans", "nola", "new orleans la"], place: TripPlace(displayName: "New Orleans, LA", latitude: 29.9511, longitude: -90.0715, isRegion: false)),
        BuiltInEntry(keys: ["philadelphia", "philly", "philadelphia pa"], place: TripPlace(displayName: "Philadelphia, PA", latitude: 39.9526, longitude: -75.1652, isRegion: false)),
        BuiltInEntry(keys: ["minneapolis", "minneapolis mn"], place: TripPlace(displayName: "Minneapolis, MN", latitude: 44.9778, longitude: -93.2650, isRegion: false)),
        BuiltInEntry(keys: ["detroit", "detroit mi"], place: TripPlace(displayName: "Detroit, MI", latitude: 42.3314, longitude: -83.0458, isRegion: false)),
        BuiltInEntry(keys: ["salt lake city", "slc", "salt lake city ut"], place: TripPlace(displayName: "Salt Lake City, UT", latitude: 40.7608, longitude: -111.8910, isRegion: false)),
        BuiltInEntry(keys: ["madison", "madison wi", "madison wisconsin"], place: TripPlace(displayName: "Madison, WI", latitude: 43.0731, longitude: -89.4012, isRegion: false)),
        BuiltInEntry(keys: ["milwaukee", "milwaukee wi"], place: TripPlace(displayName: "Milwaukee, WI", latitude: 43.0389, longitude: -87.9065, isRegion: false)),
        BuiltInEntry(keys: ["charlotte", "charlotte nc"], place: TripPlace(displayName: "Charlotte, NC", latitude: 35.2271, longitude: -80.8431, isRegion: false)),
        BuiltInEntry(keys: ["raleigh", "raleigh nc"], place: TripPlace(displayName: "Raleigh, NC", latitude: 35.7796, longitude: -78.6382, isRegion: false)),
        BuiltInEntry(keys: ["indianapolis", "indianapolis in"], place: TripPlace(displayName: "Indianapolis, IN", latitude: 39.7684, longitude: -86.1581, isRegion: false)),
        BuiltInEntry(keys: ["columbus", "columbus oh"], place: TripPlace(displayName: "Columbus, OH", latitude: 39.9612, longitude: -82.9988, isRegion: false)),
        BuiltInEntry(keys: ["kansas city", "kansas city mo", "kansas city ks"], place: TripPlace(displayName: "Kansas City, MO", latitude: 39.0997, longitude: -94.5786, isRegion: false)),
        BuiltInEntry(keys: ["st. louis", "st louis", "saint louis"], place: TripPlace(displayName: "St. Louis, MO", latitude: 38.6270, longitude: -90.1994, isRegion: false)),
        BuiltInEntry(keys: ["honolulu", "oahu"], place: TripPlace(displayName: "Honolulu, HI", latitude: 21.3069, longitude: -157.8583, isRegion: false)),
        BuiltInEntry(keys: ["maui", "kahului"], place: TripPlace(displayName: "Maui, HI", latitude: 20.7984, longitude: -156.3319, isRegion: false)),
        BuiltInEntry(keys: ["anchorage", "anchorage ak"], place: TripPlace(displayName: "Anchorage, AK", latitude: 61.2181, longitude: -149.9003, isRegion: false)),

        // Parks & Landmarks
        BuiltInEntry(keys: ["grand canyon", "grand canyon national park"], place: TripPlace(displayName: "Grand Canyon, AZ", latitude: 36.0544, longitude: -112.1401, isRegion: false)),
        BuiltInEntry(keys: ["yellowstone", "yellowstone national park"], place: TripPlace(displayName: "Yellowstone National Park, WY", latitude: 44.4280, longitude: -110.5885, isRegion: false)),
        BuiltInEntry(keys: ["yosemite", "yosemite national park"], place: TripPlace(displayName: "Yosemite National Park, CA", latitude: 37.8651, longitude: -119.5383, isRegion: false)),
        BuiltInEntry(keys: ["napa valley", "napa", "napa ca"], place: TripPlace(displayName: "Napa Valley, CA", latitude: 38.2975, longitude: -122.2869, isRegion: false)),
        BuiltInEntry(keys: ["lake tahoe", "tahoe"], place: TripPlace(displayName: "Lake Tahoe, CA/NV", latitude: 39.0968, longitude: -120.0324, isRegion: false)),
        BuiltInEntry(keys: ["zion", "zion national park"], place: TripPlace(displayName: "Zion National Park, UT", latitude: 37.2982, longitude: -113.0263, isRegion: false)),
        BuiltInEntry(keys: ["banff", "banff national park"], place: TripPlace(displayName: "Banff, Alberta", latitude: 51.1784, longitude: -115.5708, isRegion: false)),

        // International Cities & Countries
        BuiltInEntry(keys: ["toronto"], place: TripPlace(displayName: "Toronto, Canada", latitude: 43.6532, longitude: -79.3832, isRegion: false)),
        BuiltInEntry(keys: ["vancouver"], place: TripPlace(displayName: "Vancouver, Canada", latitude: 49.2827, longitude: -123.1207, isRegion: false)),
        BuiltInEntry(keys: ["montreal"], place: TripPlace(displayName: "Montreal, Canada", latitude: 45.5017, longitude: -73.5673, isRegion: false)),
        BuiltInEntry(keys: ["mexico city", "cdmx"], place: TripPlace(displayName: "Mexico City, Mexico", latitude: 19.4326, longitude: -99.1332, isRegion: false)),
        BuiltInEntry(keys: ["cancun", "cancún"], place: TripPlace(displayName: "Cancun, Mexico", latitude: 21.1619, longitude: -86.8515, isRegion: false)),
        BuiltInEntry(keys: ["london"], place: TripPlace(displayName: "London, UK", latitude: 51.5072, longitude: -0.1276, isRegion: false)),
        BuiltInEntry(keys: ["paris"], place: TripPlace(displayName: "Paris, France", latitude: 48.8566, longitude: 2.3522, isRegion: false)),
        BuiltInEntry(keys: ["tokyo"], place: TripPlace(displayName: "Tokyo, Japan", latitude: 35.6762, longitude: 139.6503, isRegion: false)),
        BuiltInEntry(keys: ["rome"], place: TripPlace(displayName: "Rome, Italy", latitude: 41.9028, longitude: 12.4964, isRegion: false)),
        BuiltInEntry(keys: ["barcelona"], place: TripPlace(displayName: "Barcelona, Spain", latitude: 41.3874, longitude: 2.1686, isRegion: false)),
        BuiltInEntry(keys: ["amsterdam"], place: TripPlace(displayName: "Amsterdam, Netherlands", latitude: 52.3676, longitude: 4.9041, isRegion: false)),
        BuiltInEntry(keys: ["dublin"], place: TripPlace(displayName: "Dublin, Ireland", latitude: 53.3498, longitude: -6.2603, isRegion: false)),
        BuiltInEntry(keys: ["sydney"], place: TripPlace(displayName: "Sydney, Australia", latitude: -33.8688, longitude: 151.2093, isRegion: false)),
        BuiltInEntry(keys: ["canada"], place: TripPlace(displayName: "Canada (Toronto area)", latitude: 43.6532, longitude: -79.3832, isRegion: true)),
        BuiltInEntry(keys: ["mexico"], place: TripPlace(displayName: "Mexico (Mexico City area)", latitude: 19.4326, longitude: -99.1332, isRegion: true)),
        BuiltInEntry(keys: ["japan"], place: TripPlace(displayName: "Japan (Tokyo area)", latitude: 35.6762, longitude: 139.6503, isRegion: true)),
        BuiltInEntry(keys: ["france"], place: TripPlace(displayName: "France (Paris area)", latitude: 48.8566, longitude: 2.3522, isRegion: true)),
        BuiltInEntry(keys: ["italy"], place: TripPlace(displayName: "Italy (Rome area)", latitude: 41.9028, longitude: 12.4964, isRegion: true)),
        BuiltInEntry(keys: ["uk", "united kingdom", "england"], place: TripPlace(displayName: "United Kingdom (London area)", latitude: 51.5072, longitude: -0.1276, isRegion: true)),
        BuiltInEntry(keys: ["spain"], place: TripPlace(displayName: "Spain (Madrid area)", latitude: 40.4168, longitude: -3.7038, isRegion: true)),
        BuiltInEntry(keys: ["germany"], place: TripPlace(displayName: "Germany (Berlin area)", latitude: 52.5200, longitude: 13.4050, isRegion: true)),
        BuiltInEntry(keys: ["australia"], place: TripPlace(displayName: "Australia (Sydney area)", latitude: -33.8688, longitude: 151.2093, isRegion: true)),
        BuiltInEntry(keys: ["europe"], place: TripPlace(displayName: "Europe (Paris/Central area)", latitude: 48.8566, longitude: 2.3522, isRegion: true))
    ]

    public static func resolveBuiltInPlace(_ query: String) -> TripPlace? {
        let normalized = normalizePlaceKey(query)
        guard !normalized.isEmpty else { return nil }

        for entry in builtInPlaces {
            if entry.keys.contains(normalized) {
                return entry.place
            }
        }
        return nil
    }

    private static func normalizePlaceKey(_ query: String) -> String {
        var s = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        s = s.replacingOccurrences(of: ",", with: " ")
        s = s.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")

        for suffix in [" united states", " usa", " us", " u.s.", " u.s.a."] {
            if s.hasSuffix(suffix) && s.count > suffix.count {
                s = String(s.dropLast(suffix.count)).trimmingCharacters(in: .whitespaces)
            }
        }
        return s
    }

    public static func resolvePlace(_ query: String) async throws -> TripPlace {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw TripError.placeNotFound(query) }

        // Tier 1: Built-in table
        if let builtIn = resolveBuiltInPlace(trimmed) {
            return builtIn
        }

        // Tier 2: Native Apple Maps (MapKit)
        if let applePlace = await resolvePlaceWithAppleMaps(trimmed) {
            return applePlace
        }

        // Tier 3: Open-Meteo Geocoding API
        if let openMeteo = try? await geocodeOpenMeteo(trimmed) {
            return openMeteo
        }

        // Tier 4: Nominatim fallback
        if let nominatim = try? await geocodeNominatim(trimmed) {
            return nominatim
        }

        throw TripError.placeNotFound(trimmed)
    }

    public static func resolvePlaceWithAppleMaps(_ query: String) async -> TripPlace? {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        let search = MKLocalSearch(request: request)
        guard let response = try? await search.start(),
              let item = response.mapItems.first,
              let location = item.placemark.location else {
            return nil
        }
        let pm = item.placemark
        let primary = pm.locality ?? item.name ?? pm.administrativeArea ?? query
        let admin = pm.administrativeArea ?? ""
        let country = pm.country ?? ""
        let display: String
        if !admin.isEmpty && admin != primary {
            display = "\(primary), \(admin)"
        } else if !country.isEmpty && country != primary && country != "United States" {
            display = "\(primary), \(country)"
        } else {
            display = primary
        }
        return TripPlace(
            displayName: display,
            latitude: location.coordinate.latitude,
            longitude: location.coordinate.longitude,
            isRegion: false
        )
    }

    private static func geocodeOpenMeteo(_ query: String) async throws -> TripPlace? {
        let parts = query.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let searchName = parts.first ?? query
        let qualifier = parts.count > 1 ? parts.dropFirst().joined(separator: " ").lowercased() : ""

        guard let encoded = searchName.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://geocoding-api.open-meteo.com/v1/search?name=\(encoded)&count=5&language=en&format=json") else {
            return nil
        }

        var req = URLRequest(url: url)
        req.timeoutInterval = 8
        let (data, _) = try await URLSession.shared.data(for: req)
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = root["results"] as? [[String: Any]],
              !results.isEmpty else {
            return nil
        }

        var chosen = results[0]
        if !qualifier.isEmpty {
            if let matched = results.first(where: { item in
                let admin1 = (item["admin1"] as? String ?? "").lowercased()
                let country = (item["country"] as? String ?? "").lowercased()
                let cc = (item["country_code"] as? String ?? "").lowercased()
                return admin1.contains(qualifier) || qualifier.contains(admin1) && !admin1.isEmpty
                    || country.contains(qualifier) || cc == qualifier
            }) {
                chosen = matched
            }
        } else {
            // Prefer highest population result
            chosen = results.max(by: { a, b in
                let popA = a["population"] as? Int ?? 0
                let popB = b["population"] as? Int ?? 0
                return popA < popB
            }) ?? results[0]
        }

        guard let lat = chosen["latitude"] as? Double,
              let lon = chosen["longitude"] as? Double else {
            return nil
        }
        let name = chosen["name"] as? String ?? searchName
        let admin1 = chosen["admin1"] as? String ?? ""
        let country = chosen["country"] as? String ?? ""
        let display: String
        if !admin1.isEmpty && admin1 != name {
            display = "\(name), \(admin1)"
        } else if !country.isEmpty && country != name {
            display = "\(name), \(country)"
        } else {
            display = name
        }
        return TripPlace(displayName: display, latitude: lat, longitude: lon, isRegion: false)
    }

    private static func geocodeNominatim(_ query: String) async throws -> TripPlace? {
        guard let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://nominatim.openstreetmap.org/search?q=\(encoded)&format=json&limit=1") else {
            return nil
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 6
        req.setValue("Ecco/2.0 (macOS personal assistant)", forHTTPHeaderField: "User-Agent")
        let (data, _) = try await URLSession.shared.data(for: req)
        guard let arr = try JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              let first = arr.first,
              let latStr = first["lat"] as? String,
              let lonStr = first["lon"] as? String,
              let lat = Double(latStr),
              let lon = Double(lonStr) else {
            return nil
        }
        let rawDisplay = first["display_name"] as? String ?? query
        let shortDisplay = rawDisplay.split(separator: ",").prefix(2).map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: ", ")
        return TripPlace(displayName: shortDisplay.isEmpty ? query : shortDisplay, latitude: lat, longitude: lon, isRegion: false)
    }

    // MARK: - Distance, Routing & Snapshot

    public static func haversineMiles(lat1: Double, lon1: Double, lat2: Double, lon2: Double) -> Double {
        let earthRadiusMiles = 3958.7613
        let dLat = (lat2 - lat1) * .pi / 180.0
        let dLon = (lon2 - lon1) * .pi / 180.0
        let rLat1 = lat1 * .pi / 180.0
        let rLat2 = lat2 * .pi / 180.0
        let a = sin(dLat / 2.0) * sin(dLat / 2.0)
            + cos(rLat1) * cos(rLat2) * sin(dLon / 2.0) * sin(dLon / 2.0)
        let c = 2.0 * atan2(sqrt(a), sqrt(max(0.0, 1.0 - a)))
        return earthRadiusMiles * c
    }

    public static func downsampleCoordinates(_ coords: [TripCoordinate], maxPoints: Int = 100) -> [TripCoordinate] {
        guard maxPoints >= 2, coords.count > maxPoints else { return coords }
        var result: [TripCoordinate] = []
        result.reserveCapacity(maxPoints)
        let step = Double(coords.count - 1) / Double(maxPoints - 1)
        for i in 0..<(maxPoints - 1) {
            let idx = min(coords.count - 1, Int((Double(i) * step).rounded()))
            result.append(coords[idx])
        }
        if let last = coords.last {
            result.append(last)
        }
        return result
    }

    public static func computeDayMilestones(route: [TripCoordinate], drivingDays: Int) -> [TripMilestone] {
        guard drivingDays >= 2, route.count >= 4 else { return [] }
        var milestones: [TripMilestone] = []
        for night in 1..<drivingDays {
            let fraction = Double(night) / Double(drivingDays)
            let idx = min(route.count - 2, max(1, Int((Double(route.count - 1) * fraction).rounded())))
            milestones.append(TripMilestone(
                id: "night-\(night)",
                label: "Night \(night)",
                coordinate: route[idx]
            ))
        }
        return milestones
    }

    public static func buildSnapshot(
        origin: TripPlace,
        destination: TripPlace,
        osrmDistanceMeters: Double?,
        osrmDurationSeconds: Double?,
        osrmNoRoute: Bool,
        routeCoordinates: [TripCoordinate] = [],
        routeSource: String? = nil
    ) -> TripSnapshot {
        let airMiles = max(1, Int(haversineMiles(
            lat1: origin.latitude,
            lon1: origin.longitude,
            lat2: destination.latitude,
            lon2: destination.longitude
        ).rounded()))

        let drivingMiles: Int?
        let drivingKm: Int?
        let drivingMinutes: Int?
        let isDrivable: Bool
        let isEstimated: Bool

        if osrmNoRoute {
            drivingMiles = nil
            drivingKm = nil
            drivingMinutes = nil
            isDrivable = false
            isEstimated = false
        } else if let meters = osrmDistanceMeters, let seconds = osrmDurationSeconds, meters > 0 {
            drivingMiles = max(1, Int((meters / 1609.344).rounded()))
            drivingKm = max(1, Int((meters / 1000.0).rounded()))
            drivingMinutes = max(1, Int((seconds / 60.0).rounded()))
            isDrivable = true
            isEstimated = false
        } else if isLikelyMainlandNorthAmerica(origin) && isLikelyMainlandNorthAmerica(destination) {
            let estMiles = max(1, Int((Double(airMiles) * 1.18).rounded()))
            drivingMiles = estMiles
            drivingKm = max(1, Int((Double(estMiles) * 1.609344).rounded()))
            drivingMinutes = max(5, Int(((Double(estMiles) / 60.0) * 60.0).rounded()))
            isDrivable = true
            isEstimated = true
        } else {
            drivingMiles = nil
            drivingKm = nil
            drivingMinutes = nil
            isDrivable = false
            isEstimated = true
        }

        let estimatedFlightMinutes: Int? = airMiles >= 120
            ? Int((((Double(airMiles) / 500.0) + 0.5) * 60.0).rounded())
            : nil

        let recommendedDrivingDays: Int? = drivingMinutes.map { mins in
            max(1, Int(ceil(Double(mins) / (7.5 * 60.0))))
        }

        let recommendedMode: String
        if !isDrivable {
            recommendedMode = "Fly (no driving route)"
        } else if let driveMin = drivingMinutes {
            let driveHours = Double(driveMin) / 60.0
            if driveHours <= 5.5 {
                recommendedMode = "Drive"
            } else if driveHours <= 10.0 {
                recommendedMode = "Drive (full day) or Fly"
            } else {
                let days = recommendedDrivingDays ?? 2
                recommendedMode = "Fly (or \(days)-day road trip)"
            }
        } else {
            recommendedMode = "Fly"
        }

        let milestones = isDrivable
            ? computeDayMilestones(route: routeCoordinates, drivingDays: recommendedDrivingDays ?? 1)
            : []

        return TripSnapshot(
            originName: origin.displayName,
            destinationName: destination.displayName,
            originIsRegion: origin.isRegion,
            destinationIsRegion: destination.isRegion,
            airDistanceMiles: airMiles,
            drivingDistanceMiles: drivingMiles,
            drivingDistanceKm: drivingKm,
            drivingDurationMinutes: drivingMinutes,
            isDrivable: isDrivable,
            isEstimated: isEstimated,
            estimatedFlightMinutes: estimatedFlightMinutes,
            recommendedDrivingDays: recommendedDrivingDays,
            recommendedMode: recommendedMode,
            originCoordinate: TripCoordinate(latitude: origin.latitude, longitude: origin.longitude),
            destinationCoordinate: TripCoordinate(latitude: destination.latitude, longitude: destination.longitude),
            routeCoordinates: routeCoordinates,
            milestones: milestones,
            routeSource: routeSource
        )
    }

    private static func isLikelyMainlandNorthAmerica(_ place: TripPlace) -> Bool {
        let lower = place.displayName.lowercased()
        let islandMarkers = ["hawaii", "honolulu", "maui", "puerto rico", "bahamas", "cuba", "jamaica", "iceland", "uk", "london", "dublin", "tokyo", "japan", "australia", "sydney"]
        if islandMarkers.contains(where: { lower.contains($0) }) {
            return false
        }
        return (14.0...72.0).contains(place.latitude) && (-168.0 ... -52.0).contains(place.longitude)
    }

    public static func computeAppleMapsRoute(
        from origin: TripPlace,
        to destination: TripPlace
    ) async -> (meters: Double, seconds: Double, coords: [TripCoordinate])? {
        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(
            coordinate: CLLocationCoordinate2D(latitude: origin.latitude, longitude: origin.longitude)
        ))
        request.destination = MKMapItem(placemark: MKPlacemark(
            coordinate: CLLocationCoordinate2D(latitude: destination.latitude, longitude: destination.longitude)
        ))
        request.transportType = .automobile
        request.requestsAlternateRoutes = false

        let directions = MKDirections(request: request)
        guard let response = try? await directions.calculate(),
              let route = response.routes.first,
              route.distance > 0 else {
            return nil
        }

        let pointCount = route.polyline.pointCount
        let pts = route.polyline.points()
        var rawCoords: [TripCoordinate] = []
        rawCoords.reserveCapacity(pointCount)
        for i in 0..<pointCount {
            let coord = pts[i].coordinate
            rawCoords.append(TripCoordinate(latitude: coord.latitude, longitude: coord.longitude))
        }
        let sampled = downsampleCoordinates(rawCoords, maxPoints: 100)
        return (route.distance, route.expectedTravelTime, sampled)
    }

    public static func planTrip(origin: String, destination: String) async throws -> TripSnapshot {
        async let resolvedOrigin = resolvePlace(origin)
        async let resolvedDest = resolvePlace(destination)
        let (o, d) = try await (resolvedOrigin, resolvedDest)

        var routeMeters: Double? = nil
        var routeSeconds: Double? = nil
        var routeCoords: [TripCoordinate] = []
        var routeSource: String? = nil
        var osrmNoRoute = false

        // Tier 1: Native Apple Maps MKDirections
        if let appleRoute = await computeAppleMapsRoute(from: o, to: d) {
            routeMeters = appleRoute.meters
            routeSeconds = appleRoute.seconds
            routeCoords = appleRoute.coords
            routeSource = "Apple Maps"
        } else if let url = URL(string: "https://router.project-osrm.org/route/v1/driving/\(o.longitude),\(o.latitude);\(d.longitude),\(d.latitude)?overview=simplified&geometries=geojson&steps=false") {
            // Tier 2: OSRM fallback with GeoJSON polyline
            var req = URLRequest(url: url)
            req.timeoutInterval = 8
            if let (data, _) = try? await URLSession.shared.data(for: req),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let code = json["code"] as? String {
                if code == "NoRoute" {
                    osrmNoRoute = true
                } else if code == "Ok",
                          let routes = json["routes"] as? [[String: Any]],
                          let first = routes.first {
                    routeMeters = first["distance"] as? Double
                    routeSeconds = first["duration"] as? Double
                    if let geom = first["geometry"] as? [String: Any],
                       let coords = geom["coordinates"] as? [[Double]] {
                        let parsed = coords.compactMap { pair -> TripCoordinate? in
                            guard pair.count >= 2 else { return nil }
                            return TripCoordinate(latitude: pair[1], longitude: pair[0])
                        }
                        routeCoords = downsampleCoordinates(parsed, maxPoints: 100)
                    }
                    routeSource = "OpenStreetMap"
                }
            }
        }

        return buildSnapshot(
            origin: o,
            destination: d,
            osrmDistanceMeters: routeMeters,
            osrmDurationSeconds: routeSeconds,
            osrmNoRoute: osrmNoRoute,
            routeCoordinates: routeCoords,
            routeSource: routeSource
        )
    }
}
