# Hub (macOS, Swift)

**Unipane** (eski adı Hub; repo, tür ve dosya adlarında Hub kalıyor). Necdet'in macOS uygulaması: iş günü boyunca kullandığı az sayıdaki uygulamayı (web servisleri ve native Mac uygulamaları) tek pencerede toplar, aralarında hızlı geçiş sağlar. Ticari ürün değil; açık kaynak (MIT), Homebrew ile dağıtılıyor. Daha önceki Electron sürümü konsept olarak `busune-studio/hub` reposunda duruyor, kodu kullanılmıyor.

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
| `Clock.swift` | Dijital saat: üst şeridin sağında (`TopBarClock`) ya da kenar çubuğunda (`SidebarClock`, Views.swift); sıradaki saatli görev, tıklayınca Today paneli. Ayarlar → Appearance → Clock: yer, 12/24 saat, saniye, tarih |
| `Links.swift` | Hub varsayılan tarayıcıyken gelen linkleri yönlendirir (`LinkRouter`): kenar çubuğundaki bir servisin adresine giden link o serviste, diğerleri seçilen tarayıcıda açılır; ayarlar → Web → Links |
| `SettingsView.swift` | Ayarlar penceresi (Sistem Ayarları gibi solda renkli simgeli bölümler, her konu ayrı panel), `SettingsKey` (UserDefaults anahtarları) |
| `WindowFill.swift` | Yeşil düğme: macOS tam ekranı yerine aynı masaüstünde ekranı doldurma |
| `Shortcuts.swift` | Sistem geneli kısayollar (Carbon `RegisterEventHotKey`) ve ⌥Tab geçiş paneli |
| `Planner.swift` | Sağ panel (⌥N): "Today" görev listesi ve not; `planner.json` |
| `Focus.swift` | Pomodoro zamanlayıcısı (`FocusTimer`) ve alt çubuktaki odak denetimi |
| `Downloads.swift` | Web servislerinden indirme (`WKDownload` → `~/Downloads`), alt çubuktaki indirme göstergesi, "uyanık tut" (`KeepAwake`) |
| `Phone.swift` | iPhone Mirroring yan yuvası (`PhoneHost`, ⌥I) ve pencereyi arka plandan kesen `HoleMask` |
| `TV.swift` | Canlı TV: Xtream Codes istemcisi (`TVController`), kanal listesi ve oynatıcı (`TVView`), ayarlar sekmesi; şifre anahtar zincirinde |
| `Theme.swift` | Temalar (`HubTheme`: System, Dim, Midnight, Catppuccin (Mocha), Nordic, Mist, Sand, Custom), temalı arka plan/kart, simge stili, ayarlardaki tema kartları |
| `MenuBar.swift` | Menü çubuğu simgesi (`MenuBarExtra`, odak sırasında kalan süre) ve paneli: gün, odak, müzik, görevler, hızlı düğmeler, uygulamalar |
| `Pet.swift` | Masaüstünde dolaşan evcil hayvan (`PetController`, 5 figür: Cat, Dog, Panda, Chick, Hayko; `Resources/Pets/*.png`), ayarlar → Pet |
| `Notifications.swift` | Web bildirimlerini macOS bildirimine çeviren köprü (`Notification` yerine geçen betik + `UNUserNotificationCenter`) |

Veri: `~/Library/Application Support/Hub/apps.json`, `planner.json` ve `icons/`. Ayarlar: `UserDefaults` (`studio.busune.hub`). Web oturumları: `WKWebsiteDataStore.default()` (tüm web uygulamaları tek profil paylaşır; bir Google girişi hepsinde geçerli).

