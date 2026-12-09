import AVFoundation
import FoundationModels
import Speech

// Talk to the pet: speech is turned into text on the Mac (Turkish dictation), commands are recognized by rule
// (VoiceIntent) and answered with fixed sentences, and anything else is small talk with Apple's on-device language
// model. Nothing leaves the Mac and no API key is needed. The model's own tool calling was tried first: in Turkish it
// chatted back or picked the wrong action too often.
@MainActor
final class VoiceAssistant: ObservableObject {
    enum State { case idle, listening, thinking }
    @Published private(set) var state: State = .idle

    private weak var model: HubModel?
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "tr-TR"))
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recognition: SFSpeechRecognitionTask?
    private var heard = ""
    private var silenceTimer: Timer?
    private var limitTimer: Timer?
    private var replies: [String] = []

    func attach(_ model: HubModel) { self.model = model }

    var isEnabled: Bool { UserDefaults.standard.bool(forKey: SettingsKey.voice) }

    func toggle() {
        switch state {
        case .idle: Task { await listen() }
        case .listening: finish()
        case .thinking: break
        }
    }

    private func listen() async {
        guard isEnabled, let model else { return }
        guard await Self.permissions() else {
            return model.pet.voiceReply("Mikrofon ve konuşma tanıma izni lazım. Sistem Ayarları → Gizlilik'e bakar mısın?")
        }
        guard let recognizer, recognizer.isAvailable else {
            return model.pet.voiceReply("Türkçe konuşma tanıma şu an kullanılamıyor.")
        }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        request.addsPunctuation = false
        self.request = request
        heard = ""

        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in request.append(buffer) }
        do {
            engine.prepare()
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            return model.pet.voiceReply("Mikrofonu açamadım.")
        }

        state = .listening
        model.pet.voiceListening()
        recognition = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let final = result?.isFinal == true || error != nil
            Task { @MainActor in
                guard let self, self.state == .listening else { return }
                if let text, !text.isEmpty {
                    self.heard = text
                    self.model?.pet.voiceHeard(text)
                    self.waitForSilence(1.3)
                }
                if final { self.finish() }
            }
        }
        // Nothing said at all: give up after a few seconds. Always stop after fifteen.
        waitForSilence(5)
        limitTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.finish() }
        }
    }

    private func waitForSilence(_ seconds: Double) {
        silenceTimer?.invalidate()
        silenceTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.finish() }
        }
    }

    private func stopListening() {
        silenceTimer?.invalidate()
        limitTimer?.invalidate()
        silenceTimer = nil
        limitTimer = nil
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        recognition?.cancel()
        request = nil
        recognition = nil
    }

    private func finish() {
        guard state == .listening else { return }
        stopListening()
        let text = heard.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            state = .idle
            model?.pet.voiceReply("Bir şey duymadım.")
            return
        }
        state = .thinking
        model?.pet.voiceThinking()
        Task {
            let answer: String
            answer = await respond(to: text)
            state = .idle
            model?.pet.voiceReply(answer)
        }
    }

    // Commands go through the rule parser; anything else is small talk for the model.
    private func respond(to text: String) async -> String {
        guard let model else { return "" }
        replies = []
        if let intent = VoiceIntent.parse(text, apps: model.apps.map(\.name)) {
            if case .weather(let city, let tomorrow) = intent { return await LiveInfo.weather(city: city, tomorrow: tomorrow) }
            perform(intent)
            return replies.joined(separator: " ")
        }
        guard #available(macOS 26, *) else { return "Sohbet için macOS 26 ve Apple Intelligence gerekiyor." }
        return await chat(text)
    }

    // Small talk only; needs Apple Intelligence. Commands above work without it.
    @available(macOS 26, *)
    private func chat(_ text: String) async -> String {
        guard case .available = SystemLanguageModel.default.availability else {
            return "Bunu anlayamadım. Sohbet için Apple Intelligence'ın açık olması gerekiyor."
        }
        let now = Date().formatted(.dateTime.weekday(.wide).day().month(.wide).hour().minute().locale(Locale(identifier: "tr-TR")))
        let name = UserDefaults.standard.string(forKey: SettingsKey.petName) ?? "Mochi"
        let session = LanguageModelSession(instructions: """
            Sen \(name), kullanıcının Mac masaüstünde yaşayan sevimli bir maskotsun. Her soruya bildiğin kadarıyla gerçekten
            cevap ver: genel kültür, tavsiye, hesap, kelime anlamı, şaka, sohbet. En fazla iki kısa cümle, doğal ve doğru Türkçe.
            İnternete erişimin yok: canlı skor, haber, borsa gibi anlık bilgiler sorulursa bunu bilemeyeceğini kısaca söyle.
            Şu an: \(now).
            """)
        do {
            return try await session.respond(to: text, options: GenerationOptions(temperature: 0.5)).content
        } catch {
            return "Bunu anlayamadım, bir daha söyler misin?"
        }
    }

    private func perform(_ intent: VoiceIntent) {
        switch intent {
        case .openApp(let name): switchApp(name)
        case .startFocus(let minutes): startFocus(minutes: minutes)
        case .stopFocus: stopFocus()
        case .addTask(let title, let due, let tomorrow): addTask(title: title, due: due, tomorrow: tomorrow)
        case .listTasks: replies.append(tasks())
        case .musicPlay: music("play")
        case .musicPause: music("pause")
        case .musicNext: music("next")
        case .musicPrevious: music("previous")
        case .keepAwake(let minutes): keepAwake(on: true, minutes: minutes)
        case .stopKeepAwake: keepAwake(on: false, minutes: nil)
        case .openToday: openToday()
        case .openTV: openTV()
        case .weather: break
        }
    }

    private static func permissions() async -> Bool {
        let speech = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
        }
        guard speech else { return false }
        return await AVCaptureDevice.requestAccess(for: .audio)
    }

    // Actions the tools perform. Each records the sentence the pet will say.
    private func switchApp(_ name: String) {
        guard let model, let item = model.apps.first(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame })
            ?? model.apps.first(where: { $0.name.localizedCaseInsensitiveContains(name) }) else {
            return replies.append("\(name) diye bir uygulama bulamadım.")
        }
        model.bringForward(item.id)
        replies.append("\(item.name) açıldı.")
    }

    private func startFocus(minutes: Int?) {
        guard let model else { return }
        let minutes = minutes.flatMap { (1...180).contains($0) ? $0 : nil }
        model.focus.start(minutes: minutes)
        let length = minutes ?? UserDefaults.standard.integer(forKey: SettingsKey.focusMinutes)
        replies.append("\(length) dakikalık odak başladı.")
    }

    private func stopFocus() {
        model?.focus.stop()
        replies.append("Odağı durdurdum.")
    }

    private func addTask(title: String, due: Date?, tomorrow: Bool) {
        guard let model else { return }
        guard !title.isEmpty else { return replies.append("Görevin adını anlayamadım.") }
        model.planner.add(title: title, due: due)
        let when = due.map { (tomorrow ? "yarın " : "") + $0.formatted(date: .omitted, time: .shortened) } ?? (tomorrow ? "yarın" : nil)
        replies.append(when.map { "\"\(title)\" görevini \($0) için ekledim." } ?? "\"\(title)\" görevini ekledim.")
    }

    private func tasks() -> String {
        guard let model else { return "" }
        let open = model.planner.open
        guard !open.isEmpty else { return "Açık görevin yok." }
        return "Açık görevlerin: " + open.prefix(5).map { task in
            task.due.map { "\($0.formatted(date: .omitted, time: .shortened)) \(task.title)" } ?? task.title
        }.joined(separator: "; ")
    }

    private func music(_ action: String) {
        guard let music = model?.music else { return }
        // Unipane only talks to a player that is already open (Spotify, Music or a web player).
        guard music.nowPlaying != nil else { return replies.append("Açık bir müzik çalar bulamadım. Spotify'ı açıp bir şarkı seçer misin?") }
        let playing = music.nowPlaying?.isPlaying == true
        switch action {
        case "play":
            if !playing { music.playPause() }
            replies.append("Müziği başlattım.")
        case "pause":
            if playing { music.playPause() }
            replies.append("Müziği durdurdum.")
        case "next":
            music.next()
            replies.append("Sonraki şarkı.")
        case "previous":
            music.previous()
            replies.append("Önceki şarkı.")
        default: break
        }
    }

    private func keepAwake(on: Bool, minutes: Int?) {
        guard let awake = model?.keepAwake else { return }
        if on {
            awake.turnOn(minutes: minutes)
            replies.append(minutes.map { "Mac \($0) dakika uyanık kalacak." } ?? "Mac uyanık kalacak.")
        } else {
            awake.turnOff()
            replies.append("Uyanık tutmayı kapattım.")
        }
    }

    private func openToday() {
        model?.openPlanner()
        replies.append("Bugün paneli açık.")
    }

    private func openTV() {
        model?.openTV()
        replies.append("TV açılıyor.")
    }
}
