import Foundation

public enum WeatherError: LocalizedError {
    case cityNotFound(String)
    case invalidResponse

    public var errorDescription: String? {
        switch self {
        case .cityNotFound(let city):
            return "Could not find weather for \"\(city)\"."
        case .invalidResponse:
            return "Weather service returned an unexpected response."
        }
    }
}

public enum WeatherService {
    private static let keywords = [
        "weather", "forecast", "hourly forecast", "temperature", "rain", "raining",
        "umbrella", "snow", "sunny", "how hot", "how cold", "coat today",
        "feels like", "humidity", "uv index", "windy", "chilly outside", "warm outside"
    ]

    private static let trailingSingleNoise: Set<String> = [
        "today", "tomorrow", "tonight", "now", "right", "outside",
        "currently", "like", "please", "there", "here", "for", "on", "this", "next"
    ]

    private static let trailingPhraseNoise: [String] = [
        " right now", " this week", " this weekend", " next week", " next weekend",
        " this morning", " this afternoon", " this evening", " for the next", " over the next",
        " on monday", " on tuesday", " on wednesday", " on thursday", " on friday", " on saturday", " on sunday",
        " this monday", " this tuesday", " this wednesday", " this thursday", " this friday", " this saturday", " this sunday"
    ]

    private static let postCommaClauseStarters: Set<String> = [
        "should", "do", "can", "will", "would", "what", "how", "is", "are",
        "please", "and", "or", "but", "if", "when", "while", "so", "because",
        "today", "tomorrow", "tonight", "now", "outside", "right"
    ]

    private static let invalidCityPlaceholders: Set<String> = [
        "", "the", "my", "here", "there", "my area", "my city", "my location",
        "the area", "town", "this area", "days", "week", "weekend"
    ]

