# MacMaxxing Widget Tasarım Standardı

Bu belge dashboard üzerindeki tüm widgetların ortak görsel ve davranış kurallarını tanımlar.

## Değişmez kart iskeleti

- Dış köşe yarıçapı: `WidgetSurfaceMetrics.outerCornerRadius`.
- İç boşluk `WidgetSurfaceMetrics.safeContentInset(for:)` üzerinden gelir: tek satırda
  10 pt, iki satırda 12 pt, daha büyük kartlarda 14 pt.
- Başlık satırı: `WidgetCardHeader` ile 12 pt kalın yuvarlatılmış yazı ve 12 pt ikon.
  Tek grid satırlı kartlarda `WidgetCompactHeader` kullanılır. Widget görünümleri başlık
  ölçüsü, rengi, ikon alanı veya hover davranışı tanımlamaz. Durum rozeti kullanılmaz.
- Pasif bilgi, metrik ve durum grupları ayrıca dolu ya da çerçeveli bir karta alınmaz;
  tipografi, hizalama ve boşlukla gruplanır. "Kart içinde kart" görünümü oluşturulmaz.
- Arka plan veya çerçeve yalnızca ayrı bir etkileşim hedefini, medya/grafik tuvalini,
  sürükle-bırak alanını ya da anlamı için kapsayıcı yüzey gerektiren içeriği belirtmekte
  kullanılabilir. Dekoratif amaçlı iç panel eklenmez.
- Buton ve seçim kontrollerinde mümkün olduğunda dolgu yerine ince, düşük kontrastlı
  çerçeve kullanılır. Seçili durum çerçeve ve metin/ikon rengiyle anlatılır; güçlü dolgu
  yalnızca birincil eylemin özellikle vurgulanması gerektiğinde kullanılır.
- Ana değer: veri kartlarında 22 pt temel ölçek; açıklamalar 10 pt temel ölçek.
- Okunabilirlik alt sınırı: widget içindeki başlık ve içerik metinleri, kullanıcı metin
  ölçeği küçültülse bile 10 pt altına düşmez. Bu kural
  `WidgetTypographyMetrics.minimumReadablePointSize` üzerinden ortak olarak uygulanır.
  Dar kartlarda metni 10 pt altına indirmek yerine içerik kısaltılır, daha az ikincil bilgi
  gösterilir veya ikonlu kompakt eylem kullanılır.
- Kart kökünde `widgetCardSurface(...)`; özel yüzey varsa en az `widgetOuterBoundary()` kullanılır.
- Başlığın dış sınıra olan güvenli mesafesi bütün kenarlar için minimum içerik sınırıdır.
  İçerik, grafik, kontrol, hover katmanı ve etkileşim hedefleri her kenarda en az
  `WidgetSurfaceMetrics.safeContentInset(for:)` kadar içeride kalır. Dar boyutta bu
  mesafe azaltılmaz; ikincil içerik sadeleştirilir veya yerleşim yeniden düzenlenir.
  Yalnızca kart arka planı ve dış sınır çizgisi bu güvenli alanın dışında çizilebilir.
- Bütün standart widget yüzeyleri `DashboardAppearance.widgetColor` rengini doğrudan kullanır;
  widgetın vurgu rengi kart arka planını tonlamaz. Global renk uygulama ayarlarından,
  widgeta özel geçersiz kılma ise her iki widget ayar girişinden değiştirilebilir.

Paketlerin kullanabildiği bileşenlerin tam listesi ve Faz 1 kit sözleşmesi
[`WIDGET_SDK.md`](WIDGET_SDK.md) içindeki "Bileşen Kiti kataloğu" bölümündedir.

## Durum dili

- `Canlı`: Gerçek ve güncel veri var.
- `Boş`: Kaynak çalışıyor ancak gösterilecek öğe yok.
- `İzin`: macOS izni gerekiyor.
- `Kurulum`: İndirilebilir veri kaynağı kurulmamış.
- `Kapalı`: Kaynak okunamadı veya kullanılamıyor.

Durumlar sağ üst rozet olarak tekrarlanmaz. Verisi olmayan kartlar `Hazır` veya `Canlı`
gösteremez; bunun yerine `WidgetCardStatePanel` içinde durumun nedeni ve kullanıcının ne
yapacağı doğrudan anlatılır.

## Serbest ve ortak alanlar

Widgetın grafik, medya, kamera veya kontrol içeriği kendine özgü olabilir. Buna karşılık dış
yüzey, başlık satırı, temel yazı ölçekleri, iç boşluklar ve boş/izin/kurulum
durumları ortak bileşenlerden gelmelidir.

## Detay penceresi

- Her widgetın detay sayfası kendi amacına göre hazırlanır; ortak genel görünüm
  (`genericBody`) yalnızca topluluk/SDK widgetları içindir. Yeni widget eklendiğinde
  `IslandWidgetDetailPopup.standardBody` içinde kendi detay görünümüne yönlendirilir.
- Ortak dil `Dashboard/Details/Shared/WidgetDetailComponents.swift` bileşenlerinden gelir:
  `WidgetDetailHeader` (ikon, başlık, alt başlık, çerçeveli durum kapsülü, 34 pt kapatma),
  `WidgetDetailInsight` (veriden türetilen yorum ve baskın metrik), `WidgetDetailSectionTitle`,
  `WidgetDetailMeasurementList`, `WidgetDetailBarChart`, `WidgetDetailRing`,
  `WidgetDetailActionButton` ve boş/izin/kurulum için `WidgetDetailStatePanel`.
- Başlıktaki durum dili kart ile aynıdır: `Canlı`, `Boş`, `İzin`, `Kapalı`; komutlar ve
  henüz açılmamış widgetlar `Yakında` gösterir. Veri yokken `Hazır` yazılmaz.
- Detay penceresi başlık, boşluk ve pasif alanlardan sürüklenir. Dekoratif yüzeyler ve
  pasif metinler isabet testine katılmaz (`allowsHitTesting(false)`); düğmeler, listeler ve
  metin alanları normal davranır.
- Veri widgetlarında grafik yalnızca ölçülen veriyi kullanır ve `Anlık` etiketiyle gösterilir.
- Her detay `NotchPanelLayout.dashboardPopupHeight` yüksekliğinde ve 600 pt genişlikte dolu,
  boş, izin/kullanılamıyor ve uzun metin durumlarında `WidgetPurposeDetailRenderingTests`
  ile render edilir; görseller `MACMAXXING_WIDGET_DETAIL_PREVIEW_DIR` ile dışarı alınabilir.

## Kabul kontrolü

- Her widget `2x3` ve `2x4` boyutlarını destekler; iki boyut da genel Widgetlar editöründe ve sağ tık Widget ayarlarında seçilebilir.
- Her boyut taşma olmadan render edilir.
- Dış köşeler şeffaf kalır ve içerik sınırın dışına çıkmaz.
- Bütün görünür içerik ve etkileşim hedefleri dört kenardaki ortak güvenli içerik
  sınırını ihlal etmez.
- Veri yoksa neden açıkça görünür; yanlış `Canlı` rozeti gösterilmez.
- Pasif bilgi grupları iç içe kartlar oluşturmaz; etkileşimli kontroller ilk bakışta pasif
  içerikten ayrılır ve gereksiz dolgu olmadan çalışır.
- Yeni kullanıcı özelleştirmeleri hem genel Widgetlar ayarında hem sağ tık ayarında sunulur.
- Font ölçeği `widgetFont(...)` ve widgeta ait ortak font ölçeği üzerinden uygulanır.
