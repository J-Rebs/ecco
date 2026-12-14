import Foundation

public struct DailyWeather: Codable, Equatable, Hashable, Identifiable {
    public var id: String { dateISO }
    public let dateISO: String
    public let dayLabel: String
    public let sfSymbol: String
    public let highF: Int
    public let lowF: Int

    public init(dateISO: String, dayLabel: String, sfSymbol: String, highF: Int, lowF: Int) {
        self.dateISO = dateISO
        self.dayLabel = dayLabel
        self.sfSymbol = sfSymbol
        self.highF = highF
        self.lowF = lowF
    }
}

public struct WeatherSnapshot: Codable, Equatable, Hashable {
    public let locationName: String
    public let temperatureF: Int
    public let conditionText: String
    public let sfSymbol: String
    public let highF: Int
    public let lowF: Int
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
        fetchedAt: Date = Date()
    ) {
        self.locationName = locationName
        self.temperatureF = temperatureF
        self.conditionText = conditionText
        self.sfSymbol = sfSymbol
        self.highF = highF
        self.lowF = lowF
        self.dailyForecast = dailyForecast
        self.fetchedAt = fetchedAt
    }

    public func promptSummary() -> String {
        let forecastLines = dailyForecast.prefix(5).map { day in
            "- \(day.dayLabel): high \(day.highF)°F, low \(day.lowF)°F"
        }.joined(separator: "\n")
        return """
        Live weather for \(locationName):
        Currently \(temperatureF)°F and \(conditionText) (today's high \(highF)°F, low \(lowF)°F).
        Upcoming days:
        \(forecastLines)
        """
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
        self.fetchedAt = fetchedAt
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

public struct ChatMessage: Identifiable, Codable, Equatable {
    public let id: UUID
    public let role: MessageRole
    public var content: String
    public let timestamp: Date
    public var weather: WeatherSnapshot?
    public var documentNames: [String]
    public var macHelpReferences: [MacHelpReference]?
    public var trip: TripSnapshot?

    public init(
        id: UUID = UUID(),
        role: MessageRole,
        content: String,
        timestamp: Date = Date(),
        weather: WeatherSnapshot? = nil,
        documentNames: [String] = [],
        macHelpReferences: [MacHelpReference]? = nil,
        trip: TripSnapshot? = nil
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.timestamp = timestamp
        self.weather = weather
        self.documentNames = documentNames
        self.macHelpReferences = macHelpReferences
        self.trip = trip
    }
}

public struct ChatConversation: Identifiable, Codable, Equatable {
    public let id: UUID
    public var title: String
    public var createdAt: Date
    public var updatedAt: Date
    public var messages: [ChatMessage]

    public init(
        id: UUID = UUID(),
        title: String = "New Chat",
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        messages: [ChatMessage] = []
    ) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.messages = messages
    }
}

public struct ModelPreset: Identifiable, Codable, Equatable, Hashable {
    public let id: String
    public let displayName: String
    public let subtitle: String
    public let sizeLabel: String
    public let fileName: String
    public let downloadURL: URL
    public let recommendedFor8GB: Bool

    public init(
        id: String,
        displayName: String,
        subtitle: String,
        sizeLabel: String,
        fileName: String,
        downloadURL: URL,
        recommendedFor8GB: Bool
    ) {
        self.id = id
        self.displayName = displayName
        self.subtitle = subtitle
        self.sizeLabel = sizeLabel
        self.fileName = fileName
        self.downloadURL = downloadURL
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

public struct UserPreferences: Codable, Equatable {
    public var selectedModelId: String
    public var homeCity: String
    public var dietaryNotes: String
    public var customModelPath: String?
    public var appearance: AppAppearance

    private enum CodingKeys: String, CodingKey {
        case selectedModelId
        case homeCity
        case dietaryNotes
        case customModelPath
        case appearance
    }

    public init(
        selectedModelId: String = "balanced",
        homeCity: String = "",
        dietaryNotes: String = "",
        customModelPath: String? = nil,
        appearance: AppAppearance = .light
    ) {
        self.selectedModelId = selectedModelId
        self.homeCity = homeCity
        self.dietaryNotes = dietaryNotes
        self.customModelPath = customModelPath
        self.appearance = appearance
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.selectedModelId = try container.decodeIfPresent(String.self, forKey: .selectedModelId) ?? "balanced"
        self.homeCity = try container.decodeIfPresent(String.self, forKey: .homeCity) ?? ""
        self.dietaryNotes = try container.decodeIfPresent(String.self, forKey: .dietaryNotes) ?? ""
        self.customModelPath = try container.decodeIfPresent(String.self, forKey: .customModelPath)
        self.appearance = try container.decodeIfPresent(AppAppearance.self, forKey: .appearance) ?? .light
    }
}
