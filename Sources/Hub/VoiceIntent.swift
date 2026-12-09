import Foundation

// Turkish voice commands matched by rule. Apple's small on-device model picks the wrong action or chats back too
// often for commands, so the usual ones are recognized here and only the rest goes to the model as conversation.
enum VoiceIntent: Equatable {
    case openApp(String)
    case startFocus(minutes: Int?)
    case stopFocus
    case addTask(title: String, due: Date?, tomorrow: Bool)
    case listTasks
    case musicPlay, musicPause, musicNext, musicPrevious
    case keepAwake(minutes: Int?)
    case stopKeepAwake
    case openToday
    case openTV
    case weather(city: String?, tomorrow: Bool)

    static func parse(_ spoken: String, apps: [String], now: Date = Date()) -> VoiceIntent? {
        let text = normalize(spoken)
        let words = Set(text.split(separator: " ").map(String.init))
        func has(_ stems: [String]) -> Bool {
            stems.contains { stem in stem.contains(" ") ? text.contains(stem) : words.contains { $0.hasPrefix(stem) } }
        }
        let stopping = has(["durdur", "dur", "kapat", "kapa", "bitir", "iptal", "kes", "sustur", "duraklat"])

        if has(["hava", "yağmur", "yağacak", "kar yağ", "sıcaklık", "derece", "şemsiye", "soğuk mu", "sıcak mı"]) {
            return .weather(city: city(in: text), tomorrow: text.contains("yarın"))
        }
        if has(["ekle", "hatırlat", "not al", "görev"]) && !has(["neler", "görevlerim", "listele"]) {
            return task(from: text, now: now)
        }
        if has(["odak", "odağ", "focus", "odaklan", "pomodoro", "konsantre", "çalışacağım", "çalışmam lazım"]) {
            return stopping ? .stopFocus : .startFocus(minutes: duration(in: text))
        }
        if has(["şarkı", "müzik", "müziğ", "muzik", "parça", "spotify", "çalan"]) {
            if has(["sonraki", "atla", "geç", "değiştir", "ileri"]) { return .musicNext }
            if has(["önceki", "geri", "başa"]) { return .musicPrevious }
            if stopping { return .musicPause }
            return .musicPlay
        }
        if has(["uyanık", "uyumasın", "uyumasin", "kafein", "açık kalsın", "ekran kapanmasın", "uyutma"]) {
            return stopping && !has(["kapanmasın"]) ? .stopKeepAwake : .keepAwake(minutes: duration(in: text))
        }
        if has(["bugün panel", "today", "planlayıcı", "günlük plan"]) { return .openToday }
        if has(["neler var", "görevlerim", "yapılacaklar", "ne yapacağım", "ajandam", "planım ne"]) { return .listTasks }
        if has(["televizyon", "tv", "kanal"]) { return .openTV }
        // An app named anywhere in the sentence: "Teams'e geç", "YouTube aç", "Outlook".
        let squashed = text.replacingOccurrences(of: " ", with: "")
        let named = apps.sorted { $0.count > $1.count }.first { app in
            let name = normalize(app).replacingOccurrences(of: " ", with: "")
            return name.count >= 2 && squashed.contains(name)
        }
        if let named { return .openApp(named) }
        return nil
    }

    // "ankara da hava nasıl" → Ankara; the word before a locative suffix or before "hava", unless it is a time word.
    static func city(in text: String) -> String? {
        let words = text.split(separator: " ").map(String.init)
        let skip: Set<String> = ["yarın", "bugün", "şu", "an", "bu", "akşam", "sabah", "gece", "öğlen", "dışarıda", "dışarı", "hava", "acaba"]
        for (index, word) in words.enumerated() where index > 0 && (["da", "de", "ta", "te"].contains(word) || word == "hava") {
            let candidate = words[index - 1]
            if !skip.contains(candidate), candidate.count > 2 { return candidate.prefix(1).uppercased(with: Locale(identifier: "tr-TR")) + candidate.dropFirst() }
        }
        return nil
    }

