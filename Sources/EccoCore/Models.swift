import Foundation

public struct HourlyWeather: Codable, Equatable, Hashable, Identifiable {
    public var id: String { timeISO }
    public let timeISO: String
    public let hourLabel: String
    public let temperatureF: Int
    public let sfSymbol: String
    public let precipChance: Int?

    public init(
        timeISO: String,
        hourLabel: String,
        temperatureF: Int,
        sfSymbol: String,
        precipChance: Int? = nil
    ) {
        self.timeISO = timeISO
        self.hourLabel = hourLabel
        self.temperatureF = temperatureF
        self.sfSymbol = sfSymbol
        self.precipChance = precipChance
    }
}

public struct DailyWeather: Codable, Equatable, Hashable, Identifiable {
    public var id: String { dateISO }
    public let dateISO: String
    public let dayLabel: String
    public let sfSymbol: String
    public let highF: Int
    public let lowF: Int
    public let precipChance: Int?

    public init(
        dateISO: String,
        dayLabel: String,
        sfSymbol: String,
        highF: Int,
        lowF: Int,
        precipChance: Int? = nil
    ) {
        self.dateISO = dateISO
        self.dayLabel = dayLabel
        self.sfSymbol = sfSymbol
        self.highF = highF
        self.lowF = lowF
        self.precipChance = precipChance
    }

    private enum CodingKeys: String, CodingKey {
        case dateISO, dayLabel, sfSymbol, highF, lowF, precipChance
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.dateISO = try container.decode(String.self, forKey: .dateISO)
        self.dayLabel = try container.decode(String.self, forKey: .dayLabel)
        self.sfSymbol = try container.decode(String.self, forKey: .sfSymbol)
        self.highF = try container.decode(Int.self, forKey: .highF)
        self.lowF = try container.decode(Int.self, forKey: .lowF)
        self.precipChance = try container.decodeIfPresent(Int.self, forKey: .precipChance)
    }
}

public struct WeatherSnapshot: Codable, Equatable, Hashable {
    public let locationName: String
    public let latitude: Double?
    public let longitude: Double?
    public let isDay: Bool
    public let weatherCode: Int?
    public let temperatureF: Int
    public let feelsLikeF: Int?
    public let humidityPercent: Int?
    public let windMph: Int?
    public let uvIndex: Double?
    public let conditionText: String
    public let sfSymbol: String
    public let highF: Int
    public let lowF: Int
    public let hourlyForecast: [HourlyWeather]
    public let dailyForecast: [DailyWeather]
    public let fetchedAt: Date

    public init(
        locationName: String,
        temperatureF: Int,
        conditionText: String,
        sfSymbol: String,
        highF: Int,
        lowF: Int,
        dailyForecast: [DailyWeather],
        fetchedAt: Date = Date(),
        latitude: Double? = nil,
        longitude: Double? = nil,
        isDay: Bool = true,
        weatherCode: Int? = nil,
        feelsLikeF: Int? = nil,
        humidityPercent: Int? = nil,
        windMph: Int? = nil,
        uvIndex: Double? = nil,
        hourlyForecast: [HourlyWeather] = []
    ) {
        self.locationName = locationName
        self.latitude = latitude
        self.longitude = longitude
        self.isDay = isDay
        self.weatherCode = weatherCode
        self.temperatureF = temperatureF
        self.feelsLikeF = feelsLikeF
        self.humidityPercent = humidityPercent
        self.windMph = windMph
        self.uvIndex = uvIndex
        self.conditionText = conditionText
        self.sfSymbol = sfSymbol
        self.highF = highF
        self.lowF = lowF
        self.hourlyForecast = hourlyForecast
        self.dailyForecast = dailyForecast
        self.fetchedAt = fetchedAt
    }

