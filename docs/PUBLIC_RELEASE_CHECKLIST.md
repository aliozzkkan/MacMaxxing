# Açık kaynak yayın kontrolü

Bu belge kaynak kodun herkese açılmasını, imzalı uygulama dağıtımından ayrı izler. Belgelerin bulunması tek başına yayın onayı değildir.

## 30 Kasım 2026 — 2.0.2 sonrası kaynak, GPLv3

### Hazır olanlar

- [x] Lisans GPLv3 (`GPL-3.0-only`) olarak değiştirildi; `LICENSE` resmî metindir. Tek telif sahibi olduğu için değişiklik için başka izin gerekmedi. Gerekçe ve kapsam `LICENSE_GUIDE.md` içinde.
- [x] Üçüncü taraf bileşenlerin (Sparkle, MediaRemote Adapter, OnlySwitch, FastBar, Textream, OpenUsage) lisansları GPLv3 ile uyumlu; bildirimleri `THIRD_PARTY_NOTICES.md` ve `docs/licenses/` altında.
- [x] Widget kataloğu (`Catalog/`) MIT olarak kalır. Gömülü resmî widget'ların kaynağı olduğu için uygulama deposuyla birlikte dışa aktarılır; ayrıca kendi deposunda yayımlanır.
- [x] Geçmişsiz kopya (2.470 dosya) sıfırdan derlendi ve tüm testleri kopyanın içinde çalıştı. GitHub CI şablonu macos-26 üzerinde Xcode 27 seçer.
- [x] README (5 dil) 2.0.2'ye, GPLv3'e ve kaynaktan derleme notlarına göre güncellendi; dışa aktarma betiği bütün README bağlantılarını doğruluyor.
- [x] Katkı rehberi katkıların GPLv3 altında alındığını söylüyor.
- [x] 24 Kasım 2026 kapsamlı taramasındaki bulgular düzeltildi (rapor: çalışma alanında `reports/`). Ayrıntı aşağıda.
- [x] Kişisel dosya yolları dışa aktarılan belgelerden çıkarıldı; hosting sunucu bilgisi içeren `scripts/release_local.sh` dışa aktarılmaz.
- [x] Eski (1.1.7) tanıtım paketi `docs/launch/` dışa aktarılmaz.
- [x] Dışa aktarılan kopyadaki bütün görseller elle incelendi: uygulama simgesi ve 11 README görseli; hepsi uydurma örnek veri içeriyor.
- [x] Git geçmişinin tamamında (432 commit) gerçek bir anahtar, parola veya belirteç bulunmadı.

### Yayından önce yapılacaklar (sahibi)

- [ ] `fix/audit-2026-11-24` dalını `feature/liquid-glass` ve `main` ile birleştir. Ana çalışma klasöründe commit edilmemiş ajan anlatımı işi var; `AgentDetailCard.swift` ve `LiveActivityTests.swift` dosyalarında çakışma beklenir.
- [x] Özel geliştirme deposu (geçmişinde özel görüntüler var) açılmadı ve `MacMaxxing-Private` olarak yeniden adlandırıldı. Genel depo `aliozzkkan/MacMaxxing`, `scripts/export_public_source.py` ile çıkarılan geçmişsiz kopyadan başlatıldı (30 Kasım 2026).
- [ ] Eski görüntülerde görülen parola benzeri pano öğesi gerçek bir parolaysa değiştir (yalnızca eski geçmişte; dışa aktarılan kopyada yok).
- [x] Genel depoda **Security → Private vulnerability reporting** açık; `SECURITY.md` buna dayanıyor.
- [ ] Genel depoda CI'ın yeşil olduğunu ve bir fork'tan açılan PR'ın çalıştığını doğrula.
- [x] Sitedeki GitHub bağlantısı genel depoyu (`aliozzkkan/MacMaxxing`) gösteriyor.
- [ ] Mac App Store dağıtımı planlanıyorsa katkı almaya başlamadan önce katkıcı lisans sözleşmesine (CLA) karar ver (`LICENSE_GUIDE.md`).

## Widget kataloğu

Adımların ayrıntısı `Catalog/PUBLISHING.md` içindedir; hiçbiri sahibinin onayı olmadan çalıştırılmaz.

- [x] `aliozzkkan/macmaxxing-widgets` deposu oluşturuldu (herkese açık).
- [ ] GitHub Pages etkin değil: uygulamanın kullandığı `https://aliozzkkan.github.io/macmaxxing-widgets/` adresi 30 Kasım 2026'da 404 dönüyor. Pages kaynağını `gh-pages` yap ve ilk `publish` çalışmasını tamamla.
- [ ] `CATALOG_SIGNING_KEY` yalnızca depo secret'ı; özel anahtar parola yöneticisinde yedekli, git'te yok.
- [ ] `CatalogTrust.publicKeys` içindeki açık anahtar canlı indeksin `keyID` değeriyle eşleşiyor; `mxwidget verify` canlı indeksi doğruladı.
- [ ] Topluluk paketleri otomatik denetimden sonra insan incelemesi olmadan imzalanıyor. Katalog açılmadan önce bir inceleme adımı veya bekleme süresi değerlendir.

## Hazır uygulama / DMG dağıtımından önce

- [ ] Developer ID imzası, hardened runtime, noter onayı ve temiz Mac kurulumu.
- [ ] Ağ Denetimi uzantısının pakette olduğunu doğrula (`scripts/release_local.sh` yoksa uyarır).
- [ ] Lisans dosyalarının (`LICENSE` = GPLv3, `THIRD_PARTY_NOTICES.md`) son uygulama paketinde bulunduğunu doğrula.
- [ ] Sparkle imzası ve gerçek güncelleme akışı.
- [ ] Desteklenen macOS sürümleri gerçek cihazda; Intel desteği doğrulanmış olarak sunulmaz.

Katkı veya güvenlik belgesinde gerçekçi olmayan yanıt süresi ve destek taahhüdü verilmez.
