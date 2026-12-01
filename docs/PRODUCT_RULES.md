# MacMaxxing Product Rules

Bu belge MacMaxxing'in bağlayıcı ürün ve tasarım sözleşmesidir. Uygulama geliştiricileri,
widget üreticileri, tasarımcılar ve otomasyon araçları bu kurallara uymak zorundadır.

Amaç, farklı kişiler tarafından üretilen sayfa ve widgetların tek bir ürünün parçası gibi
görünmesini ve davranmasını sağlamaktır.

## 1. Kural Dili ve Öncelik

Bu belgede kullanılan ifadeler:

- **ZORUNLU:** Uygulanmazsa değişiklik kabul edilmez.
- **YASAK:** Kullanılması doğrudan ret nedenidir.
- **ÖNERİ:** Güçlü varsayılandır; farklılık gerekçelendirilmelidir.

Kuralların öncelik sırası:

1. Güvenlik, gizlilik ve erişilebilirlik kuralları.
2. Bu `PRODUCT_RULES.md` belgesi.
3. `WIDGET_SDK.md` teknik sözleşmesi.
4. Mevcut ortak bileşenler ve tasarım tokenları.
5. Ekrana veya widgeta özel kararlar.

Bir özellik bu kurallara uymuyorsa mevcut tasarım değiştirilerek etrafından dolaşılamaz.
Önce kural değişikliği önerilmeli ve ürün sahibinden açık onay alınmalıdır.

## 2. Tek Tasarım Sistemi İlkesi

- Tüm ekranlar, pencereler, popup'lar ve widgetlar aynı MacMaxxing tasarım sistemini kullanmak ZORUNDADIR.
- Renk, tipografi, boşluk, köşe, gölge, kenarlık ve animasyon değerleri ekran içinde rastgele tanımlanamaz.
- Ortak bir bileşen veya stil varsa yeniden yazılması YASAKTIR.
- Yeni görsel ihtiyaç önce ortak tasarım sistemine eklenmeli, ardından ilgili ekranda kullanılmalıdır.
- Bir ekranın “özel” olması, farklı bir görsel dil kullanmasına izin vermez.
- Apple'ın standart kontrolleri kullanılabilir; ancak görünür yüzeyleri MacMaxxing'in koyu tema ve ortak kontrol boyutlarıyla uyumlu olmalıdır.

## 3. Üçüncü Taraf Widget Sınırı

Tutarlılığın ana güvencesi widget üreticisinin serbestçe arayüz çizmemesidir.

- `.mxwidget` paketleri kimlik, içerik, veri kaynağı, desteklenen boyut, SF Symbol, izin verilen vurgu rengi ve görünüm tarifini bildirir; isteğe bağlı olarak yalıtılmış bir JavaScript betiği taşıyabilir.
- Betik izni: betik yalnızca manifestte bildirilen yetenekleri ve alan adlarını kullanabilir; yürütme 250 ms çağrı / 1 s başlatma süre sınırı, 256 KiB durum ve 128 MiB bellek büyümesi sınırı altındadır. Ayrıntı: [`WIDGET_SDK.md`](WIDGET_SDK.md).
- Betik yalnızca veri üretir ve durumu günceller; arayüz ÇİZEMEZ. Arayüzü her zaman MacMaxxing, paketin bildirdiği görünüm tarifinden kendi bileşenleriyle üretir. Betik DOM'a, dosya sistemine ve doğrudan ağa erişemez; token'lar betiğe hiç verilmez.
- Üçüncü taraf paketin SwiftUI, AppKit, HTML, CSS, dylib veya çalıştırılabilir özel arayüz kodu sağlaması YASAKTIR. Yerel kod (Swift, dylib) tasarım tutarlılığı ve çökme yalıtımı için paketlerde yasak kalır.
- Her paketin kaynağı herkese açıktır; küçültülmüş (minified) veya karartılmış (obfuscated) betikler reddedilir.
- Topluluk widget'ları, resmi widget'larla aynı yeteneklerden (capability) yararlanabilir; bunun için kullanıcının onayı gerekir. Kurulum ve güncelleme ekranı, paketin istediği yetenekleri ve eriştiği alan adlarını listeler.
- Topluluk widget'larında kullanıcıya şu uyarı gösterilir: "Topluluk widget'ı — kendi sorumluluğunuzda kullanın."
- Widget kabuğu, arka plan, kenarlık, köşe yarıçapı, gölge, tipografi, padding, satır düzeni, yükleniyor/boş/hata durumları ve etkileşim geri bildirimi yalnızca MacMaxxing tarafından çizilir.
- Widget üreticisi özel font, özel kart arka planı, gradient, gölge, köşe değeri veya kontrol stili seçemez.
- `accentHex` yalnızca küçük vurgu alanlarında kullanılabilir. Ana kart zemini, uzun metin, tüm kenarlık veya büyük dolgu alanı olarak kullanılamaz.
- Geçersiz ya da okunabilirliği bozan bir vurgu rengi host tarafından güvenli varsayılan renge dönüştürülür.
- Bir paket bu sınırları aşmaya çalışırsa kurulumu ve katalog yayını reddedilir.