    public static func extractWeatherQuery(
        from text: String,
        defaultCity: String,
        recentLocation: String? = nil,
        previousTurnHadWeather: Bool = false
    ) -> String? {
        let lower = text.lowercased()
        let hasWeatherKeyword = keywords.contains(where: { lower.contains($0) })

        if !hasWeatherKeyword {
            guard previousTurnHadWeather else { return nil }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedLower = trimmed.lowercased()
            let followUpPrefixes = [
                "and what about ", "and how about ", "what about ", "how about ",
                "and in ", "now check ", "check "
            ]
            for prefix in followUpPrefixes where trimmedLower.hasPrefix(prefix) {
                var remainder = String(trimmed.dropFirst(prefix.count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let remLower = remainder.lowercased()
                for subPrefix in ["the weather in ", "the weather for ", "in ", "for "] where remLower.hasPrefix(subPrefix) {
                    remainder = String(remainder.dropFirst(subPrefix.count))
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    break
                }
                if let city = cleanExtractedCity(remainder) {
                    return city
                }
            }
            return nil
        }

        let preps = [" in ", " for ", " at "]
        for prep in preps {
            if let range = lower.range(of: prep, options: .backwards) {
                let rawCity = String(text[range.upperBound...])
                if let cleaned = cleanExtractedCity(rawCity) {
                    return cleaned
                }
            }
        }

        let trimmedRecent = recentLocation?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if lower.range(of: #"\bthere\b"#, options: .regularExpression) != nil, !trimmedRecent.isEmpty {
            return trimmedRecent
        }

        let fallback = defaultCity.trimmingCharacters(in: .whitespacesAndNewlines)
        if !fallback.isEmpty {
            return fallback
        }
        return trimmedRecent.isEmpty ? nil : trimmedRecent
    }

    private static func cleanExtractedCity(_ raw: String) -> String? {
        var city = raw.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
        guard !city.isEmpty else { return nil }

        // Stop at sentence delimiters (keep "St.", "Ft.", "Mt." prefixes intact).
        for idx in city.indices {
            let ch = city[idx]
            if ch == "?" || ch == "!" || ch == ";" {
                city = String(city[..<idx])
                break
            }
            if ch == "." {
                let prefixLower = city[..<idx].lowercased()
                if !(prefixLower.hasSuffix("st") || prefixLower.hasSuffix("ft") || prefixLower.hasSuffix("mt")) {
                    city = String(city[..<idx])
                    break
                }
            }
        }

        // Stop at earliest conjunction or trailing question clause.
        let clauseMarkers = [
            " and ", " or ", " but ", " so ", " because ", " while ", " when ", " if ",
            " should ", " would ", " will ", " can ", " do ", " what ", " how ",
            " for the next ", " over the next "
        ]
        var earliestCut: String.Index? = nil
        let lowerCity = city.lowercased()
        for marker in clauseMarkers {
            if let range = lowerCity.range(of: marker) {
                if earliestCut == nil || range.lowerBound < earliestCut! {
                    earliestCut = range.lowerBound
                }
            }
        }
        if let earliestCut {
            city = String(city[..<earliestCut])
        }

        // Preserve "City, ST" or "City, State", but cut "City, should I bring a jacket?".
        if let commaIdx = city.firstIndex(of: ",") {
            let afterComma = String(city[city.index(after: commaIdx)...])
                .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
            let afterWords = afterComma.split(separator: " ").map(String.init)
            let isTwoLetterCode = afterComma.count == 2 && afterComma.allSatisfy(\.isLetter)
            let isRegionName = (1...2).contains(afterWords.count)
                && afterWords.allSatisfy({ $0.allSatisfy(\.isLetter) })
                && !postCommaClauseStarters.contains(afterWords[0].lowercased())
            if !isTwoLetterCode && !isRegionName {
                city = String(city[..<commaIdx])
            }
        }

        city = city.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))

        // Strip trailing multi-word and single-word noise iteratively.
        var changed = true
        while changed && !city.isEmpty {
            changed = false
            let low = city.lowercased()
            for phrase in trailingPhraseNoise where low.hasSuffix(phrase) {
                city = String(city.dropLast(phrase.count))
                    .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
                changed = true
                break
            }
            if changed { continue }

            var words = city.split(separator: " ").map(String.init)
            if let last = words.last, trailingSingleNoise.contains(last.lowercased()) {
                words.removeLast()
                city = words.joined(separator: " ")
                    .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
                changed = true
            }
        }

        let finalLower = city.lowercased()
        if invalidCityPlaceholders.contains(finalLower) {
            return nil
        }
        if finalLower.range(of: #"^(?:the\s+)?next\s+\d+\s+(?:day|days|week|weeks|hour|hours)$"#, options: .regularExpression) != nil
            || finalLower.range(of: #"^\d+\s+(?:day|days|week|weeks|hour|hours)$"#, options: .regularExpression) != nil {
            return nil
        }

        guard !city.isEmpty, city.count <= 60 else { return nil }
        return city
    }

    public static func mapWMOCode(_ code: Int, isDay: Bool = true) -> (String, String) {
        switch code {
        case 0:
            return isDay ? ("Clear & Sunny", "sun.max.fill") : ("Clear", "moon.stars.fill")
        case 1, 2:
            return isDay ? ("Partly Cloudy", "cloud.sun.fill") : ("Partly Cloudy", "cloud.moon.fill")
        case 3:
            return ("Cloudy", "cloud.fill")
        case 45, 48:
            return ("Foggy", "cloud.fog.fill")
        case 51, 53, 55, 56, 57:
            return ("Light Drizzle", "cloud.drizzle.fill")
        case 61, 63, 65, 66, 67, 80, 81, 82:
            return ("Rain", "cloud.rain.fill")
        case 71, 73, 75, 77, 85, 86:
            return ("Snow", "cloud.snow.fill")
        case 95, 96, 99:
            return ("Thunderstorms", "cloud.bolt.rain.fill")
        default:
            return isDay ? ("Mixed Skies", "cloud.sun.fill") : ("Mixed Skies", "cloud.moon.fill")
        }
    }

    private static func geocodeCity(_ query: String) async throws -> (lat: Double, lon: Double, displayPlace: String)? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let geoURL = URL(string: "https://geocoding-api.open-meteo.com/v1/search?name=\(encoded)&count=1&language=en&format=json") else {
            return nil
        }

        var geoReq = URLRequest(url: geoURL)
        geoReq.timeoutInterval = 12
        let (geoData, _) = try await URLSession.shared.data(for: geoReq)
        guard let geoJSON = try JSONSerialization.jsonObject(with: geoData) as? [String: Any],
              let results = geoJSON["results"] as? [[String: Any]],
              let first = results.first,
              let lat = first["latitude"] as? Double,
              let lon = first["longitude"] as? Double else {
            return nil
        }

        let placeName = first["name"] as? String ?? trimmed
        let admin = first["admin1"] as? String
        let displayPlace = (admin != nil && !admin!.isEmpty && admin != placeName)
            ? "\(placeName), \(admin!)"
            : placeName
        return (lat, lon, displayPlace)
    }

