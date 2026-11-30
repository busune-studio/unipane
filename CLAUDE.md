# Hub (macOS, Swift)

Necdet'in kişisel macOS uygulaması: iş günü boyunca kullandığı az sayıdaki uygulamayı (web servisleri ve native Mac uygulamaları) tek pencerede toplar, aralarında hızlı geçiş sağlar. Ticari ürün değil; kişisel proje. Daha önceki Electron sürümü konsept olarak `busune-studio/hub` reposunda duruyor, kodu kullanılmıyor.

## İletişim
- Türkçe yanıt ver. Kısa yaz: önce sonuç, sonra gerekirse detay.
- Emin olmadığın varsayımı söyle, sessizce varsayma.

## Kod kuralları
- Kod yorumları **İngilizce** ve **yalnızca gerektiğinde** (kodun kendisinin anlatamadığı "neden"). Türkçe yorum, bölüm başlığı (`// MARK:`), anlatıcı yorum yok.
- Arayüz metinleri **İngilizce** (menüler, ayarlar, ipuçları, katalog, izin açıklamaları). Sohbet Türkçe kalır.
- Swift 6 araç zinciri, dil modu Swift 5 (`Package.swift`). Minimum macOS 15.
- Xcode projesi yok; SwiftPM + `scripts/build-app.sh`. Proje yalnızca Command Line Tools ile de derlenebilmeli.
- **`@State` kullanma, `@ViewState` kullan.** Yeni SDK'larda `@State` bir makro ve eklentisi yalnızca Xcode'da var; Command Line Tools ile derleme kırılıyor. Aynı nedenle diğer SwiftUI makrolarından (`@Entry`, `@Animatable`, `#Preview`) kaçın. Kontrol: `DEVELOPER_DIR=/Library/Developer/CommandLineTools swift build -c release`.

## Ürün ilkeleri
- **Az uygulama, hızlı geçiş.** Amaç her şeyi toplamak değil; 4–6 ana uygulama arasında anında geçmek. (Shift deneyimi: çok şey eklenince geçiş yine yorucu oldu.)
- **Arka planda akanlar uygulama değil, yüzey.** Müzik alt çubukta, video PiP'te. Spotify'ı tam ekran açmak anlamsız.
- Teams, Outlook, Claude, ChatGPT gibi uygulamalar native kalabilir; web servisleri Hub'ın içinde WebKit ile açılır.

## Mimari

```mermaid
flowchart TD
    App[HubApp] --> Model[HubModel]
    Model --> Sessions[WebSession x N<br/>WKWebView]
    Model --> Native[NativeAppHost<br/>Accessibility API]
    Model --> Music[MusicController<br/>osascript]
    Views[ContentView] --> Stage[WebStage]
    Views --> TopBar
    Views --> MusicBar
    Views --> Anchor[ContentAnchor] --> Native
    Settings[SettingsView] --> Model
```

| Dosya | Görev |
|---|---|
| `HubModel.swift` | Uygulama listesi (`HubItem`: web veya native), seçim, `apps.json` kalıcılığı, simge önbelleği, okunmamış rozetleri, kullanılmayan web servislerini uyutma |
| `WebSession.swift` | Her web uygulaması için bir `WKWebView`; Safari UA, popup pencereleri, PiP, başlıktan okunmamış sayısı |
| `NativeAppHost.swift` | Native uygulamayı açar, penceresini içerik alanına AX API ile yerleştirir, gizler, odağı yönetir |
| `Music.swift` | Spotify / Apple Music (osascript) ve Hub içindeki Spotify / Apple Music web oynatıcılarının durumu ve kontrolü, alt çubuk |
| `Catalog.swift` | Hazır web servisleri kataloğu ve seçme ekranı |
| `Views.swift` | Ana pencere, kenar çubuğu, üst şerit, ekleme ekranı, Mac uygulama seçici |
| `SettingsView.swift` | Ayarlar penceresi, `SettingsKey` (UserDefaults anahtarları) |
| `WindowFill.swift` | Yeşil düğme: macOS tam ekranı yerine aynı masaüstünde ekranı doldurma |
| `Shortcuts.swift` | Sistem geneli kısayollar (Carbon `RegisterEventHotKey`) ve ⌥Tab geçiş paneli |
| `Notifications.swift` | Web bildirimlerini macOS bildirimine çeviren köprü (`Notification` yerine geçen betik + `UNUserNotificationCenter`) |