## Alınmış kararlar (nedenleriyle)
- **Electron → Swift/WebKit.** Electron'da Google girişi engelleniyordu ve Netflix için Widevine gerekiyordu. WKWebView'da Safari UA ile Google girişi çalışıyor, Netflix FairPlay ile oynuyor.
- **Web Inspector:** Özel WebKit ayarı `developerExtrasEnabled` KVC ile açık; web servislerinde sağ tık → "Inspect Element" Web Inspector'ı açar. Sayfalar `isInspectable` olduğu için Safari → Geliştir menüsünden de bağlanılabilir. Inspector alta yerleşince kendini `WebStage`'in kutusuna ekleyip sayfayı küçültür: Hub yalnızca kendi `WKWebView`'larını gizler (önceden kutudaki her şeyi gizleyip Inspector'ı kaybediyor, sayfayı yarım boyda bırakıyordu) ve görünür başka bir alt görünüm kalmayınca sayfaları yeniden tam boya getirir.
- **Site verisini temizleme:** Kenar çubuğunda sağ tık → "Clear website data…" servisin alan adına ait çerez, depo ve önbelleği siler, sayfayı yeniden yükler (aynı alan adındaki diğer servisleri de etkiler). Cloudflare'in WebKit'i ara sıra engellemesine karşı denendi: aynı IP'den Chrome geçerken WebKit 403 alıyordu, bazen tersi.
- **Safari User-Agent:** `applicationNameForUserAgent = "Version/<Safari sürümü> Safari/605.1.15"`; sürüm `/Applications/Safari.app`'ten okunur.
- **Passkey çalışmıyor.** Gömülü WebKit'te passkey için Apple'ın tarayıcı yetkisi gerekiyor. Google girişinde "Try another way" → şifre ile girilir.
- **PiP:** WebKit'in özel `_togglePictureInPicture`'ı sekme değişiminde işe yaramıyor; web standardı `requestPictureInPicture()` `callAsyncJavaScript` ile çağrılıyor (zorunlu kullanıcı hareketi sayılıyor). Netflix videoyu shadow DOM içinde tuttuğu için arama shadow root'ları da geziyor. Giden sayfa 1,5 sn görünür bırakılıyor; hemen gizlenirse PiP isteği düşüyor. Özel ayar `allowsPictureInPictureMediaPlayback` KVC ile açılıyor.
- **Native uygulamalar gerçekten gömülemez.** macOS başka uygulamanın penceresini içine almaya izin vermiyor; pencere içerik alanının üstüne AX API ile konumlanıyor. Erişilebilirlik izni gerekir. Pencere masaüstleri (Spaces) arasında taşınamaz. Gizleme AX `kAXHiddenAttribute` ile yapılır: Safari `NSRunningApplication.hide()` komutunu yok sayıyor, Teams ise gizlendikten sonra geri gelebildiği için yarım saniye sonra tekrar kontrol edilir.
- **macOS tam ekranı kapalı.** Tam ekran Hub'ı ayrı Space'e taşıyor, native pencereler gelemiyor. Yeşil düğme / ⌃⌘F aynı masaüstünde `visibleFrame`'i dolduruyor.
- **Odak:** Hub'daki bir tıklamadan (müzik çubuğu, üst şerit) sonra seçili native uygulama 0,2 sn sonra tekrar öne getirilir; sheet açıksa veya ayarlar penceresi öndeyse getirilmez.
- **Müzik:** MediaRemote özel çerçevesi yeni macOS'ta kısıtlı; bu yüzden Spotify ve Apple Music'e osascript ile soruluyor. Uygulama açık değilse dokunulmaz (açılmaz). Hub içindeki web oynatıcılardan yalnızca Spotify web ve Apple Music web (`open.spotify.com`, `music.apple.com`) çubuğa gelir; YouTube gibi video siteleri gelmez (onlar PiP ile). Bunlar `navigator.mediaSession` ile okunur. Spotify web ses öğesini DOM dışında tutar ve `playbackState` bildirmez: çalma durumu kendi çal düğmesinin `aria-label`'ından, süre `data-testid` saatlerinden okunur; ileri sarma ve ses Spotify'ın kendi range kaydırıcılarına (`playback-progressbar` ms, `volume-bar` 0–1) native setter + `input`/`change` olayıyla yazılır, bu yüzden 5 sn ve %10 adımlıdır. Spotify'daki tek `<video>` döngüdeki Canvas klibidir; süre ondan okunmaz. Çubuk: süre yoklamalar arasında tahminle akar (tam saniye sapmaları yutulur), kapak renginden parıltı, karışık/tekrar/beğen düğmeleri yalnızca oynatıcı o bilgiyi verdiğinde görünür (Spotify uygulamasında AppleScript'te beğeni yok; Spotify web'de beğeni yalnızca eklenir, çünkü beğenilmiş şarkının düğmesi çalma listesi menüsünü açıyor).

