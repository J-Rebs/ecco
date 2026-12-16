import EccoCore
import SwiftUI

struct WeatherCardView: View {
    let weather: WeatherSnapshot

    private var skyGradientColors: [Color] {
        let code = weather.weatherCode
        if !weather.isDay {
            if code == 95 || code == 96 || code == 99 || code == 61 || code == 63 || code == 65 || code == 80 || code == 81 || code == 82 {
                return [Color(hex: 0x162233), Color(hex: 0x263547)]
            }
            return [Color(hex: 0x0B1933), Color(hex: 0x1E355E)]
        }

        switch code {
        case 0:
            return [Color(hex: 0x2474C9), Color(hex: 0x62ADEB)]
        case 1, 2:
            return [Color(hex: 0x2E73B8), Color(hex: 0x7BAED9)]
        case 3, 45, 48:
            return [Color(hex: 0x566A7F), Color(hex: 0x7B8FA3)]
        case 51, 53, 55, 56, 57, 61, 63, 65, 66, 67, 80, 81, 82:
            return [Color(hex: 0x394E66), Color(hex: 0x5D738C)]
        case 71, 73, 75, 77, 85, 86:
            return [Color(hex: 0x4E6E91), Color(hex: 0x8AA9C9)]
        case 95, 96, 99:
            return [Color(hex: 0x263245), Color(hex: 0x46556B)]
        default:
            if weather.sfSymbol.contains("rain") || weather.sfSymbol.contains("bolt") {
                return [Color(hex: 0x394E66), Color(hex: 0x5D738C)]
            }
            if weather.sfSymbol.contains("snow") {
                return [Color(hex: 0x4E6E91), Color(hex: 0x8AA9C9)]
            }
            return [Color(hex: 0x2474C9), Color(hex: 0x62ADEB)]
        }
    }

    private var globalMinLow: Int {
        weather.dailyForecast.map(\.lowF).min() ?? weather.lowF
    }

    private var globalMaxHigh: Int {
        weather.dailyForecast.map(\.highF).max() ?? weather.highF
    }