    private enum CodingKeys: String, CodingKey {
        case locationName, latitude, longitude, isDay, weatherCode
        case temperatureF, feelsLikeF, humidityPercent, windMph, uvIndex
        case conditionText, sfSymbol, highF, lowF
        case hourlyForecast, dailyForecast, fetchedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.locationName = try container.decode(String.self, forKey: .locationName)
        self.latitude = try container.decodeIfPresent(Double.self, forKey: .latitude)
        self.longitude = try container.decodeIfPresent(Double.self, forKey: .longitude)
        self.isDay = try container.decodeIfPresent(Bool.self, forKey: .isDay) ?? true
        self.weatherCode = try container.decodeIfPresent(Int.self, forKey: .weatherCode)
        self.temperatureF = try container.decode(Int.self, forKey: .temperatureF)
        self.feelsLikeF = try container.decodeIfPresent(Int.self, forKey: .feelsLikeF)
        self.humidityPercent = try container.decodeIfPresent(Int.self, forKey: .humidityPercent)
        self.windMph = try container.decodeIfPresent(Int.self, forKey: .windMph)
        self.uvIndex = try container.decodeIfPresent(Double.self, forKey: .uvIndex)
        self.conditionText = try container.decode(String.self, forKey: .conditionText)
        self.sfSymbol = try container.decode(String.self, forKey: .sfSymbol)
        self.highF = try container.decode(Int.self, forKey: .highF)
        self.lowF = try container.decode(Int.self, forKey: .lowF)
        self.hourlyForecast = try container.decodeIfPresent([HourlyWeather].self, forKey: .hourlyForecast) ?? []
        self.dailyForecast = try container.decodeIfPresent([DailyWeather].self, forKey: .dailyForecast) ?? []
        self.fetchedAt = try container.decodeIfPresent(Date.self, forKey: .fetchedAt) ?? Date()
    }

    public func promptSummary() -> String {
        var currentLine = "Currently \(temperatureF)°F and \(conditionText) (today's high \(highF)°F, low \(lowF)°F)."
        var details: [String] = []
        if let feelsLikeF { details.append("feels like \(feelsLikeF)°F") }
        if let humidityPercent { details.append("humidity \(humidityPercent)%") }
        if let windMph { details.append("wind \(windMph) mph") }
        if let uvIndex { details.append(String(format: "max UV %.0f", uvIndex)) }
        if !details.isEmpty {
            currentLine += " " + details.joined(separator: ", ").capitalized + "."
        }

        let forecastLines = dailyForecast.prefix(7).map { day in
            let precip = day.precipChance.map { ", \($0)% precip" } ?? ""
            return "- \(day.dayLabel): high \(day.highF)°F, low \(day.lowF)°F\(precip)"
        }.joined(separator: "\n")

        var result = """
        Live weather for \(locationName):
        \(currentLine)
        """
        if !forecastLines.isEmpty {
            result += "\nUpcoming days:\n\(forecastLines)"
        }
        return result
    }
}

public struct AttachedDocument: Identifiable, Codable, Equatable, Hashable {
    public let id: UUID
    public let fileName: String
    public let pageCount: Int?
    public let extractedText: String
    public let charCount: Int
    public let wasTruncated: Bool

    public init(
        id: UUID = UUID(),
        fileName: String,
        pageCount: Int? = nil,
        extractedText: String,
        charCount: Int,
        wasTruncated: Bool = false
    ) {
        self.id = id
        self.fileName = fileName
        self.pageCount = pageCount
        self.extractedText = extractedText
        self.charCount = charCount
        self.wasTruncated = wasTruncated
    }
}

public enum MessageRole: String, Codable, Equatable {
    case user
    case assistant
}

public struct MacHelpReference: Identifiable, Codable, Equatable, Hashable {
    public let id: String
    public let title: String
    public let bookName: String
    public let summary: String

    public init(id: String, title: String, bookName: String, summary: String) {
        self.id = id
        self.title = title
        self.bookName = bookName
        self.summary = summary
    }
}

public struct TripCoordinate: Codable, Equatable, Hashable {
    public let latitude: Double
    public let longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }
}

public struct TripMilestone: Codable, Equatable, Hashable, Identifiable {
    public let id: String
    public let label: String
    public let coordinate: TripCoordinate