Veri: `~/Library/Application Support/Hub/apps.json` ve `icons/`. Ayarlar: `UserDefaults` (`studio.busune.hub`). Web oturumları: `WKWebsiteDataStore.default()` (tüm web uygulamaları tek profil paylaşır; bir Google girişi hepsinde geçerli).

## Alınmış kararlar (nedenleriyle)
- **Electron → Swift/WebKit.** Electron'da Google girişi engelleniyordu ve Netflix için Widevine gerekiyordu. WKWebView'da Safari UA ile Google girişi çalışıyor, Netflix FairPlay ile oynuyor.
- **Safari User-Agent:** `applicationNameForUserAgent = "Version/<Safari sürümü> Safari/605.1.15"`; sürüm `/Applications/Safari.app`'ten okunur.
- **Passkey çalışmıyor.** Gömülü WebKit'te passkey için Apple'ın tarayıcı yetkisi gerekiyor. Google girişinde "Try another way" → şifre ile girilir.
- **PiP:** WebKit'in özel `_togglePictureInPicture`'ı sekme değişiminde işe yaramıyor; web standardı `requestPictureInPicture()` `callAsyncJavaScript` ile çağrılıyor (zorunlu kullanıcı hareketi sayılıyor). Netflix videoyu shadow DOM içinde tuttuğu için arama shadow root'ları da geziyor. Giden sayfa 1,5 sn görünür bırakılıyor; hemen gizlenirse PiP isteği düşüyor. Özel ayar `allowsPictureInPictureMediaPlayback` KVC ile açılıyor.
- **Native uygulamalar gerçekten gömülemez.** macOS başka uygulamanın penceresini içine almaya izin vermiyor; pencere içerik alanının üstüne AX API ile konumlanıyor. Erişilebilirlik izni gerekir. Pencere masaüstleri (Spaces) arasında taşınamaz. Gizleme AX `kAXHiddenAttribute` ile yapılır: Safari `NSRunningApplication.hide()` komutunu yok sayıyor, Teams ise gizlendikten sonra geri gelebildiği için yarım saniye sonra tekrar kontrol edilir.
- **macOS tam ekranı kapalı.** Tam ekran Hub'ı ayrı Space'e taşıyor, native pencereler gelemiyor. Yeşil düğme / ⌃⌘F aynı masaüstünde `visibleFrame`'i dolduruyor.
- **Odak:** Hub'daki bir tıklamadan (müzik çubuğu, üst şerit) sonra seçili native uygulama 0,2 sn sonra tekrar öne getirilir; sheet açıksa veya ayarlar penceresi öndeyse getirilmez.
- **Müzik:** MediaRemote özel çerçevesi yeni macOS'ta kısıtlı; bu yüzden Spotify ve Apple Music'e osascript ile soruluyor. Uygulama açık değilse dokunulmaz (açılmaz). Hub içindeki web oynatıcılardan yalnızca Spotify web ve Apple Music web (`open.spotify.com`, `music.apple.com`) çubuğa gelir; YouTube gibi video siteleri gelmez (onlar PiP ile). Bunlar `navigator.mediaSession` ile okunur. Spotify web ses öğesini DOM dışında tutar ve `playbackState` bildirmez: çalma durumu kendi çal düğmesinin `aria-label`'ından, süre `data-testid` saatlerinden okunur; ileri sarma ve ses Spotify'ın kendi range kaydırıcılarına (`playback-progressbar` ms, `volume-bar` 0–1) native setter + `input`/`change` olayıyla yazılır, bu yüzden 5 sn ve %10 adımlıdır. Spotify'daki tek `<video>` döngüdeki Canvas klibidir; süre ondan okunmaz. Çubuk: süre yoklamalar arasında tahminle akar (tam saniye sapmaları yutulur), kapak renginden parıltı, karışık/tekrar/beğen düğmeleri yalnızca oynatıcı o bilgiyi verdiğinde görünür (Spotify uygulamasında AppleScript'te beğeni yok; Spotify web'de beğeni yalnızca eklenir, çünkü beğenilmiş şarkının düğmesi çalma listesi menüsünü açıyor).

