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

public struct ChatMessage: Identifiable, Codable, Equatable {
    public let id: UUID
    public let role: MessageRole
    public var content: String
    public let timestamp: Date
    public var weather: WeatherSnapshot?
    public var documentNames: [String]

    public init(
        id: UUID = UUID(),
        role: MessageRole,
        content: String,
        timestamp: Date = Date(),
        weather: WeatherSnapshot? = nil,
        documentNames: [String] = []
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.timestamp = timestamp
        self.weather = weather
        self.documentNames = documentNames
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

public struct UserPreferences: Codable, Equatable {
    public var selectedModelId: String
    public var homeCity: String
    public var dietaryNotes: String
    public var customModelPath: String?

    public init(
        selectedModelId: String = "balanced",
        homeCity: String = "",
        dietaryNotes: String = "",
        customModelPath: String? = nil
    ) {
        self.selectedModelId = selectedModelId
        self.homeCity = homeCity
        self.dietaryNotes = dietaryNotes
        self.customModelPath = customModelPath
    }
}
