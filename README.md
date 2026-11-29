# Hub

İş günü boyunca kullanılan az sayıdaki uygulamayı tek pencerede toplayan kişisel macOS uygulaması. Web servisleri (YouTube, Netflix, Gmail…) Hub'ın içinde WebKit ile açılır; Claude, ChatGPT, Teams gibi native uygulamaların penceresi Hub'ın içerik alanına yerleştirilir.

## Özellikler
- Kenar çubuğundan veya ⌘1…9 ile anında geçiş
- Hazır web servisleri kataloğu, Mac uygulaması seçici, özel adres
- Tüm web uygulamaları tek oturum: bir kez Google'a gir, hepsinde açık
- Video oynarken sekme değiştirince otomatik resim içinde resim (YouTube, Netflix); elle ⌃⌘P
- Altta Spotify / Apple Music çubuğu
- Aynı masaüstünde ekranı doldurma (⌃⌘F)
- Ayarlar (⌘,): görünüm, girişte açılma, otomatik PiP, pencere kenar boşluğu, uygulama listesi, müzik kaynağı

## Gereksinimler
- macOS 15 veya üstü
- Command Line Tools (Swift 6) yeterli: `xcode-select --install`. Xcode da olur.

## Derleme
```bash
./scripts/build-app.sh
open build/Hub.app
```

İlk açılışta:
- Native uygulamalar için **Sistem Ayarları → Gizlilik ve Güvenlik → Erişilebilirlik** (macOS 27'de "Device Control and Data Access") altında Hub'a izin ver.
- Müzik çubuğu için macOS'un Spotify/Music otomasyon iznini onayla.

## İmzalama
İzinlerin ve keychain erişiminin derlemeler arasında kalıcı olması için Hub, keychain'de bir **Apple Development** sertifikası varsa onunla imzalanır (ücretsiz Apple ID yeterli; Xcode → Settings → Accounts → Manage Certificates). Sertifika yoksa ad-hoc imzalanır ve her derlemeden sonra izinler yeniden sorulur.

Başka bir Mac'e geçerken sertifikayı Keychain Access'ten özel anahtarıyla birlikte `.p12` olarak dışa aktarıp orada içe aktarmak yeterli. Apple WWDR G3 ara sertifikası da gerekir: <https://www.apple.com/certificateauthority/AppleWWDRCAG3.cer>.