    // Lowercased with Turkish rules, apostrophes and punctuation turned into spaces.
    static func normalize(_ text: String) -> String {
        let lowered = text.lowercased(with: Locale(identifier: "tr-TR"))
        let cleaned = lowered.map { $0.isLetter || $0.isNumber || $0 == ":" ? $0 : " " }
        return String(cleaned).split(separator: " ").joined(separator: " ")
    }

    private static let numbers: [String: Int] = [
        "bir": 1, "iki": 2, "üç": 3, "dört": 4, "beş": 5, "altı": 6, "yedi": 7, "sekiz": 8, "dokuz": 9, "on": 10,
        "on beş": 15, "yirmi": 20, "yirmi beş": 25, "otuz": 30, "kırk": 40, "kırk beş": 45, "elli": 50, "altmış": 60, "doksan": 90,
    ]

    // "25 dakika", "yirmi beş dakika", "yarım saat", "bir buçuk saat", "2 saat".
    static func duration(in text: String) -> Int? {
        if text.contains("yarım saat") { return 30 }
        if text.contains("çeyrek saat") { return 15 }
        if let range = text.range(of: #"(\S+) buçuk saat"#, options: .regularExpression) {
            let word = String(text[range].split(separator: " ")[0])
            if let amount = Int(word) ?? numbers[word] { return amount * 60 + 30 }
        }
        let pattern = #"(\d+|[a-zçğıöşü]+(?: [a-zçğıöşü]+)?)\s*(buçuk\s*)?(saat|dakika|dk)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let amountRange = Range(match.range(at: 1), in: text), let unitRange = Range(match.range(at: 3), in: text) else { continue }
            let raw = String(text[amountRange])
            let amount = Int(raw) ?? numbers[raw] ?? raw.split(separator: " ").last.flatMap { numbers[String($0)] }
            guard let amount else { continue }
            let half = match.range(at: 2).location != NSNotFound
            return text[unitRange] == "saat" ? amount * 60 + (half ? 30 : 0) : amount
        }
        return nil
    }

    private static func task(from text: String, now: Date) -> VoiceIntent {
        let tomorrow = text.contains("yarın")
        var hour: Int?
        var minute = 0
        let patterns = [#"(\d{1,2})[:.](\d{2})"#, #"saat (\d{1,2})"#, #"(\d{1,2}) ?(?:da|de|ta|te|'da|'de)\b"#,
                        #"(?:sabah|öğlen|öğleden sonra|akşam|gece) (\d{1,2})"#]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let hourRange = Range(match.range(at: 1), in: text), let value = Int(text[hourRange]), value < 24 else { continue }
            hour = value
            if match.numberOfRanges > 2, let minuteRange = Range(match.range(at: 2), in: text), let m = Int(text[minuteRange]), m < 60 { minute = m }
            break
        }
        if let h = hour, h < 12, ["akşam", "öğleden sonra", "gece"].contains(where: text.contains) { hour = h == 12 ? 12 : h + 12 }
        var due: Date?
        if let hour {
            let base = tomorrow ? Calendar.current.date(byAdding: .day, value: 1, to: now)! : now
            due = Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: base)
        }
        return .addTask(title: title(from: text), due: due, tomorrow: tomorrow)
    }

    // What is left once the command words and the time are taken out: "akşam 6'da annemi ara diye hatırlat" → "annemi ara".
    static func title(from text: String) -> String {
        var body = text
        if let range = body.range(of: " diye ") { body = String(body[..<range.lowerBound]) }
        let drop = [#"\b\d{1,2}[:.]\d{2}\b"#, #"\bsaat \d{1,2}\b"#, #"\b\d{1,2} ?(da|de|ta|te)\b"#,
                    #"\b(yarın|bugün|sabah|öğlen|öğleden sonra|akşam|gece|saat)\b"#,
                    #"\b(görevini|görevi|görev|olarak|bir|listeye|listeme|ekle|ekler misin|hatırlat|hatırlatır mısın|bana|not al|lütfen)\b"#]
        for pattern in drop {
            body = body.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
        }
        return body.split(separator: " ").joined(separator: " ")
    }
}
