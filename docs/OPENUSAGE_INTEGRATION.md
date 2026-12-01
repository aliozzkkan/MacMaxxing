# OpenUsage widget entegrasyonu

MacMaxxing'in AI Kullanım Merkezi, MIT lisanslı OpenUsage projesinin sağlayıcı yaklaşımını gömülü
olarak kullanır. Kullanıcının ayrıca OpenUsage kurmasına veya arka planda çalıştırmasına gerek yoktur.

## Depolar

- MacMaxxing: https://github.com/aliozzkkan/MacMaxxing
- Bakımı yapılan OpenUsage fork'u: https://github.com/aliozzkkan/openusage
- Ana OpenUsage deposu: https://github.com/robinebers/openusage
- İlk eşitleme revizyonu: `487cc8f19a9a28676f6924aafa48dee79ad7a7f6`

## Widget'a taşınan davranışlar

- Codex ve Claude'un mevcut yerel oturumlarını yeniden kullanma
- Anahtar Zinciri parolasını macOS'un `/usr/bin/security` aracı üzerinden okuma
- Eski Claude Code hex ve `go-keyring-base64` kimlik bilgilerini çözme
- Beş dakikalık son-geçerli-veri önbelleği
- Geçici ağ hatasında önbelleği açıkça “Eski veri” olarak gösterme
- Codex pencerelerini API sırasına güvenmek yerine gerçek sürelerine göre oturum/haftalık olarak ayırma
- Claude oturum, haftalık ve model kotasını ayrı satırlara dönüştürme

## Güncelleme yöntemi

OpenUsage sağlayıcı sözleşmeleri değiştiğinde önce `aliozzkkan/openusage` fork'u ana kaynakla
eşitlenir. Ardından yalnızca widget'ın kullandığı sağlayıcı ve kimlik bilgisi davranışları
MacMaxxing'e taşınır ve `OfficialWidgetSnapshotsTests` ile doğrulanır. OpenUsage'ın bağımsız menü
çubuğu arayüzü, güncelleyicisi ve telemetri bağımlılıkları MacMaxxing uygulamasına gömülmez.

Lisans metni `THIRD_PARTY_NOTICES.md` dosyasındadır.