## Derleme ve imzalama
```bash
./scripts/build-app.sh          # build/Hub.app üretir
open build/Hub.app
```
- Script imza kimliğini şu sırayla seçer: `Apple Development: …` → `Hub Local Signing` (kendinden imzalı) → ad-hoc.
- **Apple Development (Team ID'li) imza şart sayılır:** Team ID olmadan macOS her derlemeyi farklı uygulama sayar; Erişilebilirlik izni ve keychain ("Hub WebCrypto Master Key") her derlemeden sonra yeniden sorulur.
- Sertifika zinciri için Apple WWDR G3 ara sertifikası keychain'de olmalı.
- Çalışan Hub'ı yeniden başlatmak: `pkill -f "Hub.app/Contents/MacOS/Hub"; open build/Hub.app`.
- `log` zsh'ta başka bir şeye bağlı olabilir; sistem logu için `/usr/bin/log show --predicate 'process == "Hub"'`.

- **Kısayollar:** Gerçek ⌘Tab sistemin; Hub'ınki ⌥Tab (⌘Tab gibi: ⌥ basılıyken Tab/⇧Tab, bırakınca geçer, ⌥Esc vazgeçer) ve ⌥⌘1…9. Carbon hot key'leri native uygulama öndeyken de çalışır ve ek izin istemez; ⌥'nin bırakılması `NSEvent.modifierFlags` 60 Hz yoklanarak anlaşılır. Ayarlardan kapatılabilir.
- **Bildirimler:** Gömülü WebKit'te `Notification` çalışmıyor; her sayfaya belge başında bir betik `window.Notification`, `ServiceWorkerRegistration.showNotification` ve izin sorgusunu "granted" olarak değiştirip `hubNotification` mesajıyla Hub'a iletir. Hub `UNUserNotificationCenter` ile gösterir (servis simgesi ek olarak), tıklanınca servisi öne alır ve sayfanın `onclick`'ini çağırır. Servis o an öndeyse bildirim gösterilmez. Service worker'ın kendi içinden gönderdiği bildirimler yakalanamaz.

## Bilinen sınırlar ve sıradaki fikirler
- Native pencere Hub taşınırken bir an geriden gelir; birden çok penceresi olan uygulamada yalnızca ana pencere hizalanır.
- Hub dışına ⌘Tab ile geçince otomatik PiP yok (yalnızca Hub içi sekme geçişi).
- Rozetler: web servislerinde başlığın başındaki sayı ("(3) WhatsApp"); sayıyı başa koymayan servislerde (Gmail) rozet çıkmaz. Mac uygulamalarında Dock'taki rozet AX ile okunur.
- Uyutma yalnızca web servislerine uygulanır; "Keep always on" işaretli servisler Hub açılırken yüklenir ve hiç uyumaz. Müzik çalan veya PiP'teki sayfa uyumaz.
- Fikirler: Hub dışına çıkınca otomatik PiP, macOS tam ekranında native pencerelerin de gelmesi (elzem değil). Yan yana görünüm bekleyebilir. Komut paleti ve pano geçmişi istenmiyor (pano için Raycast kullanılıyor).
- Toplantı şeridi bekletiliyor: Mac Takvim'inde iş hesabı yok, yeni Outlook AppleScript desteklemiyor. Aday kaynak: Outlook web'in takvim yayınlama (ICS) linki, ayarlarda isteğe bağlı.