    public init(id: String, label: String, coordinate: TripCoordinate) {
        self.id = id
        self.label = label
        self.coordinate = coordinate
    }
}

public struct TripSnapshot: Codable, Equatable, Hashable {
    public let originName: String
    public let destinationName: String
    public let originIsRegion: Bool
    public let destinationIsRegion: Bool
    public let airDistanceMiles: Int
    public let drivingDistanceMiles: Int?
    public let drivingDistanceKm: Int?
    public let drivingDurationMinutes: Int?
    public let isDrivable: Bool
    public let isEstimated: Bool
    public let estimatedFlightMinutes: Int?
    public let recommendedDrivingDays: Int?
    public let recommendedMode: String
    public let originCoordinate: TripCoordinate?
    public let destinationCoordinate: TripCoordinate?
    public let routeCoordinates: [TripCoordinate]
    public let milestones: [TripMilestone]
    public let routeSource: String?
    public let fetchedAt: Date

    public init(
        originName: String,
        destinationName: String,
        originIsRegion: Bool = false,
        destinationIsRegion: Bool = false,
        airDistanceMiles: Int,
        drivingDistanceMiles: Int?,
        drivingDistanceKm: Int?,
        drivingDurationMinutes: Int?,
        isDrivable: Bool,
        isEstimated: Bool,
        estimatedFlightMinutes: Int?,
        recommendedDrivingDays: Int?,
        recommendedMode: String,
        originCoordinate: TripCoordinate? = nil,
        destinationCoordinate: TripCoordinate? = nil,
        routeCoordinates: [TripCoordinate] = [],
        milestones: [TripMilestone] = [],
        routeSource: String? = nil,
        fetchedAt: Date = Date()
    ) {
        self.originName = originName
        self.destinationName = destinationName
        self.originIsRegion = originIsRegion
        self.destinationIsRegion = destinationIsRegion
        self.airDistanceMiles = airDistanceMiles
        self.drivingDistanceMiles = drivingDistanceMiles
        self.drivingDistanceKm = drivingDistanceKm
        self.drivingDurationMinutes = drivingDurationMinutes
        self.isDrivable = isDrivable
        self.isEstimated = isEstimated
        self.estimatedFlightMinutes = estimatedFlightMinutes
        self.recommendedDrivingDays = recommendedDrivingDays
        self.recommendedMode = recommendedMode
        self.originCoordinate = originCoordinate
        self.destinationCoordinate = destinationCoordinate
        self.routeCoordinates = routeCoordinates
        self.milestones = milestones
        self.routeSource = routeSource
        self.fetchedAt = fetchedAt
    }

    private enum CodingKeys: String, CodingKey {
        case originName, destinationName, originIsRegion, destinationIsRegion
        case airDistanceMiles, drivingDistanceMiles, drivingDistanceKm, drivingDurationMinutes
        case isDrivable, isEstimated, estimatedFlightMinutes, recommendedDrivingDays, recommendedMode
        case originCoordinate, destinationCoordinate, routeCoordinates, milestones, routeSource, fetchedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.originName = try container.decode(String.self, forKey: .originName)
        self.destinationName = try container.decode(String.self, forKey: .destinationName)
        self.originIsRegion = try container.decodeIfPresent(Bool.self, forKey: .originIsRegion) ?? false
        self.destinationIsRegion = try container.decodeIfPresent(Bool.self, forKey: .destinationIsRegion) ?? false
        self.airDistanceMiles = try container.decode(Int.self, forKey: .airDistanceMiles)
        self.drivingDistanceMiles = try container.decodeIfPresent(Int.self, forKey: .drivingDistanceMiles)
        self.drivingDistanceKm = try container.decodeIfPresent(Int.self, forKey: .drivingDistanceKm)
        self.drivingDurationMinutes = try container.decodeIfPresent(Int.self, forKey: .drivingDurationMinutes)
        self.isDrivable = try container.decode(Bool.self, forKey: .isDrivable)
        self.isEstimated = try container.decode(Bool.self, forKey: .isEstimated)
        self.estimatedFlightMinutes = try container.decodeIfPresent(Int.self, forKey: .estimatedFlightMinutes)
        self.recommendedDrivingDays = try container.decodeIfPresent(Int.self, forKey: .recommendedDrivingDays)
        self.recommendedMode = try container.decode(String.self, forKey: .recommendedMode)
        self.originCoordinate = try container.decodeIfPresent(TripCoordinate.self, forKey: .originCoordinate)
        self.destinationCoordinate = try container.decodeIfPresent(TripCoordinate.self, forKey: .destinationCoordinate)
        self.routeCoordinates = try container.decodeIfPresent([TripCoordinate].self, forKey: .routeCoordinates) ?? []
        self.milestones = try container.decodeIfPresent([TripMilestone].self, forKey: .milestones) ?? []
        self.routeSource = try container.decodeIfPresent(String.self, forKey: .routeSource)
        self.fetchedAt = try container.decodeIfPresent(Date.self, forKey: .fetchedAt) ?? Date()
    }