## 4. Görsel Dil ve Renk

MacMaxxing koyu, sakin ve cam hissi veren bir kontrol merkezi görünümüne sahiptir.

- Dashboard ana yüzeyi nötr kömür/siyah olmalıdır.
- Dashboard, fiziksel notch ile tek parça algılanacak kadar koyu siyah kalmalı; cam bulanıklığı ana yüzeyi griye çevirmemelidir.
- Dashboard ana kabuğunda dış veya iç inset çerçeve ve pencere gölgesi kullanılmamalıdır; yüzey tek parça siyah görünmelidir.
- Dashboard widgetları ana siyah yüzeyden ince, en fazla `0.5 pt` modern bir sınır çizgisiyle ayrılmalıdır.
- Dashboard, yalnızca rengin opaklığını düşüren sahte şeffaflık kullanamaz; `NSVisualEffectView` tabanlı gerçek arka-plan bulanıklığı kullanmalıdır.
- Dashboard opaklık ayarı siyah taban rengini griye çeviremez; yalnızca siyah tabanın üzerindeki koyu cam/blur etkisinin gücünü değiştirmelidir.
- Widget detay opaklığı yalnızca cam yüzey yoğunluğunu değiştirmeli; metin, ikon ve kontrollerin opaklığını düşürmemelidir.
- Widget Kütüphanesi koyu lacivert, Topluluk koyu mor/indigo yüzey kullanmalıdır.
- Yeni ana yüzey doğrudan renk tanımlayamaz; `AppSurfaceRole` içine semantik rol eklemeli ve `appSurfaceBackground` kullanmalıdır.
- Kartlar, ortak koyu cam kart stilini kullanmalıdır. Düz, tamamen opak ve çevresinden kopuk renk blokları YASAKTIR.
- Ana metin beyazın yüksek opaklıklı tonu; ikincil metin daha düşük opaklıklı nötr beyaz olmalıdır.
- Yeşil yalnızca aktif, başarılı, şarj, sağlıklı veya pozitif durum anlamında kullanılmalıdır.
- Sarı/turuncu uyarı; kırmızı hata, tehlike veya yıkıcı işlem anlamı dışında kullanılmamalıdır.
- Mavi, mor veya widget vurgu rengi yalnızca kimlik ve odak desteği için sınırlı alanda kullanılmalıdır.
- Dekoratif gökkuşağı gradientleri, neon renk yığınları ve birbiriyle yarışan çoklu vurgu renkleri YASAKTIR.
- Renk tek başına anlam taşıyamaz; durum ikon veya metinle de açıklanmalıdır.

## 5. Tipografi

- Sistem fontu kullanılmalıdır; uygulamaya veya widget paketine özel font eklenemez.
- Başlık ve önemli değerlerde sistem fontunun `rounded` tasarımı kullanılmalıdır.
- Desteklenen temel metin kademeleri şunlardır:
  - Sayfa başlığı: 22 pt, semibold veya bold.
  - Widget ana değeri: içeriğe göre 17–52 pt, semibold.
  - Widget başlığı: 11–13 pt, semibold veya bold.
  - Gövde ve satır metni: 10–12 pt, medium veya semibold.
  - Yardımcı etiket: 9–10 pt, medium veya semibold.
