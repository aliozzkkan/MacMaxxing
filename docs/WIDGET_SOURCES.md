# İlk Resmi Widgetların Veri Kaynakları

Bu belge ilk indirilebilir widgetların hangi yerel kaynaklardan veri okuduğunu ve kullanılan
açık kaynak altyapılarını kaydeder.

## Sistem Sağlığı

- Yerel kaynaklar: macOS `top`, `ioreg`, disk kapasitesi ve `ProcessInfo`
- Gösterilen veriler: CPU, bellek, GPU, disk, anlık ağ trafiği, termal durum ve çalışma süresi
- Ürün ve görünüm referansı: https://github.com/exelban/stats

Okuyucu MacMaxxing için bağımsız yazılmıştır; Stats kodu kopyalanmamıştır. Veriler dışarı
gönderilmez ve her ölçüm ayrı ayrı widget ayarlarından kapatılabilir.

## Pano Geçmişi

- Kaynak: macOS genel panosu (`NSPasteboard`)
- UX ve gizlilik referansı: https://github.com/p0deje/Maccy
- Ayarlar: metin/dosya/görsel yakalama, gizli ve parola yöneticisi kopyalarını yok sayma,
  arama görünürlüğü ve kayıt sınırı

MacMaxxing pano okuyucusu kendi uygulaması içinde çalışır; Maccy kodu kopyalanmamıştır.

## AI Kullanım Merkezi

- Kaynaklar: Codex, Claude Code, Cursor, Windsurf, GitHub Copilot ve Gemini CLI'ın bilgisayarda
  bulunan mevcut oturum dosyaları, yerel durum veritabanları veya macOS Anahtar Zinciri
- Kullanım verisi: MacMaxxing tarafından doğrudan sağlayıcıların kullanım uç noktalarından okunur
- Bakımı yapılan fork: https://github.com/aliozzkkan/openusage
- Ana kaynak: https://github.com/robinebers/openusage
- Lisans: MIT; tam bildirim `THIRD_PARTY_NOTICES.md` dosyasındadır

AI widget'ının kimlik bilgisi çözümleme, sağlayıcı eşleme ve son-geçerli-veri önbelleği OpenUsage'ın
MIT lisanslı mimarisinden MacMaxxing'e uyarlanmıştır. Ayrı bir OpenUsage uygulamasının kurulu veya
çalışıyor olması gerekmez. MacMaxxing kimlik bilgilerini kendi önbelleğine yazmaz ve başka bir
servise göndermez; yalnızca ait oldukları AI sağlayıcısının kullanım servisine iletir. Windsurf
kotaları ağ isteği yapılmadan yerel durum veritabanından okunur. Desteklenen bir oturum
bulunmazsa widget sahte değer üretmez ve giriş yönlendirmesi gösterir.

## Sonraki Toplantı

- Kaynak: macOS EventKit
- Bağlantı alanları: etkinlik URL'si, konum ve notlar
- Tanınan ilk servisler: Google Meet, Zoom, Microsoft Teams, Webex ve Discord
- UX ve servis kapsamı referansı: https://github.com/leits/MeetingBar

MacMaxxing kendi küçük URL algılayıcısını kullanır; MeetingBar kodu kopyalanmamıştır.

## Cihaz Pilleri

- Kaynak: `/usr/sbin/system_profiler SPBluetoothDataType -json`
- Referans: https://github.com/darrylmorley/whatbattery

WhatBattery ayrıca IOKit ve CoreBluetooth kullanır. İlk MacMaxxing sürümü daha düşük riskli
ve bağımlılıksız `system_profiler` yoluyla başlar. Veri yayımlamayan cihaz için pil tahmini yapılmaz.

## GitHub Merkezi

- Kaynak: kullanıcının mevcut `gh` CLI oturumu
- Komut: GitHub Notifications API
- Şifre veya token MacMaxxing tarafından okunmaz ve saklanmaz.

## İnternet Sağlığı

- Kaynak: macOS `ping`
- Test hedefi: Cloudflare `1.1.1.1`
- Gösterilen ilk ölçümler: ortalama gecikme ve paket kaybı

## Time Machine Sağlığı

- Kaynaklar: `/usr/bin/tmutil latestbackup` ve `/usr/bin/tmutil status`
- Yalnızca okuma işlemleri yapılır; widget kullanıcı onayı olmadan yedekleme başlatmaz veya silmez.

## Yerel Sunucular

- Kaynak: `/usr/sbin/lsof -nP -iTCP -sTCP:LISTEN -Fpcn`
- Gösterilen veriler: bağlantı bekleyen TCP portu, işlemin adı, PID ve portun yalnızca bu Mac'e
  mi yoksa tüm ağ arayüzlerine mi açık olduğu
- Aynı işlemin IPv4 ve IPv6 üzerinde açtığı aynı port tek satırda birleştirilir.
- Okuma işlemi yereldir; port veya işlem bilgileri dışarı gönderilmez.
- Widget hiçbir işlemi kendiliğinden durdurmaz ve ağ ayarını değiştirmez.