    private var hasMetrics: Bool {
        weather.feelsLikeF != nil || weather.humidityPercent != nil || weather.windMph != nil || weather.uvIndex != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            heroHeader

            if !weather.hourlyForecast.isEmpty {
                hourlyStrip
            }

            if !weather.dailyForecast.isEmpty {
                dailyList
            }

            if hasMetrics {
                metricsGrid
            }
        }
        .padding(16)
        .background(
            LinearGradient(
                colors: skyGradientColors,
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .cornerRadius(EccoRadius.lg)
        .overlay(
            RoundedRectangle(cornerRadius: EccoRadius.lg)
                .stroke(Color.white.opacity(0.22), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.14), radius: 10, x: 0, y: 4)
    }

    private var heroHeader: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(weather.locationName)
                    .font(EccoTypography.headlineMd)
                    .foregroundColor(.white)
                    .lineLimit(2)

                HStack(spacing: 8) {
                    Image(systemName: weather.sfSymbol)
                        .font(.title2)
                        .symbolRenderingMode(.multicolor)
                    Text(weather.conditionText)
                        .font(EccoTypography.bodyMd.weight(.medium))
                        .foregroundColor(Color.white.opacity(0.92))
                }

                Text("H:\(weather.highF)°  L:\(weather.lowF)°")
                    .font(EccoTypography.bodySm.weight(.medium))
                    .foregroundColor(Color.white.opacity(0.84))
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 8) {
                Text("\(weather.temperatureF)°")
                    .font(.system(size: 52, weight: .light, design: .rounded))
                    .foregroundColor(.white)
                    .monospacedDigit()
                    .lineLimit(1)

                Button {
                    MacAppBridge.openWeatherApp(latitude: weather.latitude, longitude: weather.longitude)
                } label: {
                    Label("Open in Weather", systemImage: "arrow.up.forward.app")
                        .font(EccoTypography.labelMd)
                        .foregroundColor(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.white.opacity(0.18))
                        .clipShape(Capsule())
                        .overlay(
                            Capsule()
                                .stroke(Color.white.opacity(0.25), lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
                .help("Open the Weather app on your Mac")
            }
        }
    }

    private var hourlyStrip: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("HOURLY FORECAST", systemImage: "clock")
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundColor(Color.white.opacity(0.76))

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 16) {
                    ForEach(weather.hourlyForecast.prefix(12)) { hour in
                        VStack(spacing: 6) {
                            Text(hour.hourLabel)
                                .font(EccoTypography.labelMd)
                                .foregroundColor(hour.hourLabel == "Now" ? .white : Color.white.opacity(0.85))

                            Image(systemName: hour.sfSymbol)
                                .font(.callout)
                                .symbolRenderingMode(.multicolor)
                                .frame(height: 18)

                            if let precip = hour.precipChance, precip >= 20 {
                                Text("\(precip)%")
                                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                                    .foregroundColor(Color(hex: 0x8BE0FF))
                            } else {
                                Text(" ")
                                    .font(.system(size: 10))
                            }

                            Text("\(hour.temperatureF)°")
                                .font(EccoTypography.bodyMd.weight(.semibold))
                                .foregroundColor(.white)
                                .monospacedDigit()
                        }
                        .frame(minWidth: 40)
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .padding(12)
        .background(Color.white.opacity(0.14))
        .cornerRadius(EccoRadius.md)
        .overlay(
            RoundedRectangle(cornerRadius: EccoRadius.md)
                .stroke(Color.white.opacity(0.16), lineWidth: 1)
        )
    }

    private var dailyList: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("\(min(weather.dailyForecast.count, 7))-DAY FORECAST", systemImage: "calendar")
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundColor(Color.white.opacity(0.76))

            VStack(spacing: 8) {
                ForEach(Array(weather.dailyForecast.prefix(7).enumerated()), id: \.element.id) { index, day in
                    HStack(spacing: 10) {
                        Text(day.dayLabel)
                            .font(EccoTypography.bodySm.weight(index == 0 ? .semibold : .medium))
                            .foregroundColor(.white)
                            .frame(width: 48, alignment: .leading)

                        HStack(spacing: 4) {
                            Image(systemName: day.sfSymbol)
                                .font(.callout)
                                .symbolRenderingMode(.multicolor)
                            if let precip = day.precipChance, precip >= 20 {
                                Text("\(precip)%")
                                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                                    .foregroundColor(Color(hex: 0x8BE0FF))
                            }
                        }
                        .frame(width: 56, alignment: .leading)

                        Text("\(day.lowF)°")
                            .font(EccoTypography.bodySm.weight(.medium))
                            .foregroundColor(Color.white.opacity(0.78))
                            .monospacedDigit()
                            .frame(width: 34, alignment: .trailing)

                        TemperatureRangeBar(
                            low: day.lowF,
                            high: day.highF,
                            globalMin: globalMinLow,
                            globalMax: globalMaxHigh,
                            currentTemp: index == 0 ? weather.temperatureF : nil
                        )
                        .frame(height: 6)

                        Text("\(day.highF)°")
                            .font(EccoTypography.bodySm.weight(.semibold))
                            .foregroundColor(.white)
                            .monospacedDigit()
                            .frame(width: 34, alignment: .trailing)
                    }
                }
            }
        }
        .padding(12)
        .background(Color.white.opacity(0.14))
        .cornerRadius(EccoRadius.md)
        .overlay(
            RoundedRectangle(cornerRadius: EccoRadius.md)
                .stroke(Color.white.opacity(0.16), lineWidth: 1)
        )
    }

    private var metricsGrid: some View {
        HStack(spacing: 10) {
            if let feels = weather.feelsLikeF {
                WeatherMetricTile(icon: "thermometer.medium", title: "FEELS LIKE", value: "\(feels)°")
            }
            if let humidity = weather.humidityPercent {
                WeatherMetricTile(icon: "humidity.fill", title: "HUMIDITY", value: "\(humidity)%")
            }
            if let wind = weather.windMph {
                WeatherMetricTile(icon: "wind", title: "WIND", value: "\(wind) mph")
            }
            if let uv = weather.uvIndex {
                WeatherMetricTile(icon: "sun.max.trianglebadge.exclamationmark", title: "UV INDEX", value: String(format: "%.0f", uv))
            }
        }
    }
}

private struct TemperatureRangeBar: View {
    let low: Int
    let high: Int
    let globalMin: Int
    let globalMax: Int
    let currentTemp: Int?

    var body: some View {
        GeometryReader { geo in
            let span = max(1, globalMax - globalMin)
            let startFrac = max(0, min(1, Double(low - globalMin) / Double(span)))
            let endFrac = max(startFrac, min(1, Double(high - globalMin) / Double(span)))
            let width = geo.size.width
            let barX = width * startFrac
            let barW = max(8, width * (endFrac - startFrac))

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.black.opacity(0.22))

                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [Color(hex: 0x5CC8FF), Color(hex: 0xFFD166), Color(hex: 0xFF8C42)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: barW)
                    .offset(x: barX)

                if let currentTemp {
                    let curFrac = max(0, min(1, Double(currentTemp - globalMin) / Double(span)))
                    let dotSize: CGFloat = 8
                    let dotX = max(0, min(width - dotSize, width * curFrac - dotSize / 2))
                    Circle()
                        .fill(Color.white)
                        .overlay(
                            Circle()
                                .stroke(Color.black.opacity(0.25), lineWidth: 1)
                        )
                        .frame(width: dotSize, height: dotSize)
                        .offset(x: dotX)
                }
            }
        }
    }
}

private struct WeatherMetricTile: View {
    let icon: String
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.caption2)
                Text(title)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
            }
            .foregroundColor(Color.white.opacity(0.75))

            Text(value)
                .font(EccoTypography.titleMd)
                .foregroundColor(.white)
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.white.opacity(0.14))
        .cornerRadius(EccoRadius.regular)
        .overlay(
            RoundedRectangle(cornerRadius: EccoRadius.regular)
                .stroke(Color.white.opacity(0.16), lineWidth: 1)
        )
    }
}