- 9 pt altındaki kullanıcı metni YASAKTIR.
- Aynı seviyedeki iki öğe farklı font ailesi, ağırlık veya harf aralığı kullanamaz.
- Sayısal metriklerde genişlik sıçramasını önlemek için uygun olduğunda `monospacedDigit()` kullanılmalıdır.
- Başlıklar kısa olmalı; tamamı büyük harfli uzun metin kullanılmamalıdır.
- Metin sığmadığında önce uygun `lineLimit`, kısaltma veya detay görünümü kullanılmalı; font okunamayacak kadar küçültülmemelidir.

## 6. Boşluk, Köşeler ve Yerleşim

- Yerleşim 2 pt tabanlı sistem kullanmalıdır. Tercih edilen boşluklar: 4, 8, 10, 12, 14, 16, 18, 22 ve 24 pt.
- Rastgele 3, 5, 7, 13, 19 gibi yeni boşluk değerleri ortak bileşen gerekçesi olmadan eklenemez.
- Widget iç padding'i boyuta göre 10–14 pt aralığında olmalıdır.
- Ana sayfa iç boşluğu 18–24 pt aralığında olmalıdır.
- Widget kart köşesi ortak kart tipine göre 18, 20 veya 24 pt olmalıdır.
- İç satır ve küçük kontrol köşeleri 10, 12 veya 14 pt olmalıdır.
- Ana panel ve tam sayfa özel yüzey köşesi mevcut 34 pt standardını korumalıdır.
- Aynı hiyerarşi seviyesindeki kartlar aynı köşe, kenarlık ve padding değerini kullanmalıdır.
- İçerik kart sınırına değemez, kırpılamaz veya başka kartın alanına taşamaz.

## 7. Widget Anatomisi

Her bilgi widgetı aşağıdaki sırayı korumalıdır:

1. Kimlik alanı: SF Symbol ve kısa widget başlığı.
2. Birincil bilgi: kullanıcının ilk bakışta görmek istediği değer veya durum.
3. İkincil bilgi: kısa açıklama, zaman veya bağlam.
4. İsteğe bağlı satırlar: aynı hizayı ve yoğunluğu kullanan veri listesi.
5. İsteğe bağlı eylem: yalnızca gerçekten gerekli birincil eylem.

Zorunlu widget kuralları:

- Bir widget tek bir ana amaca sahip olmalıdır.
- Aynı kart içinde en fazla bir baskın değer ve bir baskın eylem bulunmalıdır.
- Widget başlığı, katalog başlığı ve erişilebilirlik adı aynı anlamı taşımalıdır.
- İkonlar yalnızca SF Symbols kataloğundan seçilmelidir.
- Emoji, metin karakteriyle üretilmiş ikon, özel SVG ve internetten rastgele ikon kullanımı YASAKTIR.
- Dekoratif görsel, ana veriden daha baskın olamaz.
- Satır başlıkları kısa, değerler karşılaştırılabilir ve hizalı olmalıdır.
- Zaman bilgisi göreli veya açık biçimde yazılmalı; belirsiz “az önce” durumu uzun süre ekranda kalmamalıdır.
- Widgetın bir boyutta anlamlı içerik gösterememesi halinde o boyut `allowedSizes` listesine eklenmemelidir.

## 8. Widget Boyutları ve Canvas