    public static func formatDuration(minutes: Int) -> String {
        let clamped = max(1, minutes)
        let hours = clamped / 60
        let mins = clamped % 60
        if hours == 0 {
            return "\(mins)m"
        }
        if mins == 0 {
            return "\(hours)h"
        }
        return "\(hours)h \(mins)m"
    }

    public var formattedDriveDuration: String? {
        drivingDurationMinutes.map(Self.formatDuration(minutes:))
    }

    public var formattedFlightDuration: String? {
        estimatedFlightMinutes.map(Self.formatDuration(minutes:))
    }

    public func promptSummary() -> String {
        var lines: [String] = []
        let originNote = originIsRegion ? " (broad state/region reference hub)" : ""
        let destNote = destinationIsRegion ? " (broad state/region reference hub)" : ""
        lines.append("Origin: \(originName)\(originNote)")
        lines.append("Destination: \(destinationName)\(destNote)")

        if isDrivable,
           let driveMiles = drivingDistanceMiles,
           let driveKm = drivingDistanceKm,
           let driveDur = formattedDriveDuration {
            let estTag = isEstimated ? " (estimated)" : ""
            var driveLine = "Driving\(estTag): \(driveMiles) miles (\(driveKm) km), \(driveDur) of pure driving time"
            if let days = recommendedDrivingDays {
                let dayLabel = days == 1 ? "1 day" : "\(days) days"
                driveLine += " (realistic pace: \(dayLabel) at ~7-8 hrs/day)"
            }
            lines.append(driveLine)
        } else {
            lines.append("Driving: Not drivable by car (requires flight)")
        }

        if let flightDur = formattedFlightDuration {
            lines.append("Flying: ~\(flightDur) nonstop flight time (\(airDistanceMiles) miles straight-line)")
        } else {
            lines.append("Straight-line distance: \(airDistanceMiles) miles")
        }

        lines.append("Recommended travel mode: \(recommendedMode)")
        lines.append("IMPORTANT: Use these exact verified distances, driving times, driving days, and flight times. Never shorten or invent travel times.")
        return lines.joined(separator: "\n")
    }
}

public struct StockSnapshot: Codable, Equatable, Hashable {
    public let symbol: String
    public let companyName: String
    public let exchangeName: String
    public let currency: String
    public let price: Double
    public let previousClose: Double
    public let change: Double
    public let changePercent: Double
    public let dayHigh: Double?
    public let dayLow: Double?
    public let fiftyTwoWeekHigh: Double?
    public let fiftyTwoWeekLow: Double?
    public let volume: Int?
    public let recentCloses: [Double]
    public let rangeLabel: String
    public let fetchedAt: Date

