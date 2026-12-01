# MacMaxxing Roadmap

MacMaxxing küçük bir watt göstergesinden başlayıp açık kaynak bir Mac kontrol merkezine dönüşüyor.

## v0.2 - Modern Power Center

Durum: Tamamlandı.

- Modern panel sunumu
- Gelen watt, harcanan watt, batarya ve adaptör bilgisi
- Uygulama bazlı tahmini watt listesi
- Power insight ve mini grafik
- Gizlilik ve açık kaynak başlangıç dokümanları

## v0.3 - Dynamic Island / Top Bar

Durum: Tamamlandı.

- Çentikli ekranlarda notch odaklı yerleşim
- Çentiksiz ekranlarda üst orta kapsül
- Hover ile aç/kapat
- Ekran değişimi ve wake sonrası yeniden konumlanma
- Kapsül bilgisi, hover gecikmesi ve panel genişliği ayarları

## v0.4 - Media ve Calendar

Durum: Genişletildi.

- Music ve Spotify bilgisi
- Music ve Spotify play/pause, ileri, geri kontrolleri
- Safari, Chrome ve Edge üzerinde YouTube tab okuma
- Browser medya için temel klavye kontrol fallback'i
- Takvim etkinlikleri ve izin akışı

## v0.5 - File Shelf

Durum: Tamamlandı.

- Dosya ve klasör sürükle-bırak rafı
- Quick Look önizleme
- Finder'da gösterme
- Raf temizleme

## v0.6 - Mirror ve Reminders

Durum: Tamamlandı.

- Kamera aynası
- Kamera izin durumu
- Bugünkü hatırlatıcılar
- Hatırlatıcı izin akışı

## v0.7 - Settings ve Kişiselleştirme

Durum: Genişletildi.

- Modern SwiftUI settings penceresi
- Tema, yenileme, login item, kapsül ve panel ayarları
- Widget görünürlüğü
- Katalog tabanlı widget mimarisi
- Release ve kalite bilgisi bölümü

## v0.8 - System Controls

Durum: İlk sürüm tamamlandı.

- Ses seviyesi okuma
- Sessize alma
- Ses azaltma/artırma
- Ekranı uyutma
- Panel içinde System Controls widget'ı

## v1.0 - İlk Stabil Açık Kaynak Sürüm

Durum: Hazırlık seviyesi yüksek, public release öncesi gerçek cihaz QA gerekir.

- Test ve paketleme otomasyonu
- GitHub Actions
- DMG üretimi
- Developer ID ve notarization script hazırlığı
- Katkı rehberi
- Release notes şablonu

### Uygulama Hazır Olduğunda: Homebrew Dağıtımı

Durum: Uygulama ve public release hazır olana kadar beklemede.

- Uygulamayı gerçek Developer ID sertifikasıyla imzalama
- Uygulamayı ve DMG'yi Apple notarization kontrolünden geçirme
- Kalıcı bundle identifier kullanma (`com.local.MacMaxxing` yerine örneğin `com.aliozzkkan.macmaxxing`)
- GitHub Actions tag tetikleyicisini düzeltme ve `v1.0.0` benzeri tag ile GitHub Release oluşturma
- CI ortamına imzalama sertifikasını güvenli biçimde ekleme
- `aliozzkkan/homebrew-tap` deposunu oluşturma
- DMG sürümü, indirme adresi ve SHA-256 değerini içeren `macmaxxing` Cask dosyasını ekleme
- `brew install --cask aliozzkkan/tap/macmaxxing` kurulumunu temiz bir Mac ortamında doğrulama
- Yeni sürümlerde Cask sürümü ve SHA-256 değerini otomatik güncelleme
- Uygulama yeterince yaygınlaştığında resmi `homebrew/cask` başvurusunu değerlendirme

## Sıradaki Adaylar

- İndirilebilir `.mxwidget` paketleri ve topluluk kataloğu
- Dinamik widget kimliklerini canvas yerleşimine bağlama
- AI Kullanım Merkezi sağlayıcısı
- Sonraki Toplantı, cihaz pilleri, Time Machine, GitHub ve internet sağlığı sağlayıcıları
- Global klavye kısayolu
- Widget sıralama
- Daha gelişmiş izin merkezi
- File Shelf thumbnail ve dışarı sürükleme
- README demo görseli/video
- Uzun süreli CPU/RAM gözlem testi
