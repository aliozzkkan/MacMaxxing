# Contributing

MacMaxxing Swift Package Manager ile geliştirilen yerel bir macOS uygulamasıdır.

## Geliştirme

```bash
export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
swift test
swift build
./scripts/build_debug_app.sh
```

Gelistirme sirasinda debug betigini kullanin. Son kontrol ve dagitim paketi icin
`./scripts/build_app.sh` ile release build alin.

## Kurallar

- Her PR `docs/ENGINEERING_STANDARDS.md` kalite kapısından geçmeli.
- Yeni davranış için önce test ekle.
- Güç ve uygulama bazlı watt değerlerini kesin değer gibi göstermeden önce teknik kaynağı doğrula.
- Kullanıcı verisi gerektiren özellikler için izin açıklamasını `PRIVACY.md` içinde güncelle.
- UI küçük, hızlı ve macOS'a doğal hissettirecek şekilde kalmalı.

## Pull Request Kontrolü

```bash
./scripts/release_check.sh
```

Release hazırlığında ayrıca `Resources/MacMaxxing.icns`, `Resources/MacMaxxingIcon.png` ve `Resources/Info.plist` dosyalarının güncel olduğundan emin olun. Otomatik başlatma gibi macOS sistem entegrasyonları küçük ayar modeli değişikliği olarak değil, ayrı PR olarak ele alınmalı.

Apple Developer sertifikası olan release'lerde `scripts/notarize_release.sh` ile DMG notarization yapılmalı. Sertifika veya Apple hesabı yoksa PR'da bunun dış bağımlılık olduğu açıkça belirtilmeli.

## Katkı ve destek beklentileri

Büyük değişikliklere başlamadan önce bir issue ile yaklaşımı paylaşın. Küçük hata düzeltmeleri, belgeler ve tekrar üretilebilir hata bildirimleri de değerlidir. Proje aktif geliştirilir; yanıt süresi veya her önerinin kabul edilmesi garanti edilmez.

Katkıda bulunduğunuz kodu paylaşma hakkına sahip olmalısınız. Katkılar projenin lisansı olan GNU GPL v3 (GPL-3.0-only) altında sunulur; `Catalog/` altındaki widget paketleri MIT lisanslıdır. Başka projelerden alınan kod GPLv3 ile uyumlu bir lisansa sahip olmalı ve lisans ile telif bildirimleri korunmalıdır.

Ekran görüntülerinde ve loglarda pano içeriği, hesap bilgisi, erişim anahtarı veya kişisel dosya yolu paylaşmayın. `.qa/` yerel deneme çıktıları içindir. Tanıtım görselleri yalnızca kişisel veri kontrolünden sonra `docs/images/` altına eklenir. Güvenlik açıkları için [SECURITY.md](SECURITY.md) belgesini kullanın.

## Widget değişiklikleri

[AGENTS.md](AGENTS.md) ve [widget tasarım standardı](docs/WIDGET_DESIGN_STANDARD.md) geçerlidir. Desteklenen tüm boyutları gerçek ölçülerde kontrol edin; `2x3` ve `2x4` kapsamını koruyun. Özelleştirmeleri hem genel Widgetlar ayarlarında hem sağ tık panelinde sunun. Kod değişikliği ve ilgili kontroller tamamlandığında `scripts/relaunch_debug_app.sh` ile güncel uygulamayı açın.