    public init(
        symbol: String,
        companyName: String,
        exchangeName: String,
        currency: String = "USD",
        price: Double,
        previousClose: Double,
        change: Double,
        changePercent: Double,
        dayHigh: Double? = nil,
        dayLow: Double? = nil,
        fiftyTwoWeekHigh: Double? = nil,
        fiftyTwoWeekLow: Double? = nil,
        volume: Int? = nil,
        recentCloses: [Double] = [],
        rangeLabel: String = "1M",
        fetchedAt: Date = Date()
    ) {
        self.symbol = symbol
        self.companyName = companyName
        self.exchangeName = exchangeName
        self.currency = currency
        self.price = price
        self.previousClose = previousClose
        self.change = change
        self.changePercent = changePercent
        self.dayHigh = dayHigh
        self.dayLow = dayLow
        self.fiftyTwoWeekHigh = fiftyTwoWeekHigh
        self.fiftyTwoWeekLow = fiftyTwoWeekLow
        self.volume = volume
        self.recentCloses = recentCloses
        self.rangeLabel = rangeLabel
        self.fetchedAt = fetchedAt
    }

    public var isUp: Bool { change >= 0 }

    public var formattedPrice: String {
        Self.formatMoney(price, currency: currency)
    }

    public var formattedPreviousClose: String {
        Self.formatMoney(previousClose, currency: currency)
    }

    public var formattedChange: String {
        let sign = change >= 0 ? "+" : "-"
        let absChange = String(format: "%.2f", abs(change))
        let absPct = String(format: "%.2f", abs(changePercent))
        return "\(sign)\(absChange) (\(sign)\(absPct)%)"
    }

    public var formattedVolume: String? {
        guard let volume, volume > 0 else { return nil }
        let d = Double(volume)
        if d >= 1_000_000_000 { return String(format: "%.2fB", d / 1_000_000_000) }
        if d >= 1_000_000 { return String(format: "%.2fM", d / 1_000_000) }
        if d >= 1_000 { return String(format: "%.1fK", d / 1_000) }
        return "\(volume)"
    }

    public static func formatMoney(_ value: Double, currency: String = "USD") -> String {
        let prefix = currency.uppercased() == "USD" ? "$" : "\(currency) "
        return "\(prefix)\(String(format: "%.2f", value))"
    }

    public func promptSummary() -> String {
        var lines = [
            "Ticker: \(symbol) (\(companyName), \(exchangeName))",
            "Current Price: \(formattedPrice) (\(formattedChange) today, previous close \(formattedPreviousClose))"
        ]
        if let low = dayLow, let high = dayHigh {
            lines.append("Day Range: \(Self.formatMoney(low, currency: currency)) – \(Self.formatMoney(high, currency: currency))")
        }
        if let low52 = fiftyTwoWeekLow, let high52 = fiftyTwoWeekHigh {
            lines.append("52-Week Range: \(Self.formatMoney(low52, currency: currency)) – \(Self.formatMoney(high52, currency: currency))")
        }
        if let vol = formattedVolume {
            lines.append("Volume: \(vol)")
        }
        if let firstClose = recentCloses.first, let lastClose = recentCloses.last, firstClose > 0, recentCloses.count >= 2 {
            let monthPct = ((lastClose - firstClose) / firstClose) * 100.0
            let sign = monthPct >= 0 ? "+" : ""
            lines.append("Recent \(rangeLabel) Trend: \(sign)\(String(format: "%.2f", monthPct))% over last \(recentCloses.count) trading sessions")
        }
        return lines.joined(separator: "\n")
    }
}

public struct VerifiedPlace: Identifiable, Codable, Equatable, Hashable {
    public let id: String
    public let name: String
    public let category: String
    public let address: String
    public let city: String?
    public let latitude: Double
    public let longitude: Double
    public let phoneNumber: String?
    public let websiteURL: String?

    public init(
        id: String? = nil,
        name: String,
        category: String,
        address: String,
        city: String? = nil,
        latitude: Double,
        longitude: Double,
        phoneNumber: String? = nil,
        websiteURL: String? = nil
    ) {
        self.id = id ?? "\(name)|\(address)"
        self.name = name
        self.category = category
        self.address = address
        self.city = city
        self.latitude = latitude
        self.longitude = longitude
        self.phoneNumber = phoneNumber
        self.websiteURL = websiteURL
    }
}

