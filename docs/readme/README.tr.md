<div align="center">

<img src="../../Resources/MacMaxxingIcon.png" width="112" alt="MacMaxxing uygulama simgesi" />

# MacMaxxing

**Mac’in. En iyi hâliyle.**

Çentikte yaşayan yerel bir kontrol merkezi. Widgetlar, raflar, pano geçmişi,<br />
AI kullanımı, güç ve sistem sağlığı — ekranının üst kenarında, bir bakış uzağında.

[![Sürüm](https://img.shields.io/badge/s%C3%BCr%C3%BCm-2.0.3-2ea44f?style=flat-square&labelColor=0d1117)](https://github.com/aliozzkkan/homebrew-tap/releases/tag/v2.0.3)
[![macOS](https://img.shields.io/badge/macOS-14%2B-1f2937?style=flat-square&logo=apple&logoColor=white&labelColor=0d1117)](#uyumluluk)
[![Apple Silicon](https://img.shields.io/badge/Apple_Silicon-native-1f2937?style=flat-square&logo=apple&logoColor=white&labelColor=0d1117)](#uyumluluk)
[![Swift](https://img.shields.io/badge/Swift-6-F05138?style=flat-square&logo=swift&logoColor=white&labelColor=0d1117)](../../Package.swift)
[![Lisans: GPLv3](https://img.shields.io/badge/lisans-GPLv3-1f2937?style=flat-square&labelColor=0d1117)](../../LICENSE)

**[Mac için indir](https://github.com/aliozzkkan/homebrew-tap/releases/tag/v2.0.3)** &nbsp;·&nbsp; **[Web sitesi](https://macmaxxing.appnor.io/)** &nbsp;·&nbsp; **[Belgeler](#belgeler)**

[English](../../README.md) · **Türkçe** · [Deutsch](README.de.md) · [Français](README.fr.md) · [Español](README.es.md)

<br />

<img src="images/2.0/01-island-home.png" width="860" alt="Liquid Glass görünümüyle MacMaxxing 2.0 çentik adası: Güç Merkezi, Uyanık Tut ve Sistem Sağlığı widgetları" />

<sub>En üstteki görsel, MacMaxxing 2.0’ın gerçek bir Mac’te temiz bir profille yakalanmış hâlidir; değerler canlı sistem ölçümleridir. Aşağıdaki özellik görselleri 1.1.x arayüzünü, uydurma örnek verilerle oluşturulmuş yerel SwiftUI görüntüleri olarak gösterir. Arayüz İngilizcedir.</sub>

</div>

<br />

Çentikli MacBook’ta MacMaxxing, çentiğin çevresini araçların için kompakt bir yuvaya dönüştürür. Çentiksiz ekranda üst orta kapsül olarak görünür. İstediğin widgetları seç, kendi düzenini kur, ayrıntıları yalnızca ihtiyaç duyduğunda aç. Swift, SwiftUI ve AppKit ile geliştirildi.

## Kurulum

**Homebrew**

```bash
brew install --cask aliozzkkan/tap/macmaxxing
```

**DMG** — [son sürümü](https://github.com/aliozzkkan/homebrew-tap/releases/tag/v2.0.3) indir, aç ve **MacMaxxing.app** dosyasını **Uygulamalar** klasörüne sürükle. Sürümler Developer ID ile imzalı ve Apple noter onaylıdır; uygulama Sparkle ile kendini günceller.

> **Kararlı sürüm ve `main`:** Kararlı sürüm **2.0.3**’tür (etiket [`v2.0.3`](https://github.com/aliozzkkan/MacMaxxing/tree/v2.0.3)). `main` geliştirme dalıdır; henüz yayınlanmamış ve hepsi gerçek cihazda denenmemiş değişiklikler içerir. Yayındaki uygulamayı kaynaktan derlemek için `v2.0.3` etiketini kullanın.

<details>
<summary>Mevcut Homebrew kurulumunu güncelleme</summary>

```bash
brew update
brew upgrade --cask --greedy aliozzkkan/tap/macmaxxing
```

</details>

## Neden MacMaxxing

<table>
  <tr>
    <td width="50%" valign="top">
      <img src="images/1.1.7/02-ai-usage-center.png" width="100%" alt="AI Kullanım Merkezi" />
      <p><b>AI Kullanım Merkezi</b><br />Codex, Claude, Windsurf ve Cursor gibi sağlayıcılarda kalan kota ve sıfırlanma zamanları; hangi limitin önce yenileneceğini gösteren zaman çizgisiyle.</p>
    </td>
    <td width="50%" valign="top">
      <img src="images/1.1.7/03-media-capsule.png" width="100%" alt="Medya kapsülü, kompakt ve genişletilmiş" />
      <p><b>Medya kapsülü</b><br />Apple Music, Spotify ve desteklenen tarayıcı medyasını çentikten kontrol et — kompakt ya da sıradaki parçalarla genişletilmiş.</p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="images/1.1.7/04-clipboard-history.png" width="100%" alt="Pano Geçmişi" />
      <p><b>Pano Geçmişi</b><br />Aranabilir metin, dosya ve görsel geçmişi; sabitleme, uygulama hariç tutma ve saklama ayarlarıyla.</p>
    </td>
    <td width="50%" valign="top">
      <img src="images/1.1.7/05-secure-shelf.png" width="100%" alt="Güvenli Raf" />
      <p><b>Güvenli Raf</b><br />Dosya ve notların için bu Mac’te şifreli bir kasa. Touch ID veya Mac parolanla aç.</p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="images/1.1.7/06-file-shelf.png" width="100%" alt="Dosya Rafı" />
      <p><b>Dosya Rafı</b><br />Dosya, bağlantı ve metinleri tutamağa bırak; bir sonraki adımın hep elinin altında olsun.</p>
    </td>
    <td width="50%" valign="top">
      <img src="images/1.1.7/07-keep-awake.png" width="100%" alt="Uyanık Tut" />
      <p><b>Uyanık Tut</b><br />Belirli bir süre, bir bitiş saatine kadar ya da süresiz uyanık kal — kapak kapalı mod ve düşük pil korumasıyla.</p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="images/1.1.7/08-system-health.png" width="100%" alt="Sistem Sağlığı" />
      <p><b>Sistem Sağlığı</b><br />İşlemci, bellek, GPU, disk, ağ ve termal durum tek ortak ölçekte.</p>
    </td>
    <td width="50%" valign="top">
      <img src="images/1.1.7/09-power.png" width="100%" alt="Anlık Güç" />
      <p><b>Güç akışı</b><br />Adaptör girişi, sistem tüketimi, pil şarjı ve uygulamaların tahmini güç payı yan yana.</p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="images/1.1.7/10-internet-health.png" width="100%" alt="İnternet Sağlığı" />
      <p><b>İnternet Sağlığı</b><br />İndirme hızı, ping ve paket kaybı; istediğinde hız testiyle.</p>
    </td>
    <td width="50%" valign="top">
      <img src="images/1.1.7/11-widget-library.png" width="100%" alt="Widget Kütüphanesi" />
      <p><b>Widget Kütüphanesi</b><br />Widgetlara kategoriye göre göz at, canlı önizle ve yalnızca ihtiyacın olanı ekle.</p>
    </td>
  </tr>
</table>

**Ayrıca:** Markdown önizlemeli Hızlı Notlar, cihaz üzerinde metin ve QR okuma, teleprompter, komut merkezi (**Control + Option + Space**), uygulama bazlı ses (macOS 14.4+), Takvim ve Hatırlatıcılar, Kısa Metinler, ekran görüntüsü önizleme ve işaretleme, video/MP3 indirme, ses çıkışı seçimi, yerel sunucu inceleme, Time Machine durumu, cihaz pilleri ve Sony WH-1000XM6 kontrolleri. Bazı widgetlar izin, sağlayıcı kurulumu veya uygun donanım gerektirir.

<sub>Ekran görüntüleri, 1.1.x arayüzünün örnek verilerle oluşturulmuş yerel SwiftUI görüntüleridir; 2.0 varsayılan olarak yeni Liquid Glass görünümünü kullanır. Uygulama adları, kotalar ve değerler temsilîdir; ölçüm değildir.</sub>

## 2.0’daki yenilikler

<table>
  <tr>
    <td width="33%" valign="top"><img src="images/2.0/02-island-media.png" width="100%" alt="Oynatıcı ve uygulama başına sesle Medya sekmesi" /><p align="center"><b>Medya</b></p></td>
    <td width="33%" valign="top"><img src="images/2.0/03-island-widgets.png" width="100%" alt="Medya, Sistem Sağlığı, Odak Zamanlayıcı, Pano Geçmişi, Güç Merkezi ve Uyanık Tut ile Widgets sekmesi" /><p align="center"><b>Widget’lar</b></p></td>
    <td width="33%" valign="top"><img src="images/2.0/04-command-palette.png" width="100%" alt="Komut paleti (Control + Option + Space)" /><p align="center"><b>Komut paleti</b></p></td>
  </tr>
</table>

<sub>2.0’ın temiz profilli bir Mac’te, test arka planı üzerinde gerçek yakalamaları. Şarkı ve pano kayıtları uydurma örneklerdir; güç ve sistem değerleri canlı ölçümdür.</sub>

- **Liquid Glass görünüm, varsayılan olarak açık.** Panel çentikten yaylı bir hareketle büyür ve macOS’in camını kullanır. Çentik; Ana, Medya, Raf ve Widgetlar sekmeleri ile kişiselleştirilebilir bir Ana ekranı olan kompakt bir adaya dönüşür.
- **Çentikte canlı aktiviteler.** Çalan şarkı, şarj, Bluetooth pili, yaklaşan toplantılar, AI limitleri, indirmeler ve zamanlayıcılar çentiğin iki yanındaki küçük bir şeritte görünür; ses ve parlaklık değişimi çentikten büyüyen bir göstergeyle gösterilir.
- **Widget paketleri.** Her widget artık kütüphaneden kurduğun, onayınla güncellediğin, geri alabildiğin veya kaldırabildiğin ayrı bir pakettir. 1.x dashboard’un aynen taşınır; `.mxwidget` dosyaları sürükleyerek veya çift tıklayarak kurulur.
- **Uygulama Trafiği widget’ı.** Hangi uygulamanın ne kadar indirip yüklediğini gösterir; isteğe bağlı Network Guard uzantısıyla bir uygulamanın internetini kesebilir veya hızını sınırlayabilirsin.
- **Komut paleti yenilikleri (2.0.2).** Emoji seçici, uygulama başlatıcı, yazım hatalarını tolere eden ve sık kullandıklarını öne alan arama ile “Son kullanılanlar” listesi.
- **Önemli düzeltmeler.** Çentik Gizleme açık renkli duvar kâğıtlarında da çalışır, “Claude Code’a bağla” artık uygulamayı kilitlemez ve panel dışına tıklayınca kapanır. Uygulama içi güncellemeler 2.0.1’den itibaren yeniden çalışır; 2.0.0 kullanıyorsan 2.0.2’yi bir kez elle kur (`brew upgrade --cask macmaxxing` veya İndir düğmesi).

Tüm notlar: [docs/releases/2.0.3.md](../../docs/releases/2.0.3.md) ve [docs/releases/2.0.0.md](../../docs/releases/2.0.0.md).

## Başlarken

1. MacMaxxing’i aç ve ekranın üstündeki tutamakla dashboard’u göster.
2. **Widget Kütüphanesi**’ni açıp istediğin araçları ekle.
3. Boyut, görünüm ve içeriği değiştirmek için widgeta sağ tıkla (aynı ayarlar **Ayarlar → Widgetlar** bölümünde de var).
4. Ayrıntı görünümünü açmak için widget başlığına tıkla.
5. Komutlar için **Control + Option + Space**: ara, ↑/↓ ile seç, Enter ile çalıştır, Escape ile kapat.

## Uyumluluk

| | |
| :--- | :--- |
| **Sistem** | macOS 14.0 veya üzeri |
| **Mac** | Apple Silicon (M serisi). Intel doğrulanmadı; Homebrew paketi arm64 gerektirir. |
| **Çentik** | Zorunlu değil — çentiksiz ekranlarda üst orta kapsül kullanılır |
| **Uygulama bazlı ses** | macOS 14.4+, desteklenen ses biçimleri ve sistem sesi izni |

Sağlayıcıya veya cihaza bağlı özellikler yalnızca o kaynağın sunduğu bilgiyi gösterir. AI kotaları plana göre değişir; uygulama bazlı güç değerleri macOS’tan alınan kesin ölçümler değil, tahminlerdir.

<details>
<summary><b>İzinler ve gizlilik</b></summary>
<br />

MacMaxxing yalnızca kullandığın özellikler için yerel bilgileri okur; ağ kullanan isteğe bağlı özellikler kendi sağlayıcılarına bağlanır. “Yerel” olması, her kaydın şifreli olduğu anlamına gelmez.

| | |
| :--- | :--- |
| **Pano geçmişi** | Kopyalanan metin, dosya referansları ve görselleri okur. Geçmiş `~/Library/Application Support/MacMaxxing/history.json` içinde saklanır ve **şifrelenmez**. Kapasite, sabitleme, hariç tutma ve saklama süresi ayarlanabilir. |
| **Güvenli Raf** | Dosya, ad ve notları AES-GCM ile şifreler; Touch ID veya Mac giriş parolasıyla açılır. Dışa aktarılan kopyalar şifresizdir. Bulut eşitleme veya taşınabilir kurtarma anahtarı yoktur. |
| **Ekran görüntüleri ve OCR** | Klasör erişimi kullanır; alan yakalama Ekran Kaydı izni gerektirir. Metin ve QR tanıma Mac’inde çalışır. |
| **Takvim ve Hatırlatıcılar** | Kayıtlarını göstermek için ilgili macOS izni gerekir. |
| **Kamera ve mikrofon** | Kamera önizleme/kayıt ve ilgili teleprompter özelliklerinde kullanılır. |
| **Medya ve Bluetooth** | Apple Events desteklenen oynatıcıları ve tarayıcıları kontrol eder. Sony entegrasyonu Bluetooth ve desteklenen kulaklık gerektirir. |
| **Uygulama bazlı ses** | Sistem sesi kaydı izni gerekir. Ses oturum boyunca yönlendirilir, hiçbir zaman dosyaya kaydedilmez. |
| **AI Kullanım Merkezi** | Yerel araç oturumlarını kullanabilir; oturum anahtarını yalnızca o sağlayıcının kendi kota adresine gönderir. Kullanım sonuçları önbelleğe alınır, oturum anahtarları alınmaz. |
| **İnternet, indirme ve güncelleme** | Hız testleri ölçüm servislerinden veri indirir. Video bağlantıları kaynak siteye gider; gerektiğinde doğrulanmış yt-dlp/FFmpeg kopyaları indirilir. Sparkle yapılandırılmış güncelleme kanalını kontrol eder. |

Ayrıntılar için [PRIVACY.md](../../PRIVACY.md) ve [Güvenli Raf rehberi](../../docs/SECURE_SHELF.md).

</details>

<details>
<summary><b>Kaynak koddan derleme</b></summary>
<br />

**Gereksinimler:** macOS 14 veya üstü ve Swift 6 araçlarını içeren tam Xcode (CI Xcode 26.3 / Swift 6.2 kullanır). Xcode başka bir yerdeyse `DEVELOPER_DIR` yolunu değiştir. İlk derleme Sparkle’ı indirir.

```bash
git clone https://github.com/aliozzkkan/MacMaxxing.git
cd MacMaxxing
export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
swift build                      # tüm modülleri derle
swift test                       # test takımını çalıştır
./scripts/build_debug_app.sh     # dist/MacMaxxing.app (debug) paketini oluştur ve imzala
open dist/MacMaxxing.app
```

`scripts/build_debug_app.sh` bir debug paketi derler, Sparkle’ı ve MediaRemote adaptörünü gömer ve `scripts/select_signing_identity.sh` ile seçilen kimlikle imzalar. `scripts/relaunch_debug_app.sh` çalışan debug kopyasını temiz biçimde kapatır, aynı betikle yeniden derler ve uygulamayı tekrar başlatır.

**Kendinden imzalı veya ad-hoc derlemenin sınırları.** Yerel derleme için ücretli Developer ID sertifikası gerekmez; ancak Apple’ın verdiği provisioning profillerine dayanan özellikler kısıtlıdır:

- **Network Guard** (Uygulama Trafiği’nin internet kesme ve hız sınırı için kullandığı sistem uzantısı) yalnızca geçerli Developer ID profilleri varsa gömülür. Aksi halde derleme bunu bildirir ve Uygulama Trafiği yalnızca izleme modunda çalışır. Bkz. [docs/NETWORK_GUARD.md](../../docs/NETWORK_GUARD.md).
- **Güvenli Raf** kasa anahtarını imzalı bir anahtarlık erişim grubunda tutar. Uygun bir imza kimliği ve Mac provisioning profili yoksa kasa kullanılamaz (debug betiği yine de çalışan bir uygulama üretir). Bkz. [docs/SECURE_SHELF.md](../../docs/SECURE_SHELF.md).

**Özel macOS API’leri.** Bazı medya ve kilit ekranı özellikleri özel framework’ler kullanır: çalan içerik bilgisi, depoyla gelen [mediaremote-adapter](../../Vendor/mediaremote-adapter/README.md) üzerinden MediaRemote ile alınır; isteğe bağlı kilit ekranı oynatıcısı SkyLight kullanır. Bunlar herkese açık API değildir (kilit ekranı oynatıcısı varsayılan olarak kapalıdır) ve bir macOS güncellemesiyle bozulabilir.

Paketleme ve sürüm kontrolleri:

```bash
python3 -m unittest discover -s scripts/tests
python3 scripts/extract_localizations.py --check
python3 scripts/check_localization_coverage.py
python3 scripts/check_localizations.py --strict
./scripts/build_app.sh
./scripts/build_dmg.sh
./scripts/release_check.sh
```

`release_check.sh` testleri ve çeviri kontrollerini çalıştırır, uygulamayı ve DMG’yi derler, paketlemeyi ve imzaları doğrular. Tek başına noter onayı yapmaz; izinler ve gerçek donanım davranışı için elle kabul gerekir.

</details>

<details>
<summary><b>Projenin yapısı</b></summary>
<br />

| Modül | Görevi |
| :--- | :--- |
| **MacMaxxingApp** | Uygulama kabuğu, pencereler, dashboard ve platform servisleri |
| **MacMaxxingCore** | Ayarlar, modeller, yerleşim, katalog, çeviri ve paket doğrulama |
| **MacMaxxingWidgetFoundation** | Ortak kart yüzeyleri, yazı stilleri ve etkileşim kuralları |
| **MacMaxxingWidgets + özellik modülleri** | Güç, medya, geçmiş, sistem, resmî, komut ve uyarlanabilir veri widgetları |
| **SonyHeadphonesKit** | Desteklenen Sony kulaklıklar için Bluetooth/protokol entegrasyonu |

İsteğe bağlı `.mxwidget` paketleri kimlik, boyut, kaynak ve yetkilerini bildirir. Uygulama bu tanımı doğrular ve görünümü kendisi üretir — paket tanımı hiçbir zaman rastgele Swift veya dinamik kod çalıştırmaz. [Widget SDK](../../docs/WIDGET_SDK.md), [ürün kuralları](../../docs/PRODUCT_RULES.md) ve [widget tasarım standardı](../../docs/WIDGET_DESIGN_STANDARD.md) belgelerine bak.

```text
Sources/     Swift modules
Tests/       Core, widget, app and Sony tests
Resources/   App metadata, icons and permissions
scripts/     Build, package, signing and QA helpers
docs/        Product, SDK, localization and QA guides
```

</details>

<details>
<summary><b>Sorun giderme ve destek</b></summary>
<br />

- **Widget boş mu?** **Ayarlar → İzinler**, sağlayıcı kurulumu ve donanım uyumunu kontrol et.
- **Kısayol çalışmıyor mu?** **Control + Option + Space** başka bir uygulamada kullanılıyor olabilir; komutları menüden aç.
- **Hata mı bildiriyorsun?** Uygulama ve macOS sürümünü, Mac modelini, ekran/çentik düzenini, tekrar adımlarını ve kişisel içeriği çıkarılmış bir ekran görüntüsünü ekle.

[Hata bildir](https://github.com/aliozzkkan/MacMaxxing/issues/new?template=bug_report.md) · [Özellik öner](https://github.com/aliozzkkan/MacMaxxing/issues/new?template=feature_request.md) · [Güvenlik politikası](../../SECURITY.md)

Issue içinde asla parola, oturum anahtarı, özel pano geçmişi veya hassas dosya paylaşma. Güvenlik sorunlarını [SECURITY.md](../../SECURITY.md) içindeki özel bildirim yoluyla ilet.

</details>

## Katkıda bulunma

Kullanıcı açısından sorunu anlatan odaklı bir issue veya pull request aç. Uygulamaya yapılan katkılar projenin lisansı olan GPLv3 altında kabul edilir; `Catalog/` altındaki widget paketleri MIT lisanslıdır ([Catalog/LICENSE](../../Catalog/LICENSE)). Değişiklikleri küçük tut, davranış değişikliklerine regresyon testi ekle ve widget görünümüne dokunduğunda desteklenen tüm boyutları (2×3 ve 2×4 dahil) render et. PR açmadan önce ilgili testleri ve çeviri kontrollerini çalıştır.

[CONTRIBUTING.md](../../CONTRIBUTING.md), [mühendislik kuralları](../../docs/ENGINEERING_STANDARDS.md), [QA listesi](../../docs/QA_CHECKLIST.md) ve [PR şablonu](../../.github/PULL_REQUEST_TEMPLATE.md) belgelerine bak.

## Belgeler

[Sürüm notları](../../docs/releases/2.0.3.md) · [Gizlilik](../../PRIVACY.md) · [Güvenli Raf](../../docs/SECURE_SHELF.md) · [Widget SDK](../../docs/WIDGET_SDK.md) · [Üretkenlik araçları](../../docs/PRODUCTIVITY_TOOLS.md) · [Yerelleştirme](../../docs/LOCALIZATION.md) · [Yol haritası](../../ROADMAP.md)

## Lisans

MacMaxxing, [GNU Genel Kamu Lisansı v3.0](../../LICENSE) (GPL-3.0-only) altında lisanslanmıştır. Kullanabilir, inceleyebilir, paylaşabilir ve değiştirebilirsin; değiştirilmiş sürümleri dağıtırsan bunlar da kaynak kodlarıyla birlikte GPLv3 altında yayımlanmalıdır. Üçüncü taraf bileşenler kendi koşullarını korur; Sparkle, MediaRemote Adapter, OpenUsage entegrasyonu ve isteğe bağlı yt-dlp/FFmpeg araçları [THIRD_PARTY_NOTICES.md](../../THIRD_PARTY_NOTICES.md) içinde listelenir. Katalogdaki widget paketleri MIT lisanslıdır; böylece widget yazarları özgürce seçebilir. Ürün adları ve sağlayıcı logoları sahiplerine aittir; herhangi bir ortaklık iddiası yoktur.

<br />

<div align="center">

<img src="../../Resources/MacMaxxingIcon.png" width="40" alt="" />

<sub>Mac’te daha iyi bir güne dönüşen küçük işler için.<br /><a href="https://macmaxxing.appnor.io/">macmaxxing.appnor.io</a></sub>

</div>