    public static func fetchWeather(for city: String) async throws -> WeatherSnapshot {
        let trimmed = city.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw WeatherError.cityNotFound(city)
        }

        let resolved: (lat: Double, lon: Double, displayPlace: String)
        if let direct = try await geocodeCity(trimmed) {
            resolved = direct
        } else if trimmed.contains(","),
                  let cityOnly = trimmed.split(separator: ",").first.map(String.init),
                  let fallback = try await geocodeCity(cityOnly) {
            resolved = fallback
        } else {
            throw WeatherError.cityNotFound(trimmed)
        }

        let lat = resolved.lat
        let lon = resolved.lon
        let displayPlace = resolved.displayPlace

        guard let forecastURL = URL(
            string: "https://api.open-meteo.com/v1/forecast?latitude=\(lat)&longitude=\(lon)&current=temperature_2m,apparent_temperature,relative_humidity_2m,wind_speed_10m,weather_code,is_day&hourly=temperature_2m,weather_code,precipitation_probability,is_day&daily=weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max,uv_index_max&temperature_unit=fahrenheit&wind_speed_unit=mph&forecast_days=7&timezone=auto"
        ) else {
            throw WeatherError.invalidResponse
        }

        var fReq = URLRequest(url: forecastURL)
        fReq.timeoutInterval = 12
        let (fData, _) = try await URLSession.shared.data(for: fReq)
        return try decodeForecast(data: fData, locationName: displayPlace, latitude: lat, longitude: lon)
    }

    public static func decodeForecast(
        data: Data,
        locationName: String,
        latitude: Double? = nil,
        longitude: Double? = nil
    ) throws -> WeatherSnapshot {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let current = root["current"] as? [String: Any],
              let tempDouble = current["temperature_2m"] as? Double,
              let codeInt = current["weather_code"] as? Int,
              let daily = root["daily"] as? [String: Any],
              let times = daily["time"] as? [String],
              let maxs = daily["temperature_2m_max"] as? [Double],
              let mins = daily["temperature_2m_min"] as? [Double],
              let codes = daily["weather_code"] as? [Int] else {
            throw WeatherError.invalidResponse
        }

        let isDay: Bool = {
            if let intVal = current["is_day"] as? Int { return intVal != 0 }
            if let boolVal = current["is_day"] as? Bool { return boolVal }
            return true
        }()
        let feelsLikeF = (current["apparent_temperature"] as? Double).map { Int($0.rounded()) }
        let humidityPercent: Int? = {
            if let val = current["relative_humidity_2m"] as? Int { return val }
            if let d = current["relative_humidity_2m"] as? Double { return Int(d.rounded()) }
            return nil
        }()
        let windMph = (current["wind_speed_10m"] as? Double).map { Int($0.rounded()) }
        let uvIndex = (daily["uv_index_max"] as? [Double])?.first

        let dailyPrecipList: [Int]? = {
            if let ints = daily["precipitation_probability_max"] as? [Int] { return ints }
            if let doubles = daily["precipitation_probability_max"] as? [Double] { return doubles.map { Int($0.rounded()) } }
            return nil
        }()

        let (condText, condSymbol) = mapWMOCode(codeInt, isDay: isDay)
        let inFmt = DateFormatter()
        inFmt.locale = Locale(identifier: "en_US_POSIX")
        inFmt.dateFormat = "yyyy-MM-dd"
        let outFmt = DateFormatter()
        outFmt.locale = Locale(identifier: "en_US")
        outFmt.dateFormat = "EEE"

        let count = min(times.count, maxs.count, mins.count, codes.count)
        var days: [DailyWeather] = []
        for idx in 0..<count {
            let iso = times[idx]
            let label: String
            if idx == 0 {
                label = "Today"
            } else if let date = inFmt.date(from: iso) {
                label = outFmt.string(from: date)
            } else {
                label = iso
            }
            let (_, daySym) = mapWMOCode(codes[idx], isDay: true)
            let precip = (dailyPrecipList != nil && idx < dailyPrecipList!.count) ? dailyPrecipList![idx] : nil
            days.append(DailyWeather(
                dateISO: iso,
                dayLabel: label,
                sfSymbol: daySym,
                highF: Int(maxs[idx].rounded()),
                lowF: Int(mins[idx].rounded()),
                precipChance: precip
            ))
        }

        var hourlyItems: [HourlyWeather] = []
        if let hourly = root["hourly"] as? [String: Any],
           let hTimes = hourly["time"] as? [String],
           let hTemps = hourly["temperature_2m"] as? [Double],
           let hCodes = hourly["weather_code"] as? [Int] {
            let hPrecips: [Int]? = {
                if let ints = hourly["precipitation_probability"] as? [Int] { return ints }
                if let doubles = hourly["precipitation_probability"] as? [Double] { return doubles.map { Int($0.rounded()) } }
                return nil
            }()
            let hIsDay = hourly["is_day"] as? [Int]

            var startIndex = 0
            if let currentTime = current["time"] as? String {
                let hourPrefix = String(currentTime.prefix(13))
                if let matchIdx = hTimes.firstIndex(where: { $0.hasPrefix(hourPrefix) }) {
                    startIndex = matchIdx
                }
            }

            let hInFmt = DateFormatter()
            hInFmt.locale = Locale(identifier: "en_US_POSIX")
            hInFmt.dateFormat = "yyyy-MM-dd'T'HH:mm"
            let hOutFmt = DateFormatter()
            hOutFmt.locale = Locale(identifier: "en_US")
            hOutFmt.dateFormat = "h a"

            let endIndex = min(startIndex + 12, min(hTimes.count, min(hTemps.count, hCodes.count)))
            if startIndex < endIndex {
                for idx in startIndex..<endIndex {
                    let tStr = hTimes[idx]
                    let label: String
                    if idx == startIndex {
                        label = "Now"
                    } else if let dt = hInFmt.date(from: tStr) {
                        label = hOutFmt.string(from: dt)
                    } else {
                        label = String(tStr.suffix(5))
                    }
                    let hourDay = (hIsDay != nil && idx < hIsDay!.count) ? (hIsDay![idx] != 0) : true
                    let (_, sym) = mapWMOCode(hCodes[idx], isDay: hourDay)
                    let precip = (hPrecips != nil && idx < hPrecips!.count) ? hPrecips![idx] : nil
                    hourlyItems.append(HourlyWeather(
                        timeISO: tStr,
                        hourLabel: label,
                        temperatureF: Int(hTemps[idx].rounded()),
                        sfSymbol: sym,
                        precipChance: precip
                    ))
                }
            }
        }

        let todayHigh = days.first?.highF ?? Int(tempDouble.rounded())
        let todayLow = days.first?.lowF ?? Int(tempDouble.rounded())
        return WeatherSnapshot(
            locationName: locationName,
            temperatureF: Int(tempDouble.rounded()),
            conditionText: condText,
            sfSymbol: condSymbol,
            highF: todayHigh,
            lowF: todayLow,
            dailyForecast: days,
            latitude: latitude,
            longitude: longitude,
            isDay: isDay,
            weatherCode: codeInt,
            feelsLikeF: feelsLikeF,
            humidityPercent: humidityPercent,
            windMph: windMph,
            uvIndex: uvIndex,
            hourlyForecast: hourlyItems
        )
    }
}