- Canvas sütun sayısı `5` ile `15` arasında tam sayı olarak seçilebilir; satırları `2`, `3` ve `4` olabilir.
- Grid hücreleri kare olmalıdır.
- Desteklenen widget boyutları yalnızca `1x1`, `2x1`, `3x1`, `4x1`, `2x2`, `3x2`, `4x2`, `3x3` ve `4x4` olabilir.
- Widget boyutları gerçek grid alanını ifade eder; piksel tabanlı özel boyut YASAKTIR.
- `defaultSize`, widgetın temel işlevini kırpılmadan gösterebildiği en dengeli boyut olmalıdır.
- `allowedSizes` yalnızca tasarlanmış ve test edilmiş boyutları içermelidir. Kolaylık için tüm boyutları açmak YASAKTIR.
- `1x1` yalnızca komut veya tek metrik widgetları için kullanılmalıdır.
- Liste içeren widgetlar en az `2x1`; çok satırlı veya grafik içeren widgetlar tercihen en az `3x2` olmalıdır.
- Widget canvas dışına taşamaz ve başka widgetla üst üste binemez.
- Hedef alan doluysa işlem reddedilmeli ve kullanıcıya kısa durum mesajı gösterilmelidir.
- Widget boyut menüleri seçili canvas kapasitesine göre filtrelenmelidir; canvas 3 satırsa `4x4`, 2 satırsa `3x3` ve `4x4` seçenekleri gösterilemez.
- Canvas yüksekliğini aşan eski veya geçersiz bir widget boyutu, widgetı kapatmak yerine güvenli varsayılan boyuta dönmelidir.
- Canvas küçültülürken veya eski ayarlar kapasiteyi aşarken zorunlu olmayan widgetlar aktif alan dışında bırakılabilir; başka bir widgetın konumu sessizce bozulamaz.
- Canvas boyutu, widget konumu, sırası ve boyutu uygulama yeniden açıldığında korunmalıdır.
- Güç Merkezi sabit bir sol kart olamaz; diğer widgetlar gibi eklenebilir, kaldırılabilir, taşınabilir ve boyutlandırılabilir olmalıdır.
- Kamera, dosya rafı, widget kütüphanesi, ayarlar, yenile ve çıkış gibi komutlar sabit alt bar oluşturamaz; yönetilebilir komut widgetları olarak davranmalıdır.
- Widget Kütüphanesi ekleme işleminin tek merkezi olmalı; her widget için katalog bilgisi, varsayılan boyut, izin verilen boyutlar ve önizleme göstermelidir.
- Dashboard içinde grid sistemini delen sabit kart, sabit alt bar veya özel piksel alanı eklemek YASAKTIR.

## 9. Sayfa ve Pencere Kabukları

- Ayarlar, Widget Kütüphanesi ve benzer pencereler `fullSizeContentView` kullanmalıdır.
- Widget detayları dashboard görünüm ağacının içinde kırpılamaz; bağımsız, taşınabilir ve ekranın kullanılabilir alanına çıkabilen cam pencere olarak açılmalıdır.
- Sistem başlığı gizlenmeli, başlık barı şeffaf olmalı ve ayrı gri macOS üst bar görünmemelidir.
- Standart kırmızı, sarı ve yeşil pencere düğmeleri yerine sayfa içi ortak geri veya kapat eylemi kullanılmalıdır.
- Sayfa başlığı, açıklaması ve ana eylemi ortak header düzeninde yer almalıdır.
- Aynı seviyedeki sayfalarda header yüksekliği, yatay padding ve başlık hizası değişemez.
- Her sayfa uygun `AppSurfaceRole` ve ortak yüzey stilini kullanmalıdır.
- Yeni sayfa, mevcut sayfalardan farklı sidebar, toolbar, buton veya kart dili oluşturamaz.
- Sayfa içinde ikinci bir sahte pencere çerçevesi çizmek YASAKTIR.

### 9.1. Widget Detay Sayfaları

- Veri gösteren bir widgetın detay sayfasının yalnızca büyük bir `primaryText`, kısa açıklama ve genel satır listesinden oluşması YASAKTIR. Komut widgetları ve tek işlevli kontroller bu kuralın dışındadır.
- Detay sayfası en az şu bilgi katmanlarını sunmak ZORUNDADIR: widget kimliği ve güncel durum, kullanıcının anlayacağı kısa yorum, baskın metrik veya özet, karşılaştırma/dağılım/eğilim gösteren görsel bölüm ve kaynak ya da ölçüm ayrıntıları.
- İki veya daha fazla karşılaştırılabilir sayısal metrik varsa uygun grafik kullanılması ZORUNDADIR. Zaman serisi varsa çizgi/alan grafiği; yalnızca anlık ölçüm varsa çubuk, oran, dağılım veya eşik grafiği kullanılmalıdır.
- Geçmiş veri mevcut değilken sahte zaman serisi, rastgele örnek veya gerçekte ölçülmemiş trend üretmek YASAKTIR. Böyle bir durumda grafik açıkça “anlık” olarak etiketlenmelidir.
- Her grafik neyin ölçüldüğünü, serilerin anlamını ve zaman kapsamını veya anlık olduğunu görünür biçimde açıklamalıdır. Renklerin anlamı metin, ikon, lejant veya erişilebilirlik etiketiyle desteklenmelidir.
- Grafik ekseni, birimi, eşiği ve ölçeği veriyi yanıltmayacak biçimde seçilmelidir. Tahmini veriler grafik ve ayrıntı alanında açıkça “tahmini” olarak işaretlenmelidir.
- Detay sayfası ham veriyi tekrarlamakla yetinemez; güvenli ve doğrulanabilir olduğunda “normal”, “yüksek”, “dengeli” gibi kısa bir yorum veya kullanıcının atabileceği sonraki adımı göstermelidir. Bu yorumun eşiği ölçülen veriden türemeli, teşhis kesinliği iddia etmemelidir.
- Pasif metrikleri dekoratif mini kart yığınına bölmek YASAKTIR. Bilgi hiyerarşisi tipografi, hizalama, ayırıcı ve boşlukla kurulmalı; iç yüzey yalnızca grafik tuvali veya gerçek etkileşim hedefi için kullanılmalıdır.
- Başlık, ana durum ve kapatma eylemi scroll dışında kalmalıdır. Ayrıntı listesi uzunsa yalnızca ikincil bölüm `appScrollStyle()` ile kaydırılmalıdır.
- Detay sayfası gerçek `NotchPanelLayout.dashboardPopupHeight` ve mümkün olan en dar popup genişliğinde; dolu, yükleniyor, kullanılamıyor ve uzun metin durumlarında render edilip taşma/kırpılma açısından doğrulanmalıdır.

