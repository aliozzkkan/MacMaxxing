# MacMaxxing Release Notes Template

## Sürüm

`vX.Y.Z`

## Öne Çıkanlar

- Kullanıcıya görünen ana değişiklikleri yaz.
- Yeni widget, medya, sistem kontrolü veya ayar davranışı varsa açıkça belirt.

## Değişiklikler

### Power Center

- Güç ve watt tarafındaki değişiklikler.

### Media

- Music, Spotify, Safari, Chrome, Edge veya YouTube davranışları.

### Widgets

- Eklenen, kaldırılan veya yeniden düzenlenen widgetlar.

### Settings

- Ayar penceresi ve kullanıcı tercihleri.

### Release

- Paketleme, imza, notarization veya CI değişiklikleri.

## QA Durumu

- `swift test --package-path .`: geçti / geçmedi
- `./scripts/release_check.sh`: geçti / geçmedi
- `.app` açılış smoke testi: geçti / geçmedi
- DMG mount testi: geçti / geçmedi
- Gerçek cihaz QA: yapılan Mac modellerini yaz

## Notarization

- Developer ID ile imzalandı: evet / hayır
- DMG notarized: evet / hayır
- Stapler validate geçti: evet / hayır

## Bilinen Sorunlar

- Kalan riskleri açık yaz.
- Uygulama bazlı watt değerlerinin tahmini olduğunu tekrar belirt.
- Browser medya kontrollerinin aktif tab ve macOS izinlerine bağlı olduğunu belirt.

## Geri Alma Notu

- Sorun çıkarsa önceki stabil sürüm veya commit hash'i.
