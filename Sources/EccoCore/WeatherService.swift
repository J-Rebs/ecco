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
        "weather", "forecast", "temperature", "rain", "raining",
        "umbrella", "snow", "sunny", "how hot", "how cold", "coat today"
    ]

    private static let trailingNoise: Set<String> = [
        "today", "tomorrow", "tonight", "now", "outside", "this week", "right now", "please"
    ]

    public static func extractWeatherQuery(from text: String, defaultCity: String) -> String? {
        let lower = text.lowercased()
        guard keywords.contains(where: { lower.contains($0) }) else {
            return nil
        }

        let preps = [" in ", " for ", " at "]
        for prep in preps {
            if let range = lower.range(of: prep, options: .backwards) {
                let rawCity = String(text[range.upperBound...])
                    .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
                var words = rawCity.split(separator: " ").map(String.init)
                while let last = words.last, trailingNoise.contains(last.lowercased()) {
                    words.removeLast()
                }
                if words.count >= 2, words.suffix(2).joined(separator: " ").lowercased() == "this week" {
                    words.removeLast(2)
                }
                let cleaned = words.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
                if !cleaned.isEmpty, cleaned.count <= 60 {
                    return cleaned
                }
            }
        }

        let fallback = defaultCity.trimmingCharacters(in: .whitespacesAndNewlines)
        return fallback.isEmpty ? nil : fallback
    }

    public static func mapWMOCode(_ code: Int) -> (String, String) {
        switch code {
        case 0:
            return ("Clear & Sunny", "sun.max.fill")
        case 1, 2:
            return ("Partly Cloudy", "cloud.sun.fill")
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
            return ("Mixed Skies", "cloud.sun.fill")
        }
    }

    public static func fetchWeather(for city: String) async throws -> WeatherSnapshot {
        let trimmed = city.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let geoURL = URL(string: "https://geocoding-api.open-meteo.com/v1/search?name=\(encoded)&count=1&language=en&format=json") else {
            throw WeatherError.cityNotFound(city)
        }

        var geoReq = URLRequest(url: geoURL)
        geoReq.timeoutInterval = 12
        let (geoData, _) = try await URLSession.shared.data(for: geoReq)
        guard let geoJSON = try JSONSerialization.jsonObject(with: geoData) as? [String: Any],
              let results = geoJSON["results"] as? [[String: Any]],
              let first = results.first,
              let lat = first["latitude"] as? Double,
              let lon = first["longitude"] as? Double else {
            throw WeatherError.cityNotFound(trimmed)
        }

        let placeName = first["name"] as? String ?? trimmed
        let admin = first["admin1"] as? String
        let displayPlace = (admin != nil && !admin!.isEmpty && admin != placeName)
            ? "\(placeName), \(admin!)"
            : placeName

        guard let forecastURL = URL(
            string: "https://api.open-meteo.com/v1/forecast?latitude=\(lat)&longitude=\(lon)&current=temperature_2m,weather_code&daily=weather_code,temperature_2m_max,temperature_2m_min&temperature_unit=fahrenheit&forecast_days=5&timezone=auto"
        ) else {
            throw WeatherError.invalidResponse
        }

        var fReq = URLRequest(url: forecastURL)
        fReq.timeoutInterval = 12
        let (fData, _) = try await URLSession.shared.data(for: fReq)
        return try decodeForecast(data: fData, locationName: displayPlace)
    }

    public static func decodeForecast(data: Data, locationName: String) throws -> WeatherSnapshot {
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

        let (condText, condSymbol) = mapWMOCode(codeInt)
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
            let (_, daySym) = mapWMOCode(codes[idx])
            days.append(DailyWeather(
                dateISO: iso,
                dayLabel: label,
                sfSymbol: daySym,
                highF: Int(maxs[idx].rounded()),
                lowF: Int(mins[idx].rounded())
            ))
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
            dailyForecast: days
        )
    }
}