## 10. Kontroller ve Etkileşim

- Aynı eylem her yerde aynı kontrol tipi ve aynı ikonla gösterilmelidir.
- Birincil eylem sayfa veya kart başına bir tane olmalıdır.
- İkincil eylemler görsel olarak birincil eylemle yarışmamalıdır.
- Tıklanabilir tüm öğeler hover, basılı, odaklı ve devre dışı durumlarını göstermelidir.
- Sadece hover ile erişilebilen zorunlu işlev bulunamaz.
- Geri ve kapat davranışı kullanıcı verisini sessizce kaybettiremez.
- Yıkıcı işlemler kırmızı semantik renk, açık fiil ve gerektiğinde onay kullanmalıdır.
- Animasyonlar hızlı ve sakin olmalı; normal durum geçişleri yaklaşık 120–220 ms aralığında kalmalıdır.
- Sürekli yanıp sönen, zıplayan veya dikkati ana görevden uzaklaştıran animasyonlar YASAKTIR.
- Kullanıcının “hareketi azalt” sistem tercihi desteklenmelidir.

## 11. Scroll, Taşma ve Yoğunluk

- Her SwiftUI `ScrollView`, ortak `appScrollStyle()` stilini kullanmalıdır.
- Kalın, açık renkli varsayılan scroll kanalı uygulama içinde bırakılmamalıdır.
- Scroll göstergesi içerikten kalıcı alan çalmamalı, kullanılmadığında gizlenmeli ve yalnızca ihtiyaç varsa görünmelidir.
- Birincil değer, başlık ve ana eylem scroll içine saklanmamalıdır; yalnızca ikincil içerik kaydırılabilir.
- Yatay scroll, açıkça yatay bir medya şeridi dışında YASAKTIR.
- İçeriği sığdırmak için üst üste bindirme, kırpma veya okunamaz font küçültme yapılamaz.

## 12. Durumlar ve İçerik

Her veri gösteren widget şu durumları desteklemek ZORUNDADIR:

- Yükleniyor.
- Veri mevcut.
- Veri yok.
- İzin gerekli.
- Ağ veya kaynak hatası.
- Veri eski ya da yenilenemedi.

Durum kuralları:

- Boş durum hata gibi korkutucu görünmemelidir.
- Hata metni teknik log veya hata kodu göstermemeli; kullanıcıya ne olduğunu ve ne yapabileceğini kısa biçimde anlatmalıdır.
- İzin isteyen widget, iznin neden gerektiğini eylemden önce açıklamalıdır.
- Son güncelleme zamanı veri güncelliği önemliyse gösterilmelidir.
- Sahte, rastgele veya yanıltıcı metrik üretmek YASAKTIR.
- Tahmini değerler açıkça “tahmini” olarak işaretlenmelidir.
- Başlık tercihen 24 karakteri, özet 90 karakteri aşmamalıdır.
- `primaryText` kısa ve taranabilir; `secondaryText` tek cümle olmalıdır.
- Veri satırı başlığı ve değeri boş bırakılamaz.