## Derleme ve imzalama
```bash
./scripts/build-app.sh          # build/Unipane.app üretir
open build/Unipane.app
```
- Script imza kimliğini şu sırayla seçer: `Apple Development: …` → `Hub Local Signing` (kendinden imzalı) → ad-hoc.
- **Apple Development (Team ID'li) imza şart sayılır:** Team ID olmadan macOS her derlemeyi farklı uygulama sayar; Erişilebilirlik izni ve keychain ("Hub WebCrypto Master Key") her derlemeden sonra yeniden sorulur.
- Sertifika zinciri için Apple WWDR G3 ara sertifikası keychain'de olmalı.
- Çalışan Hub'ı yeniden başlatmak: `pkill -f "Unipane.app/Contents/MacOS/Unipane"; open build/Unipane.app`.
- `log` zsh'ta başka bir şeye bağlı olabilir; sistem logu için `/usr/bin/log show --predicate 'process == "Unipane"'`.

- **Kısayollar:** Gerçek ⌘Tab sistemin; Hub'ınki ⌥Tab (⌘Tab gibi: ⌥ basılıyken Tab/⇧Tab, bırakınca geçer, ⌥Esc vazgeçer) ve ⌥⌘1…9. Carbon hot key'leri native uygulama öndeyken de çalışır ve ek izin istemez; ⌥'nin bırakılması `NSEvent.modifierFlags` 60 Hz yoklanarak anlaşılır. Ayarlardan kapatılabilir.
- **Bildirimler:** Gömülü WebKit'te `Notification` çalışmıyor; her sayfaya belge başında bir betik `window.Notification`, `ServiceWorkerRegistration.showNotification` ve izin sorgusunu "granted" olarak değiştirip `hubNotification` mesajıyla Hub'a iletir. Hub `UNUserNotificationCenter` ile gösterir (servis simgesi ek olarak), tıklanınca servisi öne alır ve sayfanın `onclick`'ini çağırır. Servis o an öndeyse bildirim gösterilmez. Service worker'ın kendi içinden gönderdiği bildirimler yakalanamaz.
- **Today paneli:** Üretkenlik araçları uygulama değil yüzey: kenar çubuğuna uygulama olarak eklenmez, içerik alanının sağında açılan panel olur (içerik daralır, native pencere de buna göre yerleşir). Panel ana pencerenin parçası değil: ana pencerede boş bir yuva bırakılır, panel bu yuvanın üstüne konan ayrı, etkinleştirmeyen (`nonactivatingPanel`) bir pencerede durur. Alt pencere (child window) değildir: alt pencereye tıklamak ana pencereyi öne getirip ortadaki native uygulamayı örtüyordu. Bunun yerine yuvayı izler, Hub penceresi öne geldiğinde (key/main olunca, Hub etkinleşince) kendini yeniden üste alır. ×, Esc ve kenar çubuğu düğmesi her zaman kapatır; ⌥N Hub ya da ortadaki uygulama öndeyse kapatır, değilse açar. Böylece klavyeyi alırken Hub öne gelmez ve ortadaki native uygulama önde kalır. Açarken önce ortadaki uygulama (native ya da Hub) öne getirilir, panel ondan sonra klavyeyi alır; sonradan öne gelen uygulama klavyeyi geri alırdı. Bitmemiş görevler ertesi güne devreder ("From Mon"), bitenler günü bitince listeden düşer, 30 günden eski bitenler silinir. ⌥N Hub dışından her zaman açar, yalnızca Hub öndeyken kapatır. Görevin başına ya da sonuna yazılan saat ("14:00 Rapor", "Rapor 14.30") bugünün hatırlatması olur: başlıktan ayrılır, satırda etiket olarak görünür, geçince kırmızıya döner. Hatırlatmalar her görev değişikliğinde baştan kurulur (bekleyen tüm `task-` bildirimleri silinir, ileri tarihli açık görevler yeniden eklenir); bildirimde "Mark as done" ve "Remind me in 10 minutes" eylemleri var. Günün ilk Hub kullanımında (açılış ya da Hub'ın öne gelmesi) panel selamla kendiliğinden açılır; `lastDailyPlan` UserDefaults'ta tutulur, ayarlardan kapatılabilir.

- **Odak (pomodoro):** Alt çubuğun solunda; müzik çubuğu kapalı ya da müzik yokken de görünür. Odak → kısa mola (her 4. odaktan sonra 3 kat uzun mola) → boşta. Süre `Timer` ile izlenir, çalışırken App Nap'e karşı `ProcessInfo.beginActivity` tutulur. Odak sırasında (ayar açıksa) Hub'ın web bildirimleri gösterilmez, servis adlarıyla biriktirilir ve mola bildiriminde tek özet olarak gelir; rozetler gizlenir. Mac uygulamalarının kendi bildirimlerine dokunulamaz. Günün tamamlanan odak sayısı `focusDay`/`focusCount` ile UserDefaults'ta. Today panelindeki bir görevden odak başlatılabilir, görev adı çubukta görünür.

- **İndirme:** Gömülü WebKit indirmeyi kendisi yapmaz. `download` özniteliği, `Content-Disposition: attachment` ya da gösterilemeyen MIME türü indirmeye çevrilir; dosya `~/Downloads`'a (ad çakışırsa "ad (1).uzantı") yazılır, alt çubukta ilerleme görünür, bitince bildirim gelir ve dosya Today panelinin rafına eklenir. Popup pencerelerdeki indirmeler ele alınmaz; başka siteye giden düz linkler zaten varsayılan tarayıcıda açılır.
- **Raf (Shelf):** Today panelinde notun üstünde. Dosyalar taşınmaz, yalnızca yolları `planner.json`'da tutulur (silinmiş olanlar açılışta düşer); web sayfasından sürüklenen resimler `shelf/` klasörüne PNG olarak yazılır. Raftan web servislerine ve Finder'a sürüklenebilir.
- **Uyanık tut:** Alt çubukta; ekranın ve Mac'in uyumasını `ProcessInfo.beginActivity(.idleDisplaySleepDisabled, .idleSystemSleepDisabled)` ile engeller. Sağ tık: 30 dk / 1 sa / 2 sa / süresiz. Ayarlardaki "Keep the Mac awake whenever Hub is open" Hub açılırken süresiz açar (Caffeine yerine); Hub kapanınca etki biter.

- **Simgeler:** Web servisi simgesi bir kez kaydedildiyse sayfa onu değiştiremez (Gmail okunmamış sayısını favicon'a çizdiği için o an alınan simge bozuk kalıyordu). Simge sayfanın kendisinden alınır, sırası: `apple-touch-icon` → manifest'teki en büyük "any" simge → en büyük `rel=icon` (adresinde unread/count geçen atlanır) → `/favicon.ico`. Google'ın favicon servisi sayfa simgesi için kullanılmaz: Gmail'e genel "G", şirket içi adreslere gri küre veriyor. Sağ tık → "Reload icon" aynı sırayla zorla yeniden alır; geçerli bir resim gelmezse eski simge kalır. Simgesi olmayan site baş harfiyle görünür.
- **Sıralama:** Kenar çubuğunda simgeye basılı tutup yukarı/aşağı sürükleyerek sıralanır (⌘1…9 sırayı izler). Sistem sürükle-bırakı (`onDrag`/`onDrop`) kenar çubuğunun pencere sürükleme hareketiyle çakıştığı için kullanılmıyor; simge üzerinde `highPriorityGesture(DragGesture)` var, hareketsiz tıklama düğmeye gider. Sürükleme sırasında liste değişmez (değişirse simge imlecin altından kayıp titriyordu): sürüklenen simge imleci izler, aradakiler bir slot kayar, sıra bırakınca tek seferde değişir. Hareket `.global` koordinatta ölçülür.

- **iPhone Mirroring:** Uygulama listesinde değil, sağda ayrı bir yuva (⌥I, kenar çubuğundaki telefon düğmesi). `com.apple.ScreenContinuity` penceresi AX ile yuvaya ortalanır; pencere boyutu değiştirilmez (yalnızca sabit boyutları var), yuva genişliği pencereye uyar. Hub öne gelince ana penceresi telefonu örteceği için ana pencere saydam (`isOpaque = false`, arka plan `clear`) ve arka plandaki `VisualEffect` telefonun durduğu yerde `HoleMask` ile kesilir: telefon Hub önde olsa da görünür. Kesilen alan pencerenin tamamı değil, yalnızca telefon: iPhone Mirroring penceresinde telefonun yanlarında ve altında 8 pt, üstünde (araç çubuğu için) 38 pt saydam boşluk var, telefonun köşe yarıçapı ~50 pt (`.continuous`); varsayılan boyutta ölçüldü, "Larger" boyutunda değişebilir. iPhone Mirroring dokunma ve kaydırmayı yalnızca etkin uygulamayken alır: genel ve yerel `NSEvent` izleyicileri telefonun üzerindeki kaydırma/tıklamada onu etkinleştirir (ilk hareket kaybolabilir). Telefon açılırken etkinleştiği için Hub'ın penceresi ortadaki native uygulamanın üstünde kalabiliyordu; telefon yerleşince ortadaki native uygulama yeniden öne alınır (`onReady`). Kapatınca uygulama AX ile gizlenir.

- **TV (IPTV):** Uygulama listesinde değil, kenar çubuğunun altında kendi düğmesi (⌥T); açıkken ortayı kaplar, kapanınca seçili uygulamaya dönülür (native ise yeniden öne alınır), oynarken çıkılırsa PiP'e geçer. Sağlayıcı bağlantısı Xtream Codes (`player_api.php`, kullanıcı adı + şifre); sunucu ve kullanıcı adı UserDefaults'ta, şifre anahtar zincirinde (`studio.busune.hub.tv`). Hesap izin veriyorsa yayın `.m3u8` (HLS) istenir, çünkü AVPlayer ham MPEG-TS oynatamaz; yalnızca `.ts` veren sunucu için VLC/mpv motoru gerekir (eklenmedi). Otomatik PiP için `AVPlayerView` değil, doğrudan `AVPlayerLayer` + `AVPictureInPictureController` kullanılır; TV görünümü bir kez açıldıktan sonra gizli olarak bağlı kalır ki katman PiP için var olsun. Sağlayıcılar çoğunlukla `http` kullandığı için Info.plist'te `NSAllowsArbitraryLoads` açık (tüm uygulama için). Live / Movies / Series sekmeleri: filmler (`get_vod_streams`) ve diziler (`get_series`, bölümler `get_series_info`) sekme ilk açıldığında yüklenir, afiş ızgarası olarak gösterilir; film ve bölümlerde sarma çubuğu var, kalınan yer `tvResume`'da (son 60 sn izlenmiş sayılır). AVPlayer MKV/AVI açamaz: ızgarada turuncu etiketle işaretlenir, VLC ya da IINA kuruluysa onlara verilir. Canlı yayın takılınca (`playbackStalled`) 8 sn içinde toparlanmazsa aynı adres yeniden yüklenir; oynatıcının üzerinde erişim günlüğünden yayın hızı, bağlantı hızı, takılma ve yeniden başlatma sayısı görünür (bağlantı hızı yayın hızının altındaysa sorun sağlayıcı/ağ). Hub yalnızca oynatıcıdır; içeriğin yasallığı kullanıcının sorumluluğunda.

- **Temalar:** Yalnızca Hub'ın çerçevesini boyar (arka plan, kartlar, paneller); web sayfaları ve native uygulamalar kendi renklerinde kalır, web sayfaları temanın açık/koyu görünümünü `prefers-color-scheme` ile izler. Tema açık/koyu belirliyorsa Appearance ayarı devre dışı kalır. Vurgu rengi "System" iken temanın kendi vurgusu kullanılır. Temalı yüzeyler (`ThemedCard`, `ThemedChrome`, `AccentTint`) tema ayarlarını kendi `@AppStorage`'larından okuyup `HubTheme.resolve`'a verir: SwiftUI bir görünümü yalnızca gövdesinin gerçekten okuduğu ayar değişince yeniler; `HubTheme.current` (UserDefaults'tan doğrudan okuma) kullanılırsa tema seçilince ekran değişmiyordu. System teması macOS'un saydam kenar çubuğu malzemesini kullanır, diğerleri düz renktir. Simge stili: Color, Monochrome (seçili/üzerine gelince renklenir), Tinted (vurgu renginde).

- **Menü çubuğu:** `MenuBarExtra` (`.window` stili) Hub'ın her uygulama öndeyken ulaşılabilen küçük paneli. Simge `sidebar.left`; odak/mola sırasında kalan süreyi gösterir. Etiketteki geri sayım `TimelineView` ile değil saniyelik bir `Timer` ile güncellenir: `MenuBarExtra` etiketinde `TimelineView` durum simgesini sonsuz döngüde yeniden çizdirip ana iş parçacığını kilitliyordu (odak başlatınca Hub donuyordu). Panel: tarih ve sıradaki hatırlatma, odak başlat/duraklat/durdur, çalan müzik, ilk 4 açık görev (tıklayınca biter), Today/Awake/iPhone/TV düğmeleri, uygulama simgeleri (tıklayınca `bringForward`), Settings ve Quit. Appearance ayarlarından kapatılabilir.

- **Link yönlendirme:** Hub `http`/`https` için kayıtlı (Info.plist `CFBundleURLTypes`) ve `public.html` belge türünü açıyor (`CFBundleDocumentTypes`); ikincisi olmadan Sistem Ayarları'ndaki "Default web browser" listesinde çıkmıyor; varsayılan tarayıcı yapılınca macOS linkleri `application(_:open:)` ile verir. Eşleşme yalnızca servisin kendi host'u ya da alt alan adlarıyla yapılır, ortak üst alan adı yetmez (docs.google.com Gmail'de açılmasın diye); aynı host'ta birden çok servis varsa yolu en uzun eşleşen seçilir. Hub sayfalarından başka siteye giden linkler de aynı yönlendiriciden geçer; "Open in browser" her zaman gerçek tarayıcıya gider. Eşleşmeyenler ayarda seçilen tarayıcıya (varsayılan Chrome) gider.
- **Native pencere Hub'ı izler:** Sürükleme sırasında pencere çerçevesi değil, fare tıklamasındaki konum + fare farkı kullanılır (AppKit pencere çerçevesini sürüklerken geç günceller); 120 Hz zamanlayıcı fare bırakılana kadar çalışır, AX konum çağrısı ayrı kuyrukta ve yalnızca en son konumla yapılır (`WindowMover`). Ölçüm: önce 8–10 px geride, şimdi 0.

- **Geçiş animasyonu:** Uygulama değiştirirken yeni ekran kenar çubuğundaki yöne göre (aşağıdaki uygulama aşağıdan) 22 pt kayarak gelir. Web sayfası `CAAnimationGroup` ile 0,24 sn kayıp belirir (Reduce Motion'da yalnızca belirir); katman koordinatı çevrilmiş görünümlerde de yukarı doğrudur, bu yüzden aşağıdan gelmek için ofset negatif. Native pencere saydamlaştırılamaz, AX ile kaydırılır: önce başlangıç noktasına konup sonra gösterilir (yoksa eski yerinde bir an görünüyordu). Konumu hemen uygulamayan uygulamada (geri okunan konum farklıysa) kayma atlanır. Chrome adımları geç işlediği için onda kayma daha basamaklı. Ayarlar → Appearance'tan kapatılır.

- **Sürekli animasyon yok:** Boşta ekranı yeniden çizdiren hiçbir animasyon bırakılmaz (`repeatForever`, `.repeating` sembol efekti, her saniye tetiklenen `.linear(duration: 1)` geçişi). Fincan nabzı, saatin saniye çizgisi ve odak halkasının yumuşak dolması Hub'ı boşta %20 işlemcide tutuyordu; adım adım güncellenince %2,5'e indi. Müzik çubuğundaki ekolayzır kaldırıldı, ilerleme çubuğu saniyede bir adım atar: kare başı `TimelineView` müzik çalarken tüm pencereyi yeniden yerleştirip Hub'ı %18'de tutuyordu (sonra %11).

- **Evcil hayvan:** Ayrı, etkinleştirmeyen, saydam `NSPanel` (`.floating`, tüm masaüstlerinde); tıklama Hub'ı öne getirmez. Ekranın altında yürür, `CGWindowListCopyWindowInfo` ile okunan normal pencerelerin üst kenarına zıplar (izin gerekmez); üstündeki pencere kayar ya da kapanırsa düşer (0,5 sn'de bir bakılır). Hub olaylarına bağlı: biten görev ve odak besler (doygunluk saatte 4 düşer, `petFullness`/`petFedAt`), odakta laptopla oturur, şarkı başlayınca 8 sn dans eder, web bildiriminde ünlem, Mac 5 dk boştaysa uyur. Sürekli animasyon kuralı gereği 60 Hz zamanlayıcı yalnızca hareket sırasında çalışır; dururken yalnızca birkaç saniyede bir göz kırpar. Konuşma balonu ayrı, tıklanmayan bir panel. Figürler `Resources/Pets/<Ad>.png` içinde 4×2 poz sayfası (ChatGPT ile çizildi, saydam): idle, blink, walk1, walk2 / surprised, happy, sleep, work. Her poz çizimine kırpılır, hepsi aynı ölçekle aynı zemine oturtulur; `build-app.sh` klasörü pakete kopyalar.

## Dağıtım (Homebrew)
- Repo: `busune-studio/unipane` (public, e-postası temizlenmiş geçmiş). Eski `busune-studio/hub-mac` private kaldı, açılmadı: eski commit'lerde iş e-postası var. Yerel `backup/pre-email-rewrite` dalı da eski geçmiş; push edilmez. Yerel klasör hâlâ `hub-mac`; `old-private` remote'u eski repo.
- Kurulum: `brew install --cask busune-studio/tap/unipane`; tarif `packaging/unipane.rb`, tap reposu `busune-studio/homebrew-tap` (`Casks/unipane.rb`). Güncelleme `brew upgrade`.
- Ad "Unipane": "Hub" çok yaygın (Homebrew'da GitHub'ın `hub` aracı, Unity/Logitech G Hub…). Görünen ad, paket ve brew adı Unipane; **bundle id `studio.busune.hub` ve veri klasörü `Application Support/Hub` bilerek değişmedi** (ayarlar, girişler, izinler, keychain kaybolmasın diye).
- Sürüm: `scripts/release.sh <sürüm>` Info.plist sürümünü yazar, `HUB_RELEASE=1` ile Intel + Apple silicon (universal) derler, **ad-hoc imzalar** (Apple Development sertifikası kişisel e-postayı imzaya koyduğu için dağıtıma girmez), `dist/Unipane-<sürüm>.zip` ve tap'teki cask'i üretir. Zip GitHub Release'e yüklenir.
- Developer ID / notarizasyon yok (ücretli üyelik istenmedi). Cask `postflight_steps` ile `xattr -dr com.apple.quarantine` çalıştırıp ilk açılış engelini kaldırır; ad-hoc imza yüzünden Erişilebilirlik izni güncellemeden sonra yeniden istenebilir.
- **Gizlilik:** Repo herkese açık. Commit e-postası GitHub noreply adresi; iş e-postası hiçbir yerde görünmemeli. Kodda, belgede, ekran görüntüsünde şirket adresi, sunucu, kullanıcı verisi olmaz.
- Belgeler: `README.md` (özet), `docs/GUIDE.md` (tüm özellikler), `docs/images/`. Ekran görüntüleri ayrı bir demo profille çekilir: uygulama kopyası farklı bundle id ile (`studio.busune.hub.demo`) imzalanınca ayarları, WebKit verisi ve veri klasörü (`Application Support/<bundle id>`) ayrılır; içine yalnızca herkese açık siteler konur. Konum (harita, YouTube ülke kodu), kişi adları/yüzleri, yüklü uygulama listesi ve pencere başlığındaki ad görüntüye girmez. ⌥Tab demoda çekilmez (gerçek uygulamanın paneli açılır).

## Bilinen sınırlar ve sıradaki fikirler
- Birden çok penceresi olan uygulamada yalnızca ana pencere hizalanır.
- Hub dışına ⌘Tab ile geçince otomatik PiP yok (yalnızca Hub içi sekme geçişi).
- Rozetler: web servislerinde başlığın başındaki sayı ("(3) WhatsApp"); sayıyı başa koymayan servislerde (Gmail) rozet çıkmaz. Mac uygulamalarında Dock'taki rozet AX ile okunur.
- Uyutma yalnızca web servislerine uygulanır; "Keep always on" işaretli servisler Hub açılırken yüklenir ve hiç uyumaz. Müzik çalan veya PiP'teki sayfa uyumaz.
- Üretkenlik yol haritası (sırayla): 1) Today paneli ✓ 2) saatli görev hatırlatması ve sabah planı ✓ 3) alt çubukta pomodoro + odak modu ✓ 4) alışkanlıklar: istenmedi, yapılmayacak.
- Fikirler: Hub dışına çıkınca otomatik PiP, macOS tam ekranında native pencerelerin de gelmesi (elzem değil). Yan yana görünüm bekleyebilir. Komut paleti ve pano geçmişi istenmiyor (pano için Raycast kullanılıyor).
- Toplantı şeridi bekletiliyor: Mac Takvim'inde iş hesabı yok, yeni Outlook AppleScript desteklemiyor, Teams web servis olarak kullanılıyor. Tek aday: Outlook web → Ayarlar → Takvim → Paylaşılan takvimler → "Takvim yayımla" ICS linki (kurum kapatmış olabilir). Teams web'in içinden takvim okumak kırılgan olduğu için önerilmiyor.
