import Foundation

/// The time of day, the season and the weather over the island.
nonisolated struct IslandSky: Equatable {
    enum Weather: String, CaseIterable { case sunny, wind, rain, snow }
    enum Season: String, CaseIterable { case spring, summer, autumn, winter }

    var weather = Weather.sunny
    var season = Season.spring
    /// Hours since midnight, and when the sun comes up and goes down.
    var hour: Float = 15
    var sunrise: Float = 6.6
    var sunset: Float = 19.2

    /// 0 by day to 1 by night.
    var night: Float { 1 - smooth(sunrise - 1.1, sunrise + 0.15, hour) * (1 - smooth(sunset - 0.1, sunset + 1.2, hour)) }
    private var pink: Float { smooth(sunrise - 0.9, sunrise + 0.05, hour) * (1 - smooth(sunrise + 0.4, sunrise + 1.9, hour)) }
    private var gold: Float { smooth(sunset - 1.9, sunset - 0.35, hour) * (1 - smooth(sunset + 0.1, sunset + 1.1, hour)) }
    /// How much of a sunrise or sunset there is.
    var warmth: Float { max(pink, gold) }
    /// How much the lamps are on.
    var lamps: Float { max(clamp(night + warmth * 0.85), weather == .rain ? 0.5 : 0) }
    var isDark: Bool { night + warmth * 0.85 > 0.5 }
    /// How strongly the wind moves things.
    var wind: Float { weather == .wind ? 1.9 : weather == .rain ? 0.8 : 0.4 }

    // MARK: Colors

    struct Colors {
        var top, bottom, shallow, deep, sun, above, below: IslandColor
        var sunStrength, aboveStrength: Float
    }

    var colors: Colors {
        let (top, bottom, shallow, deep, sun, strength, above, below, aboveStrength): (String, String, String, String, String, Float, String, String, Float) = switch weather {
        case .sunny: ("#7cc4ea", "#dff1f2", "#a6e6dc", "#58b2cc", "#fff0d8", 2.35, "#cfe6f5", "#9db577", 0.72)
        case .rain: ("#7f97a6", "#bccace", "#8fc0be", "#5b8fa0", "#cfdbe2", 0.75, "#c4d2da", "#7f9270", 0.95)
        case .snow: ("#a9c6dc", "#edf3f7", "#b4dbe0", "#6fa9c0", "#fff4ea", 1.35, "#dce9f4", "#b7c3cc", 0.85)
        case .wind: ("#8cc8e6", "#e6f1ee", "#a2e2d9", "#54abc6", "#fff0d8", 2.0, "#cfe3ef", "#9db577", 0.75)
        }
        let glow = IslandColor("#ff9e6b").mixed(with: IslandColor("#ffab9e"), pink), dusk = IslandColor("#22335f")
        let warm = warmth * (weather == .rain ? 0.4 : 1), dark = night
        func tinted(_ hex: String, _ warmBy: Float, _ darkBy: Float) -> IslandColor {
            IslandColor(hex).mixed(with: glow, warmBy * warm).mixed(with: dusk, darkBy * dark)
        }
        return Colors(
            top: tinted(top, 0.34, 0.9), bottom: tinted(bottom, 0.82, 0.86), shallow: tinted(shallow, 0.3, 0.8), deep: tinted(deep, 0.12, 0.84),
            sun: IslandColor(sun).mixed(with: IslandColor("#ffb27a"), warmth).mixed(with: IslandColor("#9fb6ff"), dark),
            above: IslandColor(above).mixed(with: IslandColor("#ffd9c4"), warmth).mixed(with: IslandColor("#7f97d6"), dark),
            below: IslandColor(below).mixed(with: IslandColor("#3a4a6e"), dark * 0.6),
            sunStrength: strength * (1 - 0.36 * warmth) * (1 - 0.7 * dark), aboveStrength: aboveStrength * (1 - 0.2 * warmth) * (1 - 0.5 * dark)
        )
    }

    /// Where the light comes from: across the sky by day, high up by night.
    var sunFrom: Vec3 {
        let q = clamp((hour - sunrise) / (sunset - sunrise))
        return [mix(11 - 23 * q, -7, night), mix(4.6 + 8.6 * sin(.pi * q), 12, night), 8]
    }

    /// What leaves turn toward this season, and how far.
    var leaves: (color: IslandColor, amount: Float) {
        switch season {
        case .spring: (IslandColor("#74ad55"), 0)
        case .summer: (IslandColor("#74ad55"), 0.25)
        case .autumn: (IslandColor("#e09445"), 0.8)
        case .winter: (IslandColor("#93a878"), 0.55)
        }
    }
}

extension IslandSky {
    /// The sky for a moment, where the phone is.
    ///
    /// The app doesn't ask for a location just for this. The time zone says
    /// roughly how far east someone is and which half of the world they're in,
    /// which is close enough for a sunset. The weather is made up from the
    /// date, so it changes from day to day and stays put within one.
    init(at date: Date, timeZone: TimeZone = .current, seed: Int) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.month, .hour, .minute], from: date), day = calendar.ordinality(of: .day, in: .year, for: date) ?? 1
        let isSouth = Self.isSouth(timeZone)

        let winters: Set = isSouth ? [6, 7, 8] : [12, 1, 2], springs: Set = isSouth ? [9, 10, 11] : [3, 4, 5], summers: Set = isSouth ? [12, 1, 2] : [6, 7, 8]
        let month = parts.month ?? 1
        season = winters.contains(month) ? .winter : springs.contains(month) ? .spring : summers.contains(month) ? .summer : .autumn
        hour = Float(parts.hour ?? 12) + Float(parts.minute ?? 0) / 60

        // How long the day is around 38 degrees north or south.
        let tilt = -23.44 * cos(2 * .pi / 365 * Double(day + 10)) * .pi / 180, latitude = (isSouth ? -33.0 : 38.0) * .pi / 180
        let half = acos(max(-1, min(1, (cos(90.833 * .pi / 180) - sin(latitude) * sin(tilt)) / (cos(latitude) * cos(tilt))))) * 12 / .pi
        let noon = 12 + (timeZone.isDaylightSavingTime(for: date) ? 1.0 : 0)
        sunrise = Float(noon - half)
        sunset = Float(noon + half)

        var random = IslandRandom(day &* 733 &+ seed &* 17 &+ 3)
        for _ in 0..<3 { _ = random.next() }
        let roll = random.next()
        weather = switch season {
        case .winter: roll < 0.4 ? .snow : roll < 0.52 ? .wind : .sunny
        case .spring: roll < 0.26 ? .rain : roll < 0.44 ? .wind : .sunny
        case .summer: roll < 0.12 ? .rain : roll < 0.24 ? .wind : .sunny
        case .autumn: roll < 0.22 ? .rain : roll < 0.52 ? .wind : .sunny
        }
    }

    private static func isSouth(_ zone: TimeZone) -> Bool {
        let name = zone.identifier
        if name.hasPrefix("Australia/") || name.hasPrefix("Antarctica/") { return true }
        return ["Pacific/Auckland", "America/Sao_Paulo", "America/Argentina", "America/Buenos_Aires", "America/Santiago", "America/Montevideo", "America/Lima",
                "America/La_Paz", "America/Asuncion", "Africa/Johannesburg", "Africa/Harare", "Africa/Maputo", "Asia/Jakarta"].contains { name.hasPrefix($0) }
    }
}