## 13. Erişilebilirlik ve Yerelleştirme

- Tıklanabilir ikonların erişilebilirlik etiketi ve yardım metni olmalıdır.
- Metin ve önemli kontroller en az WCAG AA seviyesinde kontrast hedeflemelidir.
- Yalnızca renk, konum veya animasyonla anlam aktarmak YASAKTIR.
- Klavye odağı görünür olmalı ve ana akış klavyeyle tamamlanabilmelidir.
- Sistem metin büyütme ve Türkçe karakterler yerleşimi bozmamalıdır.
- Kullanıcıya görünen metin kod içinde parçalara bölünerek çevrilemez hale getirilmemelidir.
- Tarih, saat, sayı ve birimler kullanıcının yerel ayarlarına göre biçimlendirilmelidir.

## 14. Güvenlik ve Gizlilik

- Widget yalnızca işlevi için gerçekten gereken yetkileri istemelidir.
- Bildirilmeyen ağ alanına, dosyaya, sürece veya sistem yeteneğine erişim YASAKTIR.
- Hassas bilgi loglara, hata metnine veya katalog önizlemesine yazılamaz.
- Ağ kullanan widget yalnızca HTTPS kullanmalı ve tüm hostları `allowedNetworkHosts` içinde bildirmelidir.
- İzin verilmediğinde widget çökmemeli; ortak “izin gerekli” durumuna geçmelidir.
- Geliştirici modu güvenlik sınırlarını sessizce kaldırmaz.

## 15. Yasak Tasarım Kalıpları

Aşağıdakiler doğrudan ret nedenidir:

- Açık tema veya beyaz ana widget zemini.
- MacMaxxing dışı özel font ve ikon seti.
- Widgeta özel farklı köşe, yoğun gölge veya bağımsız kart dili.
- Büyük dekoratif gradient, neon parıltı veya birden fazla baskın vurgu rengi.
- Standart macOS başlık barını ayrı bir şerit olarak göstermek.
- Grid dışı piksel boyutu veya canvas üzerinde üst üste binen öğe.
- Küçük boyutta kırpılan başlık, ana değer veya eylem.
- Çalışmayan görsel buton, sahte kontrol veya yalnızca dekorasyon olan etkileşim öğesi.
- İzin, hata, boş ve yükleniyor durumlarını atlamak.
- Tasarım uyumsuzluğunu “bu widgetın markası böyle” gerekçesiyle savunmak.

## 16. Kabul ve Yayın Kontrolü

Bir sayfa veya widget tamamlanmış sayılmadan önce:

- Desteklediği her boyutta görsel olarak kontrol edilmelidir.
- Uzun metin, boş veri, hata, izin ve yükleniyor durumları denenmelidir.
- Açık/koyu sistem görünümü değişse bile MacMaxxing koyu yüzeyi bozulmamalıdır.
- Klavye odağı, hover, basılı ve devre dışı durumları kontrol edilmelidir.
- Ortak bileşenler, `AppSurfaceRole`, `appSurfaceBackground` ve `appScrollStyle()` kullanımı doğrulanmalıdır.
- Ekran görüntüsü mevcut referans sayfa veya widgetlarla karşılaştırılmalıdır.
- Yeni rastgele renk, font, boşluk, köşe veya gölge değeri eklenmediği doğrulanmalıdır.
- Widget manifesti `WIDGET_SDK.md` güvenlik ve paket kurallarından geçmelidir.

Bu maddelerden biri başarısızsa değişiklik birleştirilemez ve widget katalogda yayınlanamaz.

## 17. Kural Değişikliği Süreci

- Bir kuralı değiştirmek için önce bu belge güncellenmelidir.
- Değişiklik gerekçesi, etkilenen ekranlar ve geriye dönük uyumluluk açıkça yazılmalıdır.
- Ürün sahibinin açık onayı olmadan mevcut kural gevşetilemez.
- Tek bir widget veya sayfa için kalıcı istisna oluşturulamaz.
- Onaylanan yeni stil, yalnızca ilgili ekranda değil ortak tasarım sisteminde tanımlanmalıdır.

Bu sözleşmenin temel ilkesi şudur: içerik farklı olabilir; kabuk, hiyerarşi, davranış ve
kalite seviyesi farklı olamaz.