public struct PlacesSnapshot: Codable, Equatable, Hashable {
    public let query: String
    public let locationName: String
    public let centerLatitude: Double
    public let centerLongitude: Double
    public let places: [VerifiedPlace]
    public let source: String
    public let fetchedAt: Date

    public init(
        query: String,
        locationName: String,
        centerLatitude: Double,
        centerLongitude: Double,
        places: [VerifiedPlace],
        source: String = "Apple Maps",
        fetchedAt: Date = Date()
    ) {
        self.query = query
        self.locationName = locationName
        self.centerLatitude = centerLatitude
        self.centerLongitude = centerLongitude
        self.places = places
        self.source = source
        self.fetchedAt = fetchedAt
    }

    public func promptSummary(forTripDestination: Bool = false) -> String {
        var lines: [String] = [
            "Search query: \(query) near \(locationName) (Source: \(source))"
        ]
        for (idx, place) in places.enumerated() {
            var details = "\(idx + 1). \(place.name) — \(place.category)"
            if !place.address.isEmpty {
                details += " · \(place.address)"
            }
            if let phone = place.phoneNumber, !phone.isEmpty {
                details += " · \(phone)"
            }
            if let site = place.websiteURL, !site.isEmpty {
                details += " · \(site)"
            }
            lines.append(details)
        }
        lines.append("IMPORTANT: Recommend ONLY places from this verified list using their exact names and addresses. Do NOT invent, guess, or add any restaurant, cafe, bar, or local business names not listed above. Do not fabricate ratings, hours, prices, or menu items not given.")
        if forTripDestination {
            lines.append("For intermediate highway/road-trip stops where no verified places are listed, name the town or area and suggest checking Apple Maps rather than inventing restaurant names.")
        }
        return lines.joined(separator: "\n")
    }
}

public enum ConversationScope: String, Codable, Equatable, Hashable {
    case general
    case mac
}

public struct WebSearchResult: Identifiable, Codable, Equatable, Hashable {
    public var id: String { urlString }
    public let title: String
    public let urlString: String
    public let domain: String
    public let snippet: String

    public init(title: String, urlString: String, domain: String, snippet: String) {
        self.title = title
        self.urlString = urlString
        self.domain = domain
        self.snippet = snippet
    }
}

public struct AttachedImage: Identifiable, Codable, Equatable, Hashable {
    public let id: UUID
    public let fileName: String
    public let mimeType: String
    public let base64Data: String
    public let width: Int
    public let height: Int

    public init(
        id: UUID = UUID(),
        fileName: String,
        mimeType: String = "image/jpeg",
        base64Data: String,
        width: Int,
        height: Int
    ) {
        self.id = id
        self.fileName = fileName
        self.mimeType = mimeType
        self.base64Data = base64Data
        self.width = width
        self.height = height
    }

    public var dataURL: String {
        "data:\(mimeType);base64,\(base64Data)"
    }
}

public struct ChatMessage: Identifiable, Codable, Equatable {
    public let id: UUID
    public let role: MessageRole
    public var content: String
    public let timestamp: Date
    public var weather: WeatherSnapshot?
    public var documentNames: [String]
    public var imageNames: [String]
    public var macHelpReferences: [MacHelpReference]?
    public var trip: TripSnapshot?
    public var stock: StockSnapshot?
    public var webSources: [WebSearchResult]?
    public var places: PlacesSnapshot?

    private enum CodingKeys: String, CodingKey {
        case id
        case role
        case content
        case timestamp
        case weather
        case documentNames
        case imageNames
        case macHelpReferences
        case trip
        case stock
        case webSources
        case places
    }

