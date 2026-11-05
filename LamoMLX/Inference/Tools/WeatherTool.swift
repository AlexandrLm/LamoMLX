import Foundation
import MLXLMCommon

/// Current weather and a three-day forecast from Open-Meteo. No API key is
/// needed. When the user does not name a place, the device's own position is
/// used instead of asking for a city.
nonisolated enum WeatherTool {
    struct Input: Codable, Sendable {
        let location: String?
    }

    /// The formatted text goes back to the model; the place label becomes the
    /// suffix of the finished activity row.
    struct Report: Codable, Sendable, Equatable {
        let text: String
        let place: String
    }

    static let definition = Tool<Input, String>(
        name: AgentToolName.weather.rawValue,
        description:
            "Get current weather and a 3-day forecast for a place. "
            + "Omit location to use the device's current position.",
        parameters: [
            .optional(
                "location", type: .string,
                description:
                    "City or place name. Omit when the user did not name a place."
            )
        ],
        handler: { input in
            try await report(location: input.location).text
        }
    )

    static func execute(_ call: ToolCall) async throws -> Report {
        let tool = Tool<Input, Report>(
            schema: definition.schema,
            handler: { input in
                try await report(location: input.location)
            }
        )
        return try await call.execute(with: tool)
    }

    static func detail(for call: ToolCall) -> String {
        let location = ToolSupport.stringArgument(for: call, key: "location")
        guard !location.isEmpty else {
            return String(localized: "Текущее местоположение")
        }
        return ToolSupport.shortened(location, limit: 110)
    }

    static func weather(location: String) async throws -> String {
        try await report(location: location).text
    }

    /// Resolves the place first: an explicit name through Open-Meteo's
    /// geocoder, otherwise the device's own coarse position.
    static func report(location rawLocation: String?) async throws -> Report {
        let cleaned = (rawLocation ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if cleaned.isEmpty {
            let fix = try await DeviceLocation.shared.fix()
            let name = await DeviceLocation.shared.placeName(for: fix)
            return try await forecast(
                latitude: fix.latitude,
                longitude: fix.longitude,
                placeParts: [name ?? "Current location"]
            )
        }

        guard let place = try await geocode(cleaned) else {
            return Report(
                text: "Place \"\(cleaned)\" not found. Ask the user to clarify the city.",
                place: cleaned
            )
        }

        var placeParts = [place.name]
        if let admin = place.admin1, admin != place.name {
            placeParts.append(admin)
        }
        if let country = place.country, country != place.name {
            placeParts.append(country)
        }
        return try await forecast(
            latitude: place.latitude,
            longitude: place.longitude,
            placeParts: placeParts
        )
    }

    private static func geocode(_ name: String) async throws -> Place? {
        var geocode = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")
        geocode?.queryItems = [
            URLQueryItem(name: "name", value: name),
            URLQueryItem(name: "count", value: "1"),
            URLQueryItem(name: "language", value: "ru"),
            URLQueryItem(name: "format", value: "json"),
        ]
        guard let geocodeURL = geocode?.url else { throw ToolFailure.badURL }

        let (placeData, _) = try await ToolSupport.fetch(geocodeURL)
        let places = try JSONDecoder().decode(GeocodeResponse.self, from: placeData)
        return places.results?.first
    }

    private static func forecast(
        latitude: Double,
        longitude: Double,
        placeParts: [String]
    ) async throws -> Report {
        var forecast = URLComponents(string: "https://api.open-meteo.com/v1/forecast")
        forecast?.queryItems = [
            URLQueryItem(name: "latitude", value: String(latitude)),
            URLQueryItem(name: "longitude", value: String(longitude)),
            URLQueryItem(
                name: "current",
                value:
                    "temperature_2m,apparent_temperature,relative_humidity_2m,precipitation,weather_code,wind_speed_10m"
            ),
            URLQueryItem(
                name: "daily",
                value:
                    "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max"
            ),
            URLQueryItem(name: "timezone", value: "auto"),
            URLQueryItem(name: "forecast_days", value: "3"),
        ]
        guard let forecastURL = forecast?.url else { throw ToolFailure.badURL }

        let (forecastData, _) = try await ToolSupport.fetch(forecastURL)
        let report = try JSONDecoder().decode(ForecastResponse.self, from: forecastData)

        let place = placeParts.joined(separator: ", ")
        let current = report.current
        var lines = [
            place
                + (report.timezone.map { " · \($0)" } ?? ""),
            "Now: \(temperature(current.temperature_2m)), feels like \(temperature(current.apparent_temperature)), \(weatherDescription(current.weather_code)), humidity \(current.relative_humidity_2m)%, wind \(oneDecimal(current.wind_speed_10m)) km/h, precipitation \(oneDecimal(current.precipitation)) mm.",
            "Forecast:",
        ]

        for index in 0..<min(3, report.daily.time.count) {
            guard index < report.daily.weather_code.count,
                index < report.daily.temperature_2m_max.count,
                index < report.daily.temperature_2m_min.count
            else { break }

            let chance =
                index < report.daily.precipitation_probability_max.count
                ? report.daily.precipitation_probability_max[index]
                : 0
            lines.append(
                "\(shortDate(report.daily.time[index])): \(temperature(report.daily.temperature_2m_min[index]))…\(temperature(report.daily.temperature_2m_max[index])), \(weatherDescription(report.daily.weather_code[index])), precipitation \(chance)%."
            )
        }

        if let abbreviation = report.timezone_abbreviation {
            lines.append("Time: \(abbreviation).")
        }
        return Report(text: lines.joined(separator: "\n"), place: place)
    }

    private static func weatherDescription(_ code: Int) -> String {
        switch code {
        case 0: return "clear"
        case 1: return "mostly clear"
        case 2: return "partly cloudy"
        case 3: return "overcast"
        case 45, 48: return "fog"
        case 51, 53, 55: return "drizzle"
        case 56, 57: return "freezing drizzle"
        case 61, 63, 65: return "rain"
        case 66, 67: return "freezing rain"
        case 71, 73, 75: return "snow"
        case 77: return "snow grains"
        case 80, 81, 82: return "rain showers"
        case 85, 86: return "snow showers"
        case 95: return "thunderstorm"
        case 96, 99: return "thunderstorm with hail"
        default: return "precipitation"
        }
    }

    private static func temperature(_ value: Double) -> String {
        "\(oneDecimal(value)) °C"
    }

    private static func oneDecimal(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...1)))
    }

    private static let dateParser: DateFormatter = {
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.dateFormat = "yyyy-MM-dd"
        return parser
    }()

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "d MMM"
        return formatter
    }()

    private static func shortDate(_ iso: String) -> String {
        guard let date = dateParser.date(from: iso) else { return iso }
        return dateFormatter.string(from: date)
    }

    nonisolated private struct GeocodeResponse: Decodable {
        let results: [Place]?
    }

    nonisolated private struct Place: Decodable {
        let name: String
        let latitude: Double
        let longitude: Double
        let country: String?
        let admin1: String?
    }

    nonisolated private struct ForecastResponse: Decodable {
        struct Current: Decodable {
            let temperature_2m: Double
            let apparent_temperature: Double
            let relative_humidity_2m: Int
            let precipitation: Double
            let weather_code: Int
            let wind_speed_10m: Double
        }

        struct Daily: Decodable {
            let time: [String]
            let weather_code: [Int]
            let temperature_2m_max: [Double]
            let temperature_2m_min: [Double]
            let precipitation_probability_max: [Int]
        }

        let current: Current
        let daily: Daily
        let timezone: String?
        let timezone_abbreviation: String?
    }
}
