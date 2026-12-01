# MacMaxxing QA Checklist

Release oncesi manuel kontrol listesi.

## Kurulum

- `./scripts/release_check.sh` basarili.
- `dist/MacMaxxing.app` aciliyor.
- `dist/MacMaxxing.dmg` mount ediliyor.
- DMG icinde `MacMaxxing.app` ve `Applications` kisayolu var.
- Apple Developer release icin `scripts/notarize_release.sh` basarili.
- Notarization yapilmadiysa release notlarinda acikca belirtiliyor.

## Panel

- Ust kapsul gorunuyor.
- Hover ile panel aciliyor.
- Fare cikinca panel kapaniyor.
- Yenile butonu paneli kapatmiyor.
- Sleep/wake veya ekran degisimi sonrasi panel ust merkeze geri geliyor.
- Panel cam yogunlugu en dusuk ve en yuksek seviyede siyah tabani koruyor; paneli beyaz veya gri bir bloga cevirmiyor.

## Power Center

- Sarj takiliyken gelen watt gorunuyor.
- Sarj yokken bos durum korkutucu hata gibi gorunmuyor.
- Mini grafik ciziliyor.
- Power insight metni gorunuyor.
- Uygulama bazli watt degerlerinde "tahmini" oldugu anlasiliyor.

## Widgetlar

- Yeni veya güncellenen widget `docs/PRODUCT_RULES.md` kabul maddelerinin tamamından geçiyor.
- Widget yalnızca gerçekten tasarlanmış ve test edilmiş boyutları `allowedSizes` içinde bildiriyor.
- Widgetın yükleniyor, dolu, boş, izin gerekli, hata ve eski veri durumları kontrol edildi.
- Widget özel font, özel kart kabuğu, özel köşe, özel gölge veya rastgele ikon kullanmıyor.
- Uzun başlık ve değerler kırpılmadan ya da okunamaz biçimde küçülmeden gösteriliyor.
- Now Playing Music veya Spotify bilgisi okuyabiliyor.
- Safari/Chrome/Edge uzerindeki YouTube sekmesi medya olarak gorunuyor.
- Play/pause, ileri ve geri butonlari hata uretmiyor.
- File Shelf dosya surukleyip aliyor.
- File Shelf onizleme ve Finder'da goster butonlari calisiyor.
- Calendar/Reminders izin yoksa izin mesaji gosteriyor.
- Mirror kamera izni yoksa izin akisi tetikleniyor.
- System Controls ses durumunu gosteriyor.
- System Controls sessiz, ses azalt, ses artir ve ekrani uyut aksiyonlari hata uretmiyor.
- Canvas 3 satirken boyut menulerinde 4x4, canvas 2 satirken 3x3 ve 4x4 gorunmuyor.
- Canvas kapasitesini asan gecersiz bir boyut widgeti kapatmiyor.

## Katmanli Pencereler

- Dashboard notr komur/siyah, Widget Kutuphanesi koyu lacivert gorunuyor.
- Widget Kutuphanesi uzerinden Topluluk acilinca Topluluk koyu mor/indigo tonuyla iki alt katmandan kolayca ayriliyor.
- Metin ve kontrollerin kontrasti uc yuzeyde de rahat okunuyor.
- Yeni ana pencere veya ust katman ortak `AppSurfaceRole` ve `appSurfaceBackground` sistemini kullaniyor.
- Widget detay penceresi dashboard sinirinin disina suruklenebiliyor ve dashboard tarafindan kirpilmiyor.
- Detay penceresi opaklik ayari yalnizca cam zemini degistiriyor; yazi ve kontroller solmuyor.

## Ayarlar

- Ayarlar penceresi modern SwiftUI form olarak aciliyor.
- Ayarlar penceresinde ayrı macOS başlık barı ve trafik ışığı düğmeleri görünmüyor.
- Tema secimi korunuyor.
- Yenileme suresi korunuyor.
- Ust handle gorunurlugu korunuyor.
- Widget checkbox'lari panelde etkili oluyor.
- Mac acilinca baslat secenegi hata durumunda kullaniciya basit mesaj gosteriyor.
- Kapsul bilgisi, hover gecikmesi ve panel genisligi ayarlari davranisa yansiyor.

## Scroll Tutarliligi

- Dashboard, Widget Kutuphanesi, Topluluk ve Ayarlar icindeki scroll cubuklari ayni ince koyu tema stilini kullaniyor.
- Scroll cubuklari icerigin yaninda kalin, acik renkli bir serit olusturmuyor.
- Scroll cubuklari kullanilmadiginda otomatik gizleniyor ve kaydirilacak icerik yoksa cizilmiyor.
- Yeni bir `ScrollView` ortak `appScrollStyle()` stili olmadan eklenmiyor.

## Onboarding

- Ilk acilista onboarding gorunuyor.
- Onboarding penceresi ekrana sigiyor, kenarindan boyutlanabiliyor; kucultulunce icerik kayiyor ve alt dugmeler yerinde kaliyor.
- Basla butonu kapatiyor ve tekrar acilista otomatik gelmiyor.
- Izin butonlari uygulamayi kilitlemiyor.

## Endustri Standardi

- Degisiklikler `docs/ENGINEERING_STANDARDS.md` ile karsilastirildi.
- Duzeltilemeyen riskler release notlarina yazildi.
- Yeni dis bagimlilik veya Apple hesabi gereksinimi dokumante edildi.
- Release notlari `docs/RELEASE_NOTES_TEMPLATE.md` formatinda hazirlandi.
- Panel acilis/kapanis animasyonlari hizli ve rahatsiz etmeyecek sekilde kontrol edildi.
