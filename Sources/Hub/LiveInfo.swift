import Foundation

// Weather for the pet from Open-Meteo (free, no key). Only the city goes out; never the spoken sentence.
// Football scores were tried with ESPN's site API, but it refuses requests that don't come from a browser.
enum LiveInfo {
    private static func json(_ url: String) async -> [String: Any]? {
        guard let url = URL(string: url), let (data, _) = try? await URLSession.shared.data(from: url) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    private static func place(_ name: String) async -> (name: String, lat: Double, lon: Double)? {
        guard let query = name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let data = await json("https://geocoding-api.open-meteo.com/v1/search?name=\(query)&count=1&language=tr"),
              let first = (data["results"] as? [[String: Any]])?.first,
              let lat = first["latitude"] as? Double, let lon = first["longitude"] as? Double else { return nil }
        return (first["name"] as? String ?? name, lat, lon)
    }

    private static func condition(_ code: Int) -> String {
        switch code {
        case 0: "açık"
        case 1, 2: "parçalı bulutlu"
        case 3: "kapalı"
        case 45, 48: "sisli"
        case 51...57: "çisentili"
        case 61...67: "yağmurlu"
        case 71...77: "karlı"
        case 80...82: "sağanak yağışlı"
        case 85, 86: "kar sağanaklı"
        case 95...99: "gök gürültülü"
        default: "değişken"
        }
    }

    // With no city in the sentence, the city of the Mac's time zone (Europe/Istanbul → Istanbul).
    static func weather(city: String?, tomorrow: Bool) async -> String {
        let fallback = TimeZone.current.identifier.split(separator: "/").last.map { $0.replacingOccurrences(of: "_", with: " ") } ?? "Istanbul"
        var found = await place(city ?? fallback)
        if found == nil, city == nil { found = await place("Istanbul") }
        guard let place = found else { return "\(city ?? "Bu şehir") için hava durumunu bulamadım." }
        let url = "https://api.open-meteo.com/v1/forecast?latitude=\(place.lat)&longitude=\(place.lon)"
            + "&current=temperature_2m,weather_code&daily=temperature_2m_max,temperature_2m_min,precipitation_probability_max,weather_code"
            + "&timezone=auto&forecast_days=2"
        guard let data = await json(url), let daily = data["daily"] as? [String: Any],
              let highs = daily["temperature_2m_max"] as? [Double], let lows = daily["temperature_2m_min"] as? [Double],
              let rain = daily["precipitation_probability_max"] as? [Int], let codes = daily["weather_code"] as? [Int],
              highs.count > 1, lows.count > 1, rain.count > 1, codes.count > 1 else {
            return "Hava durumuna şu an ulaşamadım."
        }
        let day = tomorrow ? 1 : 0
        let range = "en düşük \(Int(lows[day].rounded()))°, en yüksek \(Int(highs[day].rounded()))°"
        let rainNote = rain[day] >= 40 ? ", yağış ihtimali %\(rain[day]). Şemsiye al!" : rain[day] >= 15 ? ", yağış ihtimali %\(rain[day])." : "."
        if tomorrow { return "Yarın \(place.name) \(condition(codes[1])), \(range)\(rainNote)" }
        if let current = data["current"] as? [String: Any], let temp = current["temperature_2m"] as? Double, let code = current["weather_code"] as? Int {
            return "\(place.name)'da şu an \(Int(temp.rounded()))°, \(condition(code)). Bugün \(range)\(rainNote)"
        }
        return "Bugün \(place.name) \(condition(codes[0])), \(range)\(rainNote)"
    }
}