    public init(
        id: UUID = UUID(),
        role: MessageRole,
        content: String,
        timestamp: Date = Date(),
        weather: WeatherSnapshot? = nil,
        documentNames: [String] = [],
        imageNames: [String] = [],
        macHelpReferences: [MacHelpReference]? = nil,
        trip: TripSnapshot? = nil,
        stock: StockSnapshot? = nil,
        webSources: [WebSearchResult]? = nil,
        places: PlacesSnapshot? = nil
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.timestamp = timestamp
        self.weather = weather
        self.documentNames = documentNames
        self.imageNames = imageNames
        self.macHelpReferences = macHelpReferences
        self.trip = trip
        self.stock = stock
        self.webSources = webSources
        self.places = places
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(UUID.self, forKey: .id)
        self.role = try container.decode(MessageRole.self, forKey: .role)
        self.content = try container.decode(String.self, forKey: .content)
        self.timestamp = try container.decode(Date.self, forKey: .timestamp)
        self.weather = try container.decodeIfPresent(WeatherSnapshot.self, forKey: .weather)
        self.documentNames = try container.decodeIfPresent([String].self, forKey: .documentNames) ?? []
        self.imageNames = try container.decodeIfPresent([String].self, forKey: .imageNames) ?? []
        self.macHelpReferences = try container.decodeIfPresent([MacHelpReference].self, forKey: .macHelpReferences)
        self.trip = try container.decodeIfPresent(TripSnapshot.self, forKey: .trip)
        self.stock = try container.decodeIfPresent(StockSnapshot.self, forKey: .stock)
        self.webSources = try container.decodeIfPresent([WebSearchResult].self, forKey: .webSources)
        self.places = try container.decodeIfPresent(PlacesSnapshot.self, forKey: .places)
    }
}

public struct ChatConversation: Identifiable, Codable, Equatable {
    public let id: UUID
    public var title: String
    public var createdAt: Date
    public var updatedAt: Date
    public var messages: [ChatMessage]
    public var scope: ConversationScope

    public init(
        id: UUID = UUID(),
        title: String = "New Chat",
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        messages: [ChatMessage] = [],
        scope: ConversationScope = .general
    ) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.messages = messages
        self.scope = scope
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case title
        case createdAt
        case updatedAt
        case messages
        case scope
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(UUID.self, forKey: .id)
        self.title = try container.decode(String.self, forKey: .title)
        self.createdAt = try container.decode(Date.self, forKey: .createdAt)
        self.updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        self.messages = try container.decode([ChatMessage].self, forKey: .messages)
        self.scope = try container.decodeIfPresent(ConversationScope.self, forKey: .scope) ?? .general
    }
}

public struct ModelPreset: Identifiable, Codable, Equatable, Hashable {
    public let id: String
    public let displayName: String
    public let subtitle: String
    public let sizeLabel: String
    public let fileName: String
    public let downloadURL: URL
    public let mmprojFileName: String?
    public let mmprojDownloadURL: URL?
    public let recommendedFor8GB: Bool

    public init(
        id: String,
        displayName: String,
        subtitle: String,
        sizeLabel: String,
        fileName: String,
        downloadURL: URL,
        mmprojFileName: String? = nil,
        mmprojDownloadURL: URL? = nil,
        recommendedFor8GB: Bool
    ) {
        self.id = id
        self.displayName = displayName
        self.subtitle = subtitle
        self.sizeLabel = sizeLabel
        self.fileName = fileName
        self.downloadURL = downloadURL
        self.mmprojFileName = mmprojFileName
        self.mmprojDownloadURL = mmprojDownloadURL
        self.recommendedFor8GB = recommendedFor8GB
    }
}

public enum AppAppearance: String, Codable, CaseIterable, Identifiable {
    case light
    case dark
    case system

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .light: return "Azulejo Light"
        case .dark: return "Azulejo Dark"
        case .system: return "Match Mac"
        }
    }
}

public enum EccoRelativeTime {
    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("MMM d")
        return formatter
    }()

    public static func string(for date: Date, relativeTo now: Date = Date()) -> String {
        let interval = now.timeIntervalSince(date)
        if interval < 60 {
            return "Just now"
        }
        let minutes = Int(interval / 60)
        if minutes < 60 {
            return "\(minutes)m ago"
        }
        let calendar = Calendar.current
        if calendar.isDate(date, inSameDayAs: now) {
            let hours = max(1, Int(interval / 3600))
            return "\(hours)h ago"
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday) {
            return "Yesterday"
        }
        let startOfDate = calendar.startOfDay(for: date)
        let startOfNow = calendar.startOfDay(for: now)
        let days = calendar.dateComponents([.day], from: startOfDate, to: startOfNow).day ?? 0
        if days > 0 && days < 7 {
            return "\(days)d ago"
        }
        return dateFormatter.string(from: date)
    }
}

public enum VoiceReplyMode: String, Codable, CaseIterable, Identifiable {
    case whenSpeaking
    case always
    case off

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .whenSpeaking: return "When I Talk"
        case .always: return "Always"
        case .off: return "Off"
        }
    }
}

public struct UserPreferences: Codable, Equatable {
    public var selectedModelId: String
    public var homeCity: String
    public var dietaryNotes: String
    public var customModelPath: String?
    public var appearance: AppAppearance
    public var webSearchEnabled: Bool
    public var voiceReplyMode: VoiceReplyMode
    public var selectedVoiceIdentifier: String?
    public var voiceAutoSend: Bool
    public var voiceSpeechRate: Double
    public var voiceVerboseMode: Bool

    private enum CodingKeys: String, CodingKey {
        case selectedModelId
        case homeCity
        case dietaryNotes
        case customModelPath
        case appearance
        case webSearchEnabled
        case voiceReplyMode
        case selectedVoiceIdentifier
        case voiceAutoSend
        case voiceSpeechRate
        case voiceVerboseMode
    }

    public init(
        selectedModelId: String = "omni",
        homeCity: String = "",
        dietaryNotes: String = "",
        customModelPath: String? = nil,
        appearance: AppAppearance = .light,
        webSearchEnabled: Bool = true,
        voiceReplyMode: VoiceReplyMode = .whenSpeaking,
        selectedVoiceIdentifier: String? = nil,
        voiceAutoSend: Bool = true,
        voiceSpeechRate: Double = 0.50,
        voiceVerboseMode: Bool = false
    ) {
        self.selectedModelId = selectedModelId
        self.homeCity = homeCity
        self.dietaryNotes = dietaryNotes
        self.customModelPath = customModelPath
        self.appearance = appearance
        self.webSearchEnabled = webSearchEnabled
        self.voiceReplyMode = voiceReplyMode
        self.selectedVoiceIdentifier = selectedVoiceIdentifier
        self.voiceAutoSend = voiceAutoSend
        self.voiceSpeechRate = voiceSpeechRate
        self.voiceVerboseMode = voiceVerboseMode
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.selectedModelId = try container.decodeIfPresent(String.self, forKey: .selectedModelId) ?? "omni"
        self.homeCity = try container.decodeIfPresent(String.self, forKey: .homeCity) ?? ""
        self.dietaryNotes = try container.decodeIfPresent(String.self, forKey: .dietaryNotes) ?? ""
        self.customModelPath = try container.decodeIfPresent(String.self, forKey: .customModelPath)
        self.appearance = try container.decodeIfPresent(AppAppearance.self, forKey: .appearance) ?? .light
        self.webSearchEnabled = try container.decodeIfPresent(Bool.self, forKey: .webSearchEnabled) ?? true
        self.voiceReplyMode = try container.decodeIfPresent(VoiceReplyMode.self, forKey: .voiceReplyMode) ?? .whenSpeaking
        self.selectedVoiceIdentifier = try container.decodeIfPresent(String.self, forKey: .selectedVoiceIdentifier)
        self.voiceAutoSend = try container.decodeIfPresent(Bool.self, forKey: .voiceAutoSend) ?? true
        self.voiceSpeechRate = try container.decodeIfPresent(Double.self, forKey: .voiceSpeechRate) ?? 0.50
        self.voiceVerboseMode = try container.decodeIfPresent(Bool.self, forKey: .voiceVerboseMode) ?? false
    }
}
