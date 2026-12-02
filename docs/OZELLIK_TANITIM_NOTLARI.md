# MacMaxxing özellik tanıtım notları

Bu dosya, yeni özellikleri ve kullanıcıya belirgin fayda sağlayan iyileştirmeleri kısa tanıtım cümleleriyle biriktirir. Web sitesi, sosyal medya ve sürüm duyuruları için kaynak olarak kullanılır. Buradaki kayıt, özelliğin yayımlandığı anlamına gelmez.

## Kayıt biçimi

### YYYY-AA-GG — Özellik adı

- **Kısa tanıtım:** Kullanıcının ne yapabildiğini ve bunun faydasını tek veya iki cümlede anlat.
- **Durum:** Geliştirme sürümünde / Yayımlandı (sürüm numarası doğrulandıysa).
- **Not:** Gerekliyse önemli koşulu veya sınırı kısa biçimde yaz.

## Yeni özellikler ve iyileştirmeler

### 2026-12-01 — Görünüm setleri, bağlam profilleri ve adayı gizleme

- **Kısa tanıtım:** Ayarlar > Görünüm'de "Minimal", "Berrak cam" ve "Yüksek kontrast" gibi hazır görünüm setleri tek tıkla uygulanır; mevcut görünümü kendi setin olarak kaydedebilir, yeniden adlandırabilir, silebilir ve küçük bir dosya (.mxpreset) olarak başkasına verebilirsin. Set uygulanınca panel, ada, widgetlar, detay pencereleri ve oynatıcılar aynı görünümü kullanır.
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı.
- **Not:** İçe aktarılan dosyada yalnızca bilinen görünüm değerleri alınır, sayılar geçerli aralığa çekilir; düzen, widget ve hesap verisi bir sete girmez.

### 2026-12-01 — Bağlama göre otomatik görünüm

- **Kısa tanıtım:** Ayarlar > Davranış > Bağlam profilleri'nde pil ile çalışırken, Düşük Güç Modu'nda, harici ekran bağlıyken (ya da ana ekranken), bir Odak modu açıkken veya seçtiğin uygulamalar öndeyken hangi görünüm setinin uygulanacağını belirlersin; koşul bitince eski görünümüne dönülür. Kurallar yukarıdan aşağıya denenir, ilk eşleşen kazanır; "Değişiklik yok" seçilen kural altındakileri engeller.
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı. Varsayılan kapalıdır.
- **Not:** Sürekli yoklama yapılmaz; pil, ekran ve uygulama değişimi sistem bildirimleriyle izlenir. Odak durumu macOS'ta Tam Disk Erişimi ya da Odak izni gerektirebilir; okunamıyorsa Odak kuralları etkisiz kalır ve ayarlarda uyarı çıkar. Profil açıkken elle değiştirdiğin görünüm değerleri, profil bitince geri alınmaz.

### 2026-12-01 — Tam ekran ve seçili uygulamalarda adayı gizle

- **Kısa tanıtım:** Ayarlar > Davranış > Adayı gizle'den "Tam ekran uygulamalarda gizle" açılırsa bir uygulama ekranı tam ekran kapladığında ada, hap ve canlı aktivite yalnızca o ekranda gizlenir; "Şu uygulamalar öndeyken gizle" listesindeki uygulamalar öndeyken tüm ekranlarda gizlenir. Tam ekrandan çıkınca ya da başka uygulamaya geçince ada geri gelir.
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı. İkisi de varsayılan olarak kapalıdır.
- **Not:** Menü çubuğu simgesiyle ada yine elle açılabilir. Tam ekran algısı pencere boyutuna dayanır; menü çubuğunu hep gizleyen kullanıcılarda ekranı kaplayan büyütülmüş pencere de tam ekran sayılabilir.

### 2026-12-01 — Kişiselleştirme: hareket, vurgu rengi, şekil, yoğunluk, dokunuş, kısayollar ve cam ince ayarı

- **Kısa tanıtım:** Ayarlar > Görünüm'den adanın hareketini ve görünümünü kendine göre ayarlayabilirsin: "Animasyon hızı" (0,5×–1,5×) ve "Animasyon stili" (Yaylı, Yumuşak, Anında); ada vurgu rengi (Sistem, albüm kapağından ya da özel renk); köşe yuvarlaklığı, üst kıvrım yarıçapı ve Kompakt / Normal / Geniş yoğunluk; "Dokunsal geri bildirim", "Arayüz sesleri" (ada açılışı, rafa bırakma, zamanlayıcı bitişi) ve ikisini birden kapatan "Sessiz kip"; Liquid Glass için "Bulanıklık yoğunluğu", "Renk tonu yoğunluğu" ve (macOS 26 ve üstünde) "Kırılma efekti". Yeni Ayarlar > Kısayollar sayfasında tüm genel kısayollar bir arada listelenir; her biri kaydedilir, temizlenir ya da varsayılana döndürülür, uygulama içi çakışmalar engellenir, bilinen macOS kısayollarıyla çakışma uyarılır. Dynamic Island > Ekranlar'da her ekran için kapsül boyutu ve cam türü ayrıca seçilebilir.
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı.
- **Not:** Varsayılanlar bugünkü görünüm ve davranıştır; "Hareketi azalt" her zaman animasyon ayarının önüne geçer. Vurgu rengi ada yüzeylerini, canlı aktivite hapını ve yüzen oynatıcıyı etkiler; widget kartı yüzey renkleri ayrıdır. Tüm değerler ayar yedeğine girer. Kısayol sayfasında değiştirilen bir kısayol, özelliğin kendi ayar kartı bir sonraki açılışa kadar eski değeri gösterebilir.

### 2026-12-01 — Daha okunabilir ada: kontrast, metin boyutu ve klavye ile gezinme

- **Kısa tanıtım:** macOS'ta "Kontrastı artır" açıkken ada ve çentik yüzeylerindeki çizgiler, ince yazılar ve ayırıcılar belirgin hâle gelir; seçili sekme ve açık/kapalı düğmeler "Renk olmadan ayırt et" açıkken bir çerçeveyle de gösterilir. Ayarlar > Görünüm > Okunabilirlik'ten "Arayüz metin boyutu" Küçük, Normal veya Büyük seçilebilir (Normal mevcut boyutlardır; widget başlıkları değişmez). Raf öğeleri, sekmeler, ses karıştırıcı satırları, takvim günleri ve oynatıcı denetimleri klavyeyle gezilebilir: odaktaki öğe belirgin bir halkayla gösterilir, Return veya Boşluk çalıştırır; ses ve ilerleme çubukları ok tuşlarıyla ve VoiceOver ile ayarlanır. Boş ve yükleniyor durumları (sözler, ses karıştırıcı, raf) aynı sade görünümü kullanır; "Hareketi azalt" açıkken yükleniyor parıltısı durağan kalır.
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı.
- **Not:** Cam yüzeyler "Saydamlığı azalt", Düşük Güç Modu ve Artırılmış Kontrast ayarlarına tek yerden uyar; varsayılan Liquid Glass görünümü değişmez. Metin boyutu şimdilik ada ve dashboard panelinde geçerlidir; sabit boyutlu yüzen oynatıcı, kilit ekranı ve canlı aktivite hapı varsayılan boyutta kalır.

### 2026-12-01 — Ajan kartı ne yapıldığını anlatıyor; onayda komutun tamamı

- **Kısa tanıtım:** Claude Code veya Codex çalışırken çentikteki kart, ajanın o an ne yaptığını kısa bir cümleyle, görev listesindeki ilerlemeyi ve değişen satırları gösterir. İzin istendiğinde kartta komutun ya da dosya yolunun tamamı görünür; neyi onayladığınızı bilerek karar verirsiniz.
- **Durum:** 2.0.3 ile yayımlandı (1 Aralık 2026).
- **Not:** Uzun komutlar en fazla altı satırda gösterilir; metin seçilip kopyalanabilir.

### 2026-11-24 — Arka planda daha az pil ve işlemci kullanımı

- **Kısa tanıtım:** MacMaxxing panel kapalıyken artık çok daha az iş yapar: widgetlar gizliyken beklemeye geçer, çalan medya yalnızca gerektiğinde sorgulanır ve pil bilgisi ayrı bir program çalıştırmadan okunur. Kamera Stüdyosu'nda kamerayı veya mikrofonu kapatmak artık gerçekten kapatır; gösterge ışığı söner.
- **Durum:** 2.0.3 ile yayımlandı (1 Aralık 2026).
- **Not:** Kazanç kod incelemesine ve günlük kayıtlarına dayanır; pil ölçümü yapılmadı. Kayıt sürerken kapatılan kamera veya mikrofon, kayıt bitince kapanır.

### 2026-11-16 — Yoğun kaynak kullanımı uyarısı

- **Kısa tanıtım:** Bir uygulama 2 dakikadan uzun süre bir çekirdeğin %90'ından fazlasını kullanırsa ya da belleğin dörtte birini (en az 3 GB) tüketirse çentikte uygulamanın simgesi ve değeriyle kısa bir uyarı çıkar; dokununca Etkinlik Monitörü açılır. Tarayıcıların yardımcı süreçleri ana uygulamaya toplanır, Homebrew gibi paket dışı araçlar da kendi adıyla görünür.
- **Durum:** Geliştirme sürümünde; henüz yayımlanmadı.
- **Not:** Aynı uygulama için işlemci uyarısı 30 dakikada bir, bellek uyarısı ancak kullanım 1,5 katına çıkınca tekrarlanır. Sistem süreçleri sayılmaz; ölçüm yalnızca tür açıkken 15 saniyede bir yapılır.

### 2026-11-16 — Düzenli canlı aktivite ayarları

- **Kısa tanıtım:** Ayarlar > Çentik özellikleri'ndeki canlı aktivite türleri artık Medya ve cihazlar, Takvim ve zaman, Geliştirici ve AI, İletişim, Dosyalar ve kayıt, Sistem ve gizlilik gruplarında; her satırda simge, kısa açıklama ve sağa hizalı anahtar var. Ana anahtar kapalıyken türler soluk görünür ama listede kalır. Bir tür ayrıca bir özelliğe bağlıysa (ör. Bildirimler) satır bunu söyler ve "Özelliği aç" düğmesi sunar. Yan bilgiler de bu listeden açılıp kapatılabilir.
- **Durum:** Geliştirme sürümünde; henüz yayımlanmadı.
- **Not:** LocalSend ile gelen dosya onayı artık "İndirmeler" anahtarına bağlı; "AI ajanları" kapalıyken de görünür. Ajan hapı kapalıyken Claude Code izin istekleri beklemeden Claude Code'un kendi istemine düşer.

### 2026-11-16 — Taşınabilir Uygulamalar widgetı

- **Kısa tanıtım:** Bir uygulamayı (.app, .dmg, .zip veya .pkg) widgetın üzerine bırakınca kendi klasörüne, verileriyle birlikte kurulur. Klasörü USB'ye alıp başka bir Mac'te çalıştırabilirsin; uygulama kendi güncelleyicisiyle güncellenir, klasörü silince Mac'te iz kalmaz. Listeden aç, Finder'da göster, yeni sürümle güncelle, listeden kaldır veya Çöp Sepeti'ne gönder.
- **Durum:** Geliştirme sürümünde; henüz yayımlanmadı (minimum sürüm 2.0.2).
- **Not:** App Store (sandbox) uygulamaları desteklenmez ve oluşturulurken reddedilir. Keychain girişleri taşınmaz, izinler her Mac'te yeniden sorulur; exFAT diskte kopya bozulursa uyarılır ve APFS önerilir.

### 2026-11-16 — Parola Üretici widgetı

- **Kısa tanıtım:** Parola Üretici, tek dokunuşla güçlü parola veya akılda kalır parola cümlesi üretip kopyalar. Uzunluk, karakter türleri, karışan karakterleri çıkarma, kelime sayısı ve ayraç seçilebilir; güç göstergesi entropiyi bit olarak gösterir. Kopyalanan parola pano geçmişine girmez ve istenirse 30, 60 veya 90 saniye sonra pano temizlenir.
- **Durum:** 2.0.3 ile yayımlandı (1 Aralık 2026); minimum sürüm 2.0.2.
- **Not:** Parola cihazda rastgele üretilir, hiçbir yerde saklanmaz ve ağa çıkmaz. Pano temizleme yalnızca pano başka bir şey kopyalanmadıysa çalışır.

### 2026-11-09 — Düz Widget Kütüphanesi ve yeni ilk kurulum ayarları

- **Kısa tanıtım:** Widget Kütüphanesi penceresi Liquid Glass yerine sistemin açık/koyu görünümünü izleyen düz, opak bir zemin kullanır; arkadaki pencereler artık içinden görünmez. Yeni kurulumlar, uygulamanın sahibinin kullandığı görünüm ve davranış ayarlarıyla açılır: Liquid Glass ve ada düzeni, sistem teması, canlı aktiviteler, sistem göstergesi, daha hızlı açılma/kapanma gecikmeleri ve uygulamayla gelen widget'lardan kurulmuş iki sayfalık pano.
- **Durum:** 2.0.0'a dahil; henüz yayımlanmadı.
- **Not:** İlk kurulum profiline kişisel veri, izin kaydı, kamera cihazı, teleprompter metni, dil seçimi ve geliştirici modu alınmadı. Kilit ekranı oynatıcısı özel API kullandığı için kapalı gelir. Katalogdan inen paketler (Video İndirici, Uygulama Gücü vb.) ilk panoda yer almaz.

### 2026-11-09 — Takvim, Hava Durumu, GitHub, Sistem Sağlığı ve Kamera widgetlarında düzeltmeler

- **Kısa tanıtım:** Takvim widgetı gece yarısından sonraki etkinliği de gösterir, toplantıya tek tıkla katılmayı sunar ve takvimdeki değişiklikleri anında yansıtır. Hava Durumu saatlik şeritte bir sonraki saati artık atlamaz; farklı şehirleri gösteren widgetlar birbirini bozmaz ve internet yokken "bulunamadı" yerine "alınamadı" der. GitHub Merkezi 200'e kadar okunmamış bildirimi sayar ve tek GitHub oturumunu doğru tanır. Sistem Sağlığı ölçümlerini artık arka planda komut çalıştırmadan alır, bu yüzden çok daha az işlemci harcar. Kamera ve Takvim'de izin reddedildiğinde düğme ilgili Sistem Ayarları sayfasını açar.
- **Durum:** Geliştirme sürümünde (2.0.0 Beta); henüz yayımlanmadı.
- **Not:** Kamera widgetı canlı önizleme göstermez; Kamera Stüdyosu'nu açar ve izin ile kayıt durumunu gösterir.

### 2026-11-04 — Kişiselleştirilebilir Ana ekran ve müziğe tepki veren dalga formu

- **Kısa tanıtım:** Adanın Ana ekranına oynatıcı, takvim ve widgetlar eklenip sürüklenerek sıralanabilir, küçük veya geniş boyut seçilebilir. macOS 26'da panel sistemin Liquid Glass camını kullanır, widget detayları da aynı görünüme geçti. İsteğe bağlı olarak dalga formu çalan müziğin gerçek ses düzeyini izler.
- **Durum:** Geliştirme sürümünde (2.0.0 Beta); henüz yayımlanmadı.
- **Not:** Dalga formu sistem ses izni ister; ses yalnızca bu Mac'te analiz edilir, kaydedilmez. İzin yoksa hazır animasyon kullanılır.

### 2026-11-03 — Ada düzeni

- **Kısa tanıtım:** Liquid Glass açıkken çentik, kart ızgarası yerine tek bir kompakt ada olarak açılır: solda büyük kapaklı oynatıcı, sağda bugünün takvimi; alttaki Ana · Medya · Raf · Widgetlar sekmeleriyle sıradaki şarkılara, dosya rafına ve tüm widgetlara geçilir. Ada, sekmeye göre yaylı bir hareketle büyüyüp küçülür.
- **Durum:** Geliştirme sürümünde (2.0.0 Beta); henüz yayımlanmadı.
- **Not:** Ayarlar > Görünüm > Liquid Glass > Ada düzeni'nden kapatılabilir; kapalıyken mevcut widget ızgarası kullanılır. ⌘1–⌘4 ile sekmeler arasında geçilir.

### 2026-11-02 — Çentiğin yanında canlı aktiviteler

- **Kısa tanıtım:** Panel kapalıyken çentiğin iki yanında küçük, canlı bir şerit belirir: çalan şarkının kapağı ve dalga formu, şarj takılınca pil yüzdesi, Bluetooth cihazı bağlanınca pili, yaklaşan toplantının geri sayımı, AI kullanım limiti uyarısı ve zamanlayıcılar. İş bitince şerit çentiğe geri çekilir; tıklanınca panel açılır.
- **Durum:** Geliştirme sürümünde; henüz yayımlanmadı.
- **Not:** Varsayılan olarak kapalıdır; Ayarlar > Görünüm > Çentik özellikleri'nden tür tür açılıp kapatılır. Toplantılar yalnızca takvim izni zaten verilmişse görünür.

### 2026-11-02 — Çentikten büyüyen ses ve parlaklık göstergesi

- **Kısa tanıtım:** Ses veya ekran parlaklığı değişince çentikten büyüyen, seviye çubuklu sade bir gösterge çıkar ve kısa süre sonra kendiliğinden kaybolur.
- **Durum:** Geliştirme sürümünde; henüz yayımlanmadı.
- **Not:** Varsayılan olarak kapalıdır. Sistemin kendi göstergesini gizlemek için Erişilebilirlik izni gerekir; izin yoksa iki gösterge birlikte görünür. Klavye aydınlatması desteklenmez.

### 2026-11-02 — Yeni karşılama turu

- **Kısa tanıtım:** Beş adımlı, animasyonlu karşılama turu görünüm seçimini (Klasik veya Liquid Glass), çentik özelliklerini ve isteğe bağlı izinleri canlı önizlemelerle tanıtır. Tur, menü çubuğu simgesinden ya da Ayarlar'dan yeniden açılabilir.
- **Durum:** Geliştirme sürümünde; henüz yayımlanmadı.

### 2026-11-02 — Liquid Glass görünüm

- **Kısa tanıtım:** Ayarlar > Görünüm'deki tek bir anahtarla panel modern bir görünüme geçer: panel çentikten yaylı bir hareketle büyüyerek açılır, çentikte siyahken aşağıya doğru cama dönüşen (Derin Cam) ya da tamamen şeffaf (Şeffaf Cam) bir yüzey kullanır, kartlar daha hafif ve sade görünür, medya kartında ilerleme çubuğu ve dalga formu albüm kapağının rengini alır.
- **Durum:** Geliştirme sürümünde; henüz yayımlanmadı.
- **Not:** Varsayılan olarak kapalıdır. Alt seçenekler ayrı ayrı kapatılabilir; Şeffaflığı Azalt açıkken ve (seçiliyse) Düşük Güç Modunda düz yüzeye döner, Hareketi Azalt açıkken çentikten büyüyen açılış kullanılmaz.

### 2026-10-23 — AI Kullanımı'nda gösterilecek araçlar detay sayfasından seçilir

- **Kısa tanıtım:** AI Kullanımı detay sayfasındaki “Widget” düğmesiyle widget kartında hangi AI araçlarının görüneceği doğrudan seçilir. Seçim sınırı widget boyutuna göre belirlenir: 2×2'de 2, 3×3'te 3, 4×4'te 4 araç; aynı seçim widgetın ayarlarında da görünür.
- **Durum:** Geliştirme sürümünde; henüz yayımlanmadı.
- **Not:** Widget küçültülürse kayıtlı seçim silinmez; yalnızca sığan ilk araçlar gösterilir.

### 2026-10-23 — AI Kullanımı'nda Claude oturumu kendini yeniler

- **Kısa tanıtım:** AI Kullanımı widgetı Claude Code oturumunun süresi dolmak üzereyken token'ı kendisi yeniler ve aynı yere geri kaydeder; Claude kotası, Claude Code'u ayrıca açmaya gerek kalmadan widgette görünmeye devam eder.
- **Durum:** Geliştirme sürümünde; henüz yayımlanmadı.
- **Not:** Giriş tamamen geçersiz kaldıysa (örneğin aylarca kullanılmadıysa) widget Claude'u gizlemek yerine boş halkalı bir “Giriş gerekli” satırı gösterir; terminalde bir kez `claude` ile giriş yapmak yeterlidir. Başarısız yenileme 15 dakika boyunca tekrarlanmaz.

### 2026-10-27 — Tek dosyadan widget kurma (.mxwidget)

- **Kısa tanıtım:** Bir `.mxwidget` dosyasını dashboard'a veya Widget Kütüphanesi'ne sürükleyerek ya da Finder'da çift tıklayarak kurabilirsin; kurulumdan önce katalogdaki widgetlarla aynı denetim ve izin onayı gösterilir. İmzalı katalogdaki bir paketin birebir aynısı güvenilir olarak kurulur, başka dosyalar geliştirici modunda topluluk uyarısıyla kurulur.
- **Durum:** Geliştirme sürümünde (v1.2.0 için hazırlanıyor); henüz yayımlanmadı.
- **Not:** İmzasız yerel dosya için geliştirici modu gerekir. `mxwidget pack` artık denetimden geçen klasörü `<kimlik>-<sürüm>.mxwidget` olarak paketler.

### 2026-10-26 — Widget kütüphanesi: katalog, güncelleme, topluluk ve geliştirici modu (v1.2.0, hazırlanıyor)

- **Kısa tanıtım:** Widget kütüphanesi imzalı bir katalogdan yeni widget paketleri listeler; paketleri kurabilir, yeni sürüm çıkınca izinleri yalnızca farkıyla gösteren onay ekranından güncelleyebilir ve gerekirse önceki sürüme geri alabilirsin. Topluluk widgetları herkese açık bir depo üzerinden önerilir, otomatik denetlenir ve iptal edilen paketler uygulamada nedeniyle birlikte işaretlenir. Geliştirici modu, kendi widgetını kurmadan önce aynı doğrulayıcıyla denemeni sağlar.
- **Durum:** Hazırlanıyor; v1.2.0 henüz yayımlanmadı. Katalog deposu da henüz oluşturulmadı ve hiçbir şey yayına alınmadı.
- **Not:** Bu giriş yayın duyurusu için kaynak notudur; katalog deposu, imza anahtarı ve sürüm yayını tamamlanmadan özellik yayımlanmış gibi anlatılmamalıdır.

### 2026-10-23 — Çentik bağlantısı stili ve genişliği

- **Kısa tanıtım:** Dashboard'u çentiğe bağlayan üst bölüm artık Ayarlar > Dynamic Island > Görünüm'den özelleştirilebiliyor: mevcut Klasik görünümün yanında Ada, Dalga, Kompakt, Kademeli ve Akışkan stilleri önizlemeli kutulardan seçilir; genişlik %0–%200 arasında kaydırıcıyla ayarlanır ve anında uygulanır.
- **Durum:** Geliştirme sürümünde; henüz yayımlanmadı.
- **Not:** Genişlik ayarı çentik üstündeki köprüyü ve omuzları birlikte ölçekler; çok dar ayarlarda köprü ince bir boyun olarak kalır ve köşelere küçük içe kıvrım eklenir. Köprü fiziksel çentikten dar olduğunda, siyah dışı panel renklerinde çentiğin kenarları görünebilir.

### 2026-10-23 — iOS tarzı widget boyutlandırma

- **Kısa tanıtım:** Dashboard'da bir widgetı boyutlandırırken içerik buzlu camın arkasında görünür kalır; sağ alttaki kavisli köşe tutamacı iki yönde, kenarlardaki ince tutamaçlar tek yönde boyut değiştirir. Sürüklerken ortada yeni boyut ve ızgara önizlemesi belirir; üstte kapat, boyut rozeti ve “Bitti” düğmesi bulunur.
- **Durum:** Geliştirme sürümünde; henüz yayımlanmadı.

### 2026-10-23 — Her widget için amacına özel detay sayfası

- **Kısa tanıtım:** Widget adına tıklayınca açılan detay penceresi artık her widgetın işine göre hazırlanıyor: Şimdi Çalıyor kapak, çalma konumu ve oynatma kontrolleri; Takvim günün akışı ve sıradaki etkinliğe kalan süre; Hatırlatıcılar gecikmiş/bugün/tarihsiz dağılımı; Cihaz Pilleri düşük pil eşikli grafik; GitHub Merkezi bekleyen iş karşılaştırması; Time Machine yedek yaşı ve eşikleri; Sıradaki Toplantı geri sayım ve katılım; Video İndirici aşamalar ve ilerleme; Sistem Kontrolleri, Kamera ve Çentik Gizleyici ise kendi kontrolleriyle açılır. Tüm detaylar aynı başlık, durum, içgörü ve ölçüm diliyle tutarlı görünür.
- **Durum:** Geliştirme sürümünde; henüz yayımlanmadı.
- **Not:** Grafikler yalnızca ölçülen anlık veriyi kullanır; geçmiş tutulmayan veriler için sahte zaman serisi çizilmez.

### 2026-10-23 — Widget detay penceresi sürüklenebilir

- **Kısa tanıtım:** Widget detay penceresi artık başlık, boşluk ve pasif alanlarından tutularak ekranda istenen yere taşınabiliyor; düğmeler ve listeler normal çalışmaya devam ediyor.
- **Durum:** Geliştirme sürümünde; henüz yayımlanmadı.

### 2026-10-21 — Dashboard açılırken Dynamic Island çakışmasının giderilmesi

- **Kısa tanıtım:** Medya kapsülü (Dynamic Island) açıkken dashboard açıldığında kapsül yumuşakça kaybolur; dashboard kapanınca geri gelir. İki yüzey artık çentikte üst üste binmez.
- **Durum:** `1.1.7 / 117` kararlı sürüm olarak 21 Ekim 2026’da yayımlandı.
- **Doğrulama:** Görünürlük kuralı ve kapsül/tutamaç gizleme için birim testleri eklendi; gerçek uygulamada kullanıcı tarafından kontrol edildi.

### 2026-10-21 — Hide Notch için menü çubuğu arka planı uyarısı

- **Kısa tanıtım:** macOS’te “Menü çubuğu arka planını göster” açıkken sistem kendi arka planını çentik şeridinin üstüne çizer. Hide Notch artık bu durumu algılar, widgetta “Menü arka planı açık” yazar ve tıklanınca Menü Çubuğu ayarlarını açar.
- **Durum:** `1.1.7 / 117` kararlı sürüm olarak 21 Ekim 2026’da yayımlandı.
- **Doğrulama:** Arka plan kapatıldığında çentiğin gizlendiği gerçek cihazda doğrulandı; durum geçişleri birim testiyle korunuyor.

### 2026-10-21 — Daha güvenli ayar yedeği içe aktarma

- **Kısa tanıtım:** Başka bir Mac’ten veya kişiden alınan ayar yedeği içe aktarılırken bozuk ya da geçersiz değerler atlanır ve kaç değerin atlandığı gösterilir. Yedek, uyanık tutma veya pano dışı bırakılan uygulama listelerini değiştirecekse MacMaxxing önce onay ister.
- **Durum:** `1.1.7 / 117` kararlı sürüm olarak 21 Ekim 2026’da yayımlandı.
- **Doğrulama:** Tür, aralık ve uygulama listesi değişikliği tespiti için birim testleri eklendi; tam test paketi hatasız geçti.

### 2026-10-13 — Derleme sonrası geçici Swift dosyalarının temizlenmesi

- **Kısa tanıtım:** Projenin derleme, test ve yeniden başlatma betikleri işlem sonunda MacMaxxing’e ait geçici Swift kaynaklarını temizler; geçici klasörde dosya kalabalığı birikmez.
- **Durum:** Geliştirme ortamında uygulandı; henüz yayımlanmadı.
- **Not:** Mevcut 450 dosya temizlendi. Başka projelerin kaynakları ve gerekli derleme önbellekleri korunur; etkin derleme/test varsa temizlik durdurulur.
- **Doğrulama:** Temizleyici ve sürüm paketleme için 10 test geçti; gerçek Swift derlemesiyle üretilen kaynakların temizlenmesi ve debug derlemesinden sonra artık dosya kalmaması doğrulandı.

### 2026-10-13 — Geliştirme testlerinden kalan ayar dosyalarının önlenmesi

- **Kısa tanıtım:** Uygulama ayarlarını sınayan geliştirme testleri artık ayarlarını bellekte tutar; kullanıcının ayar klasöründe binlerce boş test dosyası birikmez.
- **Durum:** Geliştirme ortamında uygulandı; henüz yayımlanmadı.
- **Not:** Mevcut 3.207 geçici test dosyası temizlendi, gerçek uygulama ayarları korundu. Yeni testlerin kalıcı ayar dosyası oluşturmasını yakalayan otomatik kontrol eklendi.
- **Doğrulama:** Uygulama testlerinde 554 test hatasız tamamlandı (bir test atlandı); testlerden sonra geçici ayar dosyası oluşmadığı doğrulandı.

### 2026-10-11 — Widgetları sürükleyerek daha kararlı boyutlandırma

- **Kısa tanıtım:** Widget boyutlandırırken sağ tutamaç yalnızca genişliği, alt tutamaç yalnızca yüksekliği değiştirir. Boyut sınırında küçük imleç hareketleri ileri-geri sıçramalara neden olmaz. Tutamaç yer değiştirse veya küçülse bile sürükleme takibi devam eder; köşe tutamacıyla iki boyut birlikte değiştirilebilir.
- **Durum:** Geliştirme sürümünde; henüz yayımlanmadı.
- **Doğrulama:** İlgili 32 test geçti. Gerçek pencereye gönderilen sürükleme olaylarıyla hareket takibi ve bırakma kontrol edildi; tüm desteklenen widget boyutları, 2×3 ve 2×4 dahil, gerçek dashboard ölçülerinde render edilerek incelendi.
- **Not:** Boyutlandırma desteklenen widget boyutlarına ve paneldeki kullanılabilir alana göre yapılır. Son seçim **Bitti** ile uygulanır; **İptal** ile önceki boyut korunur.

### 2026-10-11 — Dynamic Island için eşleşen kapanış animasyonu

- **Kısa tanıtım:** Dynamic Island seçiliyken dashboard, açılırkenki hareketin tersini aynı sürede kullanarak çentiğe doğru küçülür ve kapanır. Kapanırken yeniden açılırsa eski kapanış işlemi paneli gizlemez.
- **Durum:** Geliştirme sürümünde; henüz yayımlanmadı.
- **Doğrulama:** Gerçek pencerenin küçülerek kapanması ve kapanış sırasında yeniden açılması otomatik testlerle doğrulandı. Desteklenen dashboard boyutlarında üst kenar ve yatay merkez korunuyor. macOS hareket azaltma ayarı gözetilir.

### 2026-10-11 — Tam siyah ve yumuşak kenarlı Dynamic Island

- **Kısa tanıtım:** Üst kapsül tam siyah görünür; medya çubuğunun alt köşeleri daha yumuşaktır. Koyu katman açıkken siyah seçilen dashboard, cam yoğunluğundan etkilenmeden tam siyah kalır. Kapsül konumu ve boyutu, medya görünümü, çentik gizleme, açılış animasyonu ve işaretçiyle açılma/kapanma gecikmeleri Ayarlar’da Panel’in hemen altındaki **Dynamic Island** bölümünde bulunur.
- **Durum:** Geliştirme sürümünde; henüz yayımlanmadı.
- **Doğrulama:** İlgili 43 test geçti. Medya çubuğunun gerçek küçük, varsayılan, büyük ve geniş boyutları; boş ve dolu içerikleri, uzun başlıkları ve ayarların en küçük/varsayılan pencere görünümleri kontrol edildi.
- **Not:** Medya opaklığı %100 iken tam siyah görünür; kullanıcı daha saydam bir görünüm seçebilir.

### 2026-10-07 — Büyük dosyalarda daha az bellek ve okunabilir AI zaman çizgisi

- **Kısa tanıtım:** Güvenli Raf, dosyaları listelerken içeriklerini gereksiz yere yeniden oluşturmadan adlarını gösterir. Yakın zamanda yenilenen AI kotalarının etiketleri üst üste binmez. Pano görsellerinin çıktı boyutu, dosya tamamen oluşturulmadan sınırlandırılır.
- **Durum:** `1.1.7 / 117` yayın adayı; henüz yayımlanmadı.
- **Doğrulama:** Eski şifreli kayıt biçimi ve önceki sürümün okuyucusuyla uyumluluk korundu. 256 MiB sentetik dosyada listeleme tepe belleği yaklaşık %20 azaldı; içerik ve dosya izinleri değişmedi. Dolu, yükleniyor, kullanılamıyor ve uzun metinli AI görünümleri gerçek popup ölçülerinde kontrol edildi.
- **Sınır:** Büyük dosyanın şifresini çözmek hâlâ bellekte çalışır. Bu ölçüm düşük RAM’li cihaz veya macOS 14 kabulünün yerine geçmez.

### 2026-10-06 — Yayın adayı için küçük düzeltmeler
- **Kısa tanıtım:** Medya menüsündeki “Dashboard’u aç” komutu açık paneli kapatmaz. AI sağlayıcıları, hizmet adları korunarak uygulamaya ait sade harf işaretleriyle gösterilir. Gizlilik açıklaması pano geçmişinin kalıcı saklanmasını ve Güvenli Raf ile farkını açıklar.
- **Durum:** `1.1.7 / 117` yerel yayın adayında; henüz yayımlanmadı.
- **Sınır:** Temiz kurulum, gerçek güncelleme ve Touch ID kabulü ayrı kontrollerdir. Büyük kasa dosyalarının mevcut bellek maliyeti bu değişiklikle giderilmedi.

### 2026-10-03 — Bölgesel dillerde doğru metni gösterme
- **Kısa tanıtım:** Dil kaynak klasörünün büyük/küçük harf yazımı farklı olduğunda da Portekizce ve Çince seçimleri doğru metni gösterir; Türkçeye yanlış geri dönüş önlenir.
- **Durum:** `1.1.3 / 113` ön sürüm olarak yayımlandı; genel kararlı sürüm onayı değildir. Güncel indirme: https://github.com/aliozzkkan/homebrew-tap/releases/tag/v1.1.3
- **Doğrulama:** Küçük harfli bölgesel kaynak klasörleri ve dil seçimi için iki yeni regresyon; toplam 881 yerel test geçti. Yeni Xcode 26.3 seçimi eski GitHub derleyici çökmesini aştı; bu düzeltme sonraki CI turunda ayrıca denetlenir.

### 2026-10-03 — 1.1.2 ön sürüm yayını
- **Kısa tanıtım:** Pano, ekran görüntüsü erişim açıklamaları, kayıt korumaları ve çeviri iyileştirmelerini içeren 1.1.2 ön sürümü GitHub’da indirilebilir. Siteye yeni sürüm notları ve ayrı ön sürüm bağlantısı eklendi.
- **Durum:** `1.1.2 / 112` **ön sürüm olarak yayımlandı**; genel kararlı sürüm onayı değildir. Homebrew ve Sparkle kararlı kanalı 1.1.0’da kalır.
- **Sınır:** Developer ID imzası mevcut; Apple noter onayı henüz yok. Bu paket Güvenli Raf korumalı erişimini sağlayamıyor. Gerçek izin ve cihaz kabul kontrolleri ayrıca açık.
- **Bağlantılar:** https://github.com/aliozzkkan/homebrew-tap/releases/tag/v1.1.2 · https://macmaxxing.appnor.io

### 2026-10-03 — Hızlı kopyalama ve kapanışta geçmişi koruma
- **Kısa tanıtım:** Büyük metin ve dosya grupları arka planda hazırlanır. Hızlı kopyalamalarda sıra ve sabitlemeler korunur; geç gelen sonuç silinen kaydı geri getirmez. Ekran görüntüsü silinmeden önce geçmiş kaydı için yer ayrılır, normal kapanış bekleyen kayıtları bitirir.
- **Durum:** `1.1.2 / 112` geliştirme sürümünde doğrulandı; henüz yayımlanmadı.
- **Doğrulama:** Büyük pano, dolu işlem kuyruğu, eski geçmiş dosyaları, silme/temizleme ve biçimlendirmesiz yapıştırmada özgün panoyu koruma testleri geçti. macOS'un ham pano verisini tek parçada vermesi ve büyük TIFF üretimi için kalan bellek sınırları ayrıca açık.

### 2026-10-03 — Güvenli Raf notlarında son yazıyı koruma
- **Kısa tanıtım:** Yazarken şifreleme ve kayıt arka planda yapılır. Geciken okuma yeni yazıyı geri almaz; kilitlenme veya silme sırasında eski kayıt işi notu geri getirmez. Kayıt tamamlanamazsa önceki dosya korunur ve kapanışta yeniden deneme sunulur.
- **Durum:** `1.1.2 / 112` geliştirme sürümünde doğrulandı; henüz yayımlanmadı.
- **Doğrulama:** 11 test; hızlı düzenleme, disk/şifreleme hatası, kilitleme, silme, dışa aktarma, geç okuma ve üst üste yeniden yükleme. Bozuk metin boş editöre dönüşüp dosyanın üzerine yazılmaz. Gerçek Touch ID ve önceki anahtara erişim için uygun Mac imzalama profili hâlâ gereklidir.

### 2026-10-03 — Büyük Güvenli Raf içeriklerinde daha düşük bellek kullanımı
- **Kısa tanıtım:** Birden fazla büyük dosyanın listelenmesinde geçici bellek daha erken bırakılır. Görsel/PDF önizlemesi arka planda hazırlanır; yükleme sürerken durum gösterilir. Çok sayıda sürüklenen öğe sırayla ve sınırlı kuyrukla alınır.
- **Durum:** `1.1.2 / 112` geliştirme sürümünde; henüz yayımlanmadı.
- **Doğrulama:** Dört adet 64 MiB sentetik dosyanın listelenmesinde tepe bellek yaklaşık %31 azaldı, süre benzer kaldı; içerik ve şifreli dosyalar değişmedi. Tek büyük dosyanın bellek maliyeti devam ediyor; bu sonuç bütün cihazlarda aynı kazanç garantisi değildir.

### 2026-10-03 — Büyük ve hatalı yanıtları kontrollü işleme
- **Kısa tanıtım:** Güncelleme, hız testi, AI kullanım ve medya resmi yanıtları sınırı aşınca durdurulur. Bozuk AI yanıtı son geçerli bilgiyi silmez. Tekrarlayan izin hataları günlük dosyasını sürekli büyütmez; günlük yazımı arayüzü bekletmez.
- **Durum:** `1.1.2 / 112` geliştirme sürümünde doğrulandı; henüz yayımlanmadı.
- **Doğrulama:** Yanıt sınırı, gerçek ağ isteği iptali, geçersiz içerik, dosya okuma, günlük döndürme ve yazma hatası testleri geçti.

### 2026-10-03 — Desteklenen dillerde eksik metinleri tamamlama
- **Kısa tanıtım:** Eksik arayüz, renk, izin ve çoğul metinleri tamamlandı. Yeni not ve geçmiş hata açıklamaları da Türkçe dahil desteklenen 16 dilde sunulur.
- **Durum:** `1.1.2 / 112` geliştirme sürümünde; henüz yayımlanmadı.
- **Doğrulama:** 1786 mesaj ve 42 çoğul metin için sıkı denetim sıfır hata/sıfır uyarı verdi; işaretlenmemiş arayüz metni bulunmadı. Bütün dillerde gerçek kullanıcı etkileşimi ve dilsel kalite kabulü ayrıca yapılmalıdır.

### 2026-10-03 — Mobil video aktarımı başarısız olduğunda kaydı saklama
- **Kısa tanıtım:** Fotoğraflar izni verilmezse veya aktarım başarısız olursa videonun tek kopyası korunur. Bekleyen kayıtları yeniden aktarabilir veya paylaşabilirsin. Kamera hazırlığı arayüzden ayrı yürütülür.
- **Durum:** Depodaki mobil geliştirme hedefinde; henüz yayımlanmadı.
- **Doğrulama:** 38 dosya/kayıt koruma kontrolü ve iOS simülatör derlemesi geçti; kamerasız simülatör durumu açıldı. Fiziksel iPhone kaydı ve Fotoğraflar aktarımı kabulü tamamlanmadı.

Yeni kayıtlar buraya, en yeni tarih üstte olacak şekilde eklenir. Bir özellik yayımlandığında durumu ve doğrulanan sürüm numarası güncellenir.

### 2026-11-09 — Ada ana ekranında widget düğmeleri ve başlık tıklaması düzeltildi

- **Kısa tanıtım:** Ana sekmedeki widget karolarında düğmeler (ör. Uyanık Tut → Başlat, 1 sa) ve widget adına tıklayınca açılan detay penceresi yeniden çalışıyor. Sürükleyerek sıralama yalnızca düzenleme modunda etkin kalmaya devam ediyor.
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı. Kök neden: karo üzerindeki sürükleme jesti normal modda `GestureMask.none` ile bağlanıyordu; bu maske karo içindeki tüm alt jestleri (düğmeler dahil) de kapatıyordu. Artık `.subviews` kullanılıyor.
- **Doğrulama:** 2 yeni jest maskesi testi ve 15 ana düzen testi geçti. Gerçek ekranda debug `click` kancasıyla: "Uyanık Tut" başlığı doğru detayı açtı; "Başlat" uyku engelini oluşturdu (pmset'te "MacMaxxing Uyanik Tut"), "Oturumu bitir" kaldırdı. İlk denemede tek bir tıklama Video İndirici detayını açtı, tekrarında görülmedi; açıklanamadı.

### 2026-10-02 — Aşırı komut çıktısında beklemeyi sınırlama
- **Kısa tanıtım:** Sistem bilgisi ve bağlı araçlardan aşırı büyük yanıt geldiğinde işlem durdurulur; sürekli yanıt üreten komutlarda da iptal ve süre sınırı çalışır. Eksik kesilmiş yanıt başarı sayılmaz; normal bilgi alma ve kontroller korunur.
- **Durum:** `1.1.2 / 112` geliştirme sürümünde doğrulandı; henüz yayımlanmadı. Uygulama düzeni ve mevcut işlevler korunmuştur.
- **Doğrulama:** Yedi yeni test; tam sınır/tek bayt aşımı, 12 MB çıktı, sürekli/yavaş yanıt, iptalde işlemin gerçekten bitmesi, boş/yanlış sınır ve çok baytlı metin. Önceki büyük normal yanıt, hata kanalı ve alt sürecin açık tuttuğu çıktı testleri de geçti. Diğer ağ ve dosya okuma sınırları ayrı inceleme maddesinde açıktır.

### 2026-10-02 — Büyük pano geçmişini kaydedilebilir sınırda tutma
- **Kısa tanıtım:** Büyük içerikler kopyalandığında geçmişin toplam dosya boyutu da denetlenir. Önce en eski sabitlenmemiş kayıtlar ayrılır; sabitlenmiş kayıtlar ve yeni kopya korunur. İçerik sığmazsa panodaki içerik değişmez ve neden eklenemediği açıklanır. Geç hazırlanan eski görsel daha yeni kopyaları silemez.
- **Durum:** `1.1.2 / 112` geliştirme sürümünde doğrulandı; henüz yayımlanmadı. Pano görünümü ve mevcut kontroller korundu.
- **Doğrulama:** 17 yeni test; gerçek dosyaya kayıt/yeniden okuma, tam boyut sınırı, görsel/metin/dosya, sabitleme, geciken görsel, erişim kapalıyken bekleyen kopyalar ve temizleme kontrol edildi. Bekleyen içerik sınırı arayüzü değiştirmeden önce denetlenir; eski geçmiş okunduğunda sığmayan geçici kopya için uyarı gösterilir. Yeni açıklamalar Türkçe dahil 16 dilde mevcut. Büyük metin/ham pano maliyeti, eski kayıtların normalleştirilmesi ve içerik taşımayan bekleyen işlemlerin toplam sınırı için ayrıca çalışma sürüyor.

### 2026-10-02 — Ses işlemlerinde arayüzü ve doğru cihazı koruma
- **Kısa tanıtım:** Sony ses düğmelerinin ilk kullanımında ve ses çıkışı koptuğunda ses işlemleri arayüzü bekletmeden yürütülür. Geciken işlem başka bir çıkışın sesini değiştirmez; sürgüde son seçimin uygulanır ve eski okuma yeni seçimini geri almaz.
- **Durum:** `1.1.2 / 112` geliştirme sürümünde doğrulandı; henüz yayımlanmadı. Mevcut widget ve detay ekranı düzeni korundu.
- **Doğrulama:** 17 yeni test; yavaş okuma, hızlı düğme basışları, cihaz değişimi, güvenlik ayarını kapatma, kapanış, %0/%100 sınırları, kanal dengesi ve başarısız yazmada gerçek değeri gösterme kontrol edildi. Bu Mac'te yeni ses okuması önceki sistem okumasıyla aynı değeri verdi; kullanıcı ses ayarı değiştirilmedi. Gerçek Bluetooth/kulaklık ve farklı çıkış cihazları kabulü ayrıca açık.

### 2026-10-02 — Pano görsellerini sırayı ve silme işlemlerini koruyarak hazırlama
- **Kısa tanıtım:** Pano görselinin dönüştürülmesi ve kimlik hesabı arka planda yapılır. Geç hazırlanan görsel yeni kopyanın önüne geçmez; silinen veya temizlenen kayıt geç sonuçla geri gelmez. Bekleyen görsel sınırına ulaşıldığında mevcut pano ve önceki kayıtlar korunur, yeniden kopyalama gereği açıklanır.
- **Durum:** `1.1.2 / 112` geliştirme sürümünde doğrulandı; henüz yayımlanmadı. Mevcut pano görünümü ve kontrolleri korundu.
- **Doğrulama:** 14 yeni test; hızlı ardışık kopyalar, gizli içerik, silme/temizleme, sabitleme/sıralama, bekleyen görsel sınırı, kapanış kaydı ve gerçek TIFF kopyalama döngüsü. Ham pano verisinin alınması, metin/dosya işlemleri ve toplam geçmiş/bekleyen kayıt bütçesi için kalan ayrı inceleme maddeleri açık.

### 2026-10-02 — Kapanışta sistem ekran görüntüsü önizlemesini geri getirme
- **Kısa tanıtım:** MacMaxxing'in rafı sistem önizlemesinin yerini alırken uygulamayı normal biçimde kapatırsan, macOS ekran görüntüsü önizlemesi önceki ayarına döner. Uygulamayı yeniden açtığında raf tercihlerin korunur.
- **Durum:** `1.1.2 / 112` geliştirme sürümünde doğrulandı; henüz yayımlanmadı.
- **Doğrulama:** Önceden açık, kapalı veya varsayılan bırakılmış sistem ayarı, tekrar kapanış ve yeniden açılış sekiz testte kontrol edildi. Güncel uygulamada gerçek normal kapanış ve tekrar açılışta sistem ayarı ile raf tercihleri doğrulandı; mevcut ekran düzeni korundu.

### 2026-10-02 — İzin durumlarını doğru açıklama
- **Kısa tanıtım:** Ayarlar, Erişilebilirlik, mikrofon, konuşma tanıma ve ekran görüntüsü klasörünü de gösterir. Henüz sorulmamış izin, kullanıcı reddi ve sistem kısıtlaması ayrı anlaşılır. Ekran kaydı izni klasör erişimiyle karıştırılmaz; yeniden kontrol düğmesi gerçek klasörü de tekrar tarar. Pencere araması izinsizken sessizce boş görünmek yerine izin ayarlarına yönlendiren bir seçenek sunar.
- **Durum:** `1.1.2 / 112` geliştirme sürümünde; henüz yayımlanmadı. Mevcut Ayarlar ve komut listesi düzeni korundu.
- **Doğrulama:** İzin durumları, erişimin geri gelmesi/kaldırılması, iptal ve doğru ayarlar eylemi otomatik testlerde kontrol edildi. Teleprompter hata mesajları doğru MacMaxxing adını kullanır; sistem kısıtlamasında gereksiz izin yönlendirmesi yapılmaz. İzin merkezi metinleri 16 dilde tamamlandı; küçük ve varsayılan pencere, uzun klasör adı ve kaydırılan liste kontrol edildi. Canlı sistem izinleri ve cihaz kabulü ayrıca açıktır.

### 2026-10-02 — Yeniden adlandırılan ekran görüntülerini rafta tutma
- **Kısa tanıtım:** macOS’un ekran görüntüsü işareti bulunan görseller, adını değiştirdiğinde de rafta tanınır. İşaretleyip kaydetmek veya ayrı kopya oluşturmak bu işareti korur. İşaret bulunmadığında desteklenen dillerdeki ekran görüntüsü adları denetlenir.
- **Durum:** `1.1.2 / 112` geliştirme sürümünde doğrulandı; henüz yayımlanmadı. Mevcut görünüm ve kontroller korundu.
- **Doğrulama:** Gerçek macOS ekran görüntüsü, 16 dil için ad örnekleri, PNG/JPEG/HEIC/TIFF, T7 diskinde kayıt/kopyalama, normal fotoğrafları dışarıda tutma ve iptal/başarısız kayıt durumları kontrol edildi. Hem dosya işareti kaybolmuş hem de adı tamamen değiştirilmiş bir görselin kaynağı kesin belirlenemez.

### 2026-10-01 — Erişilemeyen ekran görüntüsü klasöründe geçmişi koruma
- **Kısa tanıtım:** Klasör erişimi kapalıysa veya ekran görüntülerinin bulunduğu disk bağlı değilse raf artık yanlış biçimde boş görünmez. Önceki kayıtlar korunur; detaylardan gerçek klasöre erişim verebilir veya yeniden deneyebilirsin. Erişim geri geldiğinde eski dosyalar yeni çekilmiş gibi topluca açılmaz.
- **Durum:** `1.1.2 / 112` geliştirme sürümünde; henüz yayımlanmadı.
- **Doğrulama:** Gerçek dosya izin reddi/geri kazanma, kayıp klasör, geciken tarama ve raf başlangıcı otomatik testlerde kontrol edildi. Durum görünümleri tüm widget boyutlarında, normal ve büyük yazıyla; detay penceresi dolu, boş, yükleniyor, erişilemiyor ve uzun klasör adı durumlarında render edildi. Canlı macOS izin pencereleri kabulü ayrıca açıktır.

### 2026-10-01 — Ekran görüntülerini daha güvenli kopyalama ve işaretleme
- **Kısa tanıtım:** Görsel kopyalama, metin okuma ve işaretleme aynı klasör erişimini kullanır. HEIC görseller işaretlenirken dosya biçimini korur; yavaş bir kopyalama yeni pano içeriğini, yavaş bir kayıt da yeni çizimleri ezmez. Dar önizleme penceresinde tüm işaretleme düğmeleri görünür kalır.
- **Durum:** `1.1.2 / 112` geliştirme sürümünde; henüz yayımlanmadı.
- **Doğrulama:** Gerçek HEIC/PNG/JPEG/TIFF dosyaları, erişim reddi ve gecikmeli işlemler otomatik testlerde; önizleme iki gerçek pencere ölçüsünde beş farklı durumda kontrol edildi. Canlı macOS izin pencereleri ve temiz kurulum kabulü ayrıca açıktır.

### 2026-09-22 — Hazır ilk kurulum düzeni
- **Kısa tanıtım:** İlk kurulumda kapsül medya alanı açık gelir; iki sayfalı dashboard düzeni, widget boyutları, renkler ve kullanım tercihleri hazır yüklenir. Mevcut kullanıcıların kayıtlı ayarları korunur.
- **Durum:** Geliştirme sürümünde; henüz yayımlanmadı.
- **Not:** Başlangıç profili 22 Eylül'deki mevcut kullanım düzeninden alınmıştır. Kişisel içerik, hesap ve cihaz bağlantıları aktarılmaz; gerekli sistem izinleri yeni kullanıcı tarafından verilir.

### 2026-09-22 — Dashboard pencerelerinin üstünde açılan araçlar
- **Kısa tanıtım:** Quick Notes, komut araması, ayarlar ve diğer araç pencereleri artık açık dashboard panelinin üzerinde görünür ve kullanılabilir.
- **Durum:** Geliştirme sürümünde; henüz yayımlanmadı.

### 2026-09-22 — Sayfa göstergesi için güvenli alt alan
- **Kısa tanıtım:** Dashboard sayfa göstergesi artık widgetların altında kendine ayrılan, ortalanmış bir alanda. Widget yazılarıyla çakışmaz; kısa aralık ve geniş tıklama alanıyla sayfa seçimi daha rahattır.
- **Durum:** Geliştirme sürümünde; henüz yayımlanmadı.
- **Doğrulama:** Desteklenen tüm panel ölçülerinde 2 ve 8 sayfalı alt alan render edildi. Tek sayfada ek boşluk oluşmaz; widget ölçüleri korunur.

### 2026-09-22 — Daha kontrollü widget boyutlandırma
- **Kısa tanıtım:** Widget boyutlandırma için belirgin kenar ve köşe tutamaçları eklendi. Düzenleme sırasında sayfa geçişi kilitlenir; fareyi bıraktığında düzenleme açık kalır. Bitti/Enter ile kaydedebilir, Escape ile vazgeçebilirsin.
- **Durum:** Geliştirme sürümünde; henüz yayımlanmadı.
- **Doğrulama:** Sayfa kilidi ve iptal canlı uygulamada; boyut hesaplama ve güvenli yerleşim otomatik testlerde doğrulandı. 13 boyutta kontroller render edildi. Son sürümde fiziksel trackpad ile uçtan uca sürükleme doğrulaması tamamlanmadı. Ayrıntılar: `docs/qa/WIDGET_BOYUTLANDIRMA_2026-09-22.md`.

### 2026-09-21 — Uygulama boyunca ortak pencere tasarımı
- **Kısa tanıtım:** Notlar, kısa metinler, komutlar ve diğer araç pencereleri artık widget detaylarıyla uyumlu, yuvarlatılmış bir tasarım sunuyor. Boş alanlardan doğrudan, kontrollerin üzerinden ise Option ile sürükleyerek pencereleri taşıyabilirsin.
- **Durum:** Geliştirme sürümünde; henüz yayımlanmadı.
- **Not:** Dosya seçimi ve macOS izin ekranları sistem görünümünü korur.

### 2026-09-21 — Daha sade görünüm ayarları
- **Kısa tanıtım:** Konum, kapsül boyutu ve genişlik kaydırıcılarının altındaki yoğun kademe çizgileri kaldırıldı. Hassas ayarlar korunurken daha temiz bir görünüm sunuluyor.
- **Durum:** Geliştirme sürümünde; henüz yayımlanmadı.

### 2026-09-21 — Sistem sağlığı uyarıları
- **Kısa tanıtım:** İstersen uzun süren yüksek işlemci ve bellek kullanımı, azalan disk alanı ve ciddi ısınma için bildirim alabilirsin.
- **Durum:** Geliştirme sürümünde.

### 2026-09-21 — Gelişmiş pano
- **Kısa tanıtım:** Önemli pano öğelerini sabitleyebilir, panoyu seçtiğin süre sonunda temizleyebilir ve metni biçimlendirme olmadan yapıştırabilirsin.
- **Durum:** Geliştirme sürümünde.
- **Not:** Biçimlendirmesiz yapıştırma Erişilebilirlik izni gerektirir.

### 2026-09-21 — Metin ve bağlantı rafı
- **Kısa tanıtım:** File Shelf artık dosyaların yanında panodaki metin ve bağlantıları da saklar; en son eklediklerine önce ulaşabilirsin.
- **Durum:** Geliştirme sürümünde.

### 2026-09-21 — Hızlı Notlar
- **Kısa tanıtım:** Sekmeli notlarını otomatik kaydedebilir, Markdown önizlemesinde okuyabilir ve dosya olarak dışa aktarabilirsin.
- **Durum:** Geliştirme sürümünde.

### 2026-09-21 — Yerel sunucuyu durdurma
- **Kısa tanıtım:** Yerel Sunucular ayrıntısında kendi açtığın bir işlemi, portu yeniden doğrulayıp onay verdikten sonra durdurabilirsin.
- **Durum:** Geliştirme sürümünde.

### 2026-09-21 — Genişletilmiş komut araması
- **Kısa tanıtım:** Komut aramasında uygulamaları, erişim izni varsa pencereleri, kaydettiğin kısa metinleri bulabilir ve basit hesaplar yapabilirsin.
- **Durum:** Geliştirme sürümünde.

### 2026-09-21 — Hızlı ses çıkışı seçimi
- **Kısa tanıtım:** Hoparlör veya kulaklık çıkışını komut aramasından değiştirebilir; ayrı bir ses cihazı kopunca sesin otomatik düşmesini açabilirsin.
- **Durum:** Geliştirme sürümünde.

### 2026-09-21 — Ayar yedeği
- **Kısa tanıtım:** Görünüm ve widget düzenini dosyaya aktararak başka bir Mac'e taşıyabilirsin.
- **Durum:** Geliştirme sürümünde.
- **Not:** Hesap bilgileri ve geçmiş yedeğe eklenmez.

### 2026-09-21 — Daha akıcı sayfa ve widget işlemleri
- **Kısa tanıtım:** Boş sayfa oluştururken ve widget kütüphanesini açarken arayüzü bekleten gereksiz sistem sorguları kaldırıldı. Ayar değişiklikleri sırasında kapalı kütüphanenin önizlemeleri de boş yere yenilenmiyor.
- **Durum:** Yerel geliştirme sürümünde doğrulandı; henüz yayımlanmadı.
- **Doğrulama:** Canlı sayfa oluşturma, widget ekleme/kaldırma ve kütüphane açılışı kontrol edildi; otomatik performans testleri eklendi. Ayrıntılar: `docs/qa/PERFORMANS_DENETIMI_2026-09-21.md`.

### 2026-09-30 — Ekran görüntülerini daha güvenilir silme
- **Kısa tanıtım:** Ekran görüntüleri artık Finder'ın kullandığı macOS yöntemiyle Çöp Sepeti'ne taşınıyor. Taşıma hatası yanlış biçimde “Masaüstü izni kapalı” diye gösterilmiyor; gerçek hata ve Finder'da dosyayı gösterme seçeneği sunuluyor. Liste yalnızca taşıma doğrulandıktan sonra güncelleniyor. Erişim sorunu sürerse dosyanın gerçek klasörünü sistem seçim penceresinden yetkilendirip işlemi yeniden deneyebilirsin; seçilen klasörün erişim kaydı saklanır. Geliştirme derlemesi kurulu uygulamanın imzasını korur.
- **Durum:** Yerel geliştirme sürümünde; henüz yayımlanmadı.
- **Doğrulama:** Gerçek bir geçici dosyanın Çöp Sepeti'ne taşınması, eksik dosya, erişim hatası, klasör erişim kaydı ve iptal davranışı dahil 16 otomatik test geçti. Masaüstü için canlı erişim onayı kullanıcı seçimi gerektirir.

### 2026-09-30 — Geçmiş kayıtlarını daha güvenilir koruma
- **Kısa tanıtım:** Tekrarlı geçmiş kayıtları uygulamayı çökertmeden açılır; en yeni kayıt ve ona ait içerik korunur. Farklı pano görselleri tüm içerikleriyle karşılaştırılır; eski görsel kayıtlarının sabitlemeleri korunur. Erişimi geçici olarak kapanan veya diski bağlantısız olan ekran görüntüleri geçmişten silinmez. Yoğun hata çıktısı veren yardımcı komutlar artık bu nedenle takılmaz.
- **Durum:** Yerel geliştirme sürümünde; henüz yayımlanmadı.
- **Doğrulama:** Tekrarlı kimlik ve dosya yolları, en yeni pano içeriği, eski görsel kimliği ve sabitleme aktarımı, erişim reddi/bağlantısız disk, yoğun komut hata çıktısı ve açık kalan alt işlem çıktısı için otomatik regresyon testleri geçti.

### 2026-10-01 — Güvenli Raf panosunu güvenilir temizleme
- **Kısa tanıtım:** Güvenli Raf'tan kopyaladığın metin, düz metin olarak yapıştırdıktan sonra da raf kilitlenince panodan temizlenir. Kilitlenmiş metin bekleyen bir işlemle yeniden panoya dönmez; sonradan kopyaladığın başka içerik korunur.
- **Durum:** `1.1.2` geliştirme sürümünde doğrulandı; henüz yayımlanmadı.
- **Doğrulama:** Yapıştırma sonrası kilitleme, yapıştırma beklerken kilitleme ve yeni kopyayı koruma testleri geçti.

### 2026-10-01 — Dosya ve ses işlemlerinde daha akıcı kullanım
- **Kısa tanıtım:** Ses komutları arayüzü bekletmeden sırayla uygulanır. Teleprompter dosyası yüklenirken yaptığın yeni düzenleme korunur; önce seçtiğin yavaş dosya daha sonra seçtiğin dosyanın üstüne yazmaz. Ekran görüntülerinin küçük resimleri ve önizlemeleri arka planda hazırlanır; işaretleme kaydı başarısız olursa nedeni gösterilir.
- **Durum:** `1.1.2` geliştirme sürümünde doğrulandı; henüz yayımlanmadı.
- **Doğrulama:** İlgili 90 test geçti; gerçek ölçülü raf, önizleme ve teleprompter görüntüleri kontrol edildi. Teleprompter dosyaları için 32 MB güvenli okuma sınırı uygulanır.

### 2026-10-01 — Video motorunu daha güvenilir hazırlama
- **Kısa tanıtım:** Video motoru kurulurken gereğinden büyük indirmeler durdurulur. Motor dosyası ve güvenlik doğrulaması aynı sürümden alınır; arşiv hazırlığı sınırsız beklemez ve başarısız hazırlığın geçici dosyaları temizlenir.
- **Durum:** `1.1.2` geliştirme sürümünde; henüz yayımlanmadı.
- **Doğrulama:** Bildirilen ve gerçek indirme boyutu sınırları, güvenli yönlendirme ve gerçek HTTPS yanıtı kontrolü geçti.

### 2026-10-01 — Yarım kalan kasa aktarımlarını temizleme
- **Kısa tanıtım:** Güvenli Raf'tan dosya çıkarırken uygulama beklenmedik biçimde kapanırsa yarım kalan şifresiz geçici dosya sonraki açılışta temizlenir. Mevcut hedef dosyan ve diğer dosyaların korunur. Klasöre erişilemiyorsa kurtarma kaydı saklanır ve sonraki denemede kullanılır.
- **Durum:** `1.1.2` geliştirme sürümünde doğrulandı; henüz yayımlanmadı.
- **Doğrulama:** Gerçek zorla kapatma denemesi, devam eden aktarıma dokunmama, erişimi kapanan/taşınan klasörde yeniden deneme ve yavaş hazırlık sırasında kilitleme kontrolleri geçti.

### 2026-10-01 — Geçmiş için güvenli kurtarma kopyası
- **Kısa tanıtım:** Bozuk bir geçmiş öğesi diğer okunabilir kayıtları kaybettirmez. Özgün bozuk dosya, yeni kayıt öncesinde ayrı bir kurtarma kopyasında saklanır. Geçmiş okunamaz veya kaydedilemezse sorun açıklanır; aynı hata peş peşe gösterilmez.
- **Durum:** `1.1.2` geliştirme sürümünde doğrulandı; henüz yayımlanmadı.
- **Doğrulama:** Özgün dosyanın birebir korunması, sağlam kayıtları kurtarma, erişim hatasında mevcut içeriği koruma ve özel dosya izinleri test edildi. Uyarılar uzun metinle mevcut pencere tasarımında kontrol edildi; yeni açıklamalar 16 dilde eklendi.

### 2026-10-01 — Geçmişi bekletmeden kaydetme ve yeniden deneme
- **Kısa tanıtım:** Büyük pano geçmişi arka planda açılır ve kaydedilir. Geçmişe erişim geçici olarak kapanırsa yeni kopyalamalar, silmeler ve temizlemeler eski kayıtlarla doğru sırada birleştirilir; erişim geri geldiğinde kayıt kendiliğinden yeniden denenir. Pano ve ekran görüntüsü kayıtları birbirini silmez. Normal kapanış bekleyen kaydı tamamlar; başarısızlık sürerse yeniden deneme veya kapanıştan vazgeçme seçeneği sunulur.
- **Durum:** `1.1.2` geliştirme sürümünde doğrulandı; henüz yayımlanmadı.
- **Doğrulama:** Yavaş okuma/yazma sırasında arayüzün çalışması, izin geri gelince otomatik kayıt, geç gelen yüklemenin temizlenen öğeleri geri getirmemesi ve sabitlemeleri koruma için 14 yeni test geçti. Gerçek geçici klasör erişim hatası ve yaklaşık 45 MB geçmiş dosyasıyla deneme yapıldı; kapanış uyarısı ortak pencere tasarımında kontrol edildi.

### 2026-10-01 — Not ve raf kayıtlarını bozulmaya karşı koruma
- **Kısa tanıtım:** Dosya Rafı, Hızlı Notlar ve Kısa Metinler'de tek bozuk öğe diğer okunabilir içerikleri kaybettirmez. Özgün kayıt özel izinli bir kurtarma kopyasında korunur. Bu kopya oluşturulamazsa yeni düzenleme veya temizleme eski kaydı ezmez; kaydedilemeyen değişiklikler açıklanır. Kurtarılan notu açmak otomatik kayıt başlatmaz, normal düzenleme ve otomatik kayıt davranışı korunur.
- **Durum:** `1.1.2` geliştirme sürümünde doğrulandı; henüz yayımlanmadı.
- **Doğrulama:** Dokuz yeni test; bozuk kardeş kayıt, özgün baytları koruma, erişilemeyen kurtarma klasörü, yeniden deneme, tekrarlı not kimlikleri ve gerçek not/kısa metin editöründe düzenleme kontrolleri geçti. Yeni açıklamalar 16 dilde eklendi; mevcut pencere görünümü korundu.

### 2026-10-01 — İptal edilen indirmeyi gerçekten durdurma
- **Kısa tanıtım:** İndirme iptal edildiğinde indirme ve dönüştürme işlemleri durmadan “boşta” gösterilmez. Geçici dosyalar işlem durduktan sonra temizlenir; tamamlanmış dosyalar ve diğer dosyalar korunur. Yeni indirme önceki işlemin temizliğini bekler.
- **Durum:** `1.1.2` geliştirme sürümünde doğrulandı; henüz yayımlanmadı.
- **Doğrulama:** Durma isteğini kabul etmeyen indirme ve dönüştürücü, geciken hazırlık, yeni indirmeye geçiş ve erişim hatası testleri geçti. Kurulu gerçek motorla yerel HTTP denemesinde iptal sonrası çalışan deneme işlemi veya geçici klasör kalmadı; tamamlanmış dosya korundu.

### 2026-10-01 — Tek bozuk kasa kaydında sağlam içerikleri açma
- **Kısa tanıtım:** Güvenli Raf'taki tek bozuk veya erişilemeyen öğe diğer sağlam içerikleri engellemez. Okunamayan şifreli dosyalar silinmez ve sorun açıklanır. Erişim düzeltildiğinde veya sağlam yedek geri konduğunda “Yeniden dene” ile tekrar yüklenir. Yeni not düzenlemeleri ve kilitleme davranışı korunur.
- **Durum:** `1.1.2` geliştirme sürümünde doğrulandı; henüz yayımlanmadı. Gerçek Touch ID/parola ve yayın paketi doğrulaması ayrıca bekliyor.
- **Doğrulama:** 13 yeni test; sağlam kardeşleri açma, özgün şifreli baytları koruma, yanlış anahtar/kasa doğrulamasını reddetme, erişim hatası, büyük kayıt sınırı, yeniden deneme sırasında yeni not ve düzenlemeleri koruma, kilitleme ve iptal kontrolleri geçti. Mevcut küçük detay yüzeyi ve ortak uyarı kontrol edildi; yeni açıklamalar 16 dilde eklendi.

### 2026-10-01 — Yeniden başlatılan hız testini koruma
- **Kısa tanıtım:** İptal edilen eski hız testinin geç gelen ilerlemesi, hatası veya sonucu yeni testi değiştirmez. Son başarılı ölçüm yeni test başarısız olduğunda korunur. İptal ve yeniden başlatma mevcut kontrollerle çalışır.
- **Durum:** `1.1.2` geliştirme sürümünde doğrulandı; henüz yayımlanmadı.
- **Doğrulama:** 10 yeni test; geç gelen ilerleme/hata/başarı, iptal bildirimi, aynı anda yeniden başlatma, son ölçümün diskte korunması ve geçersiz ölçüm/önbellek kontrolleri geçti. Denemelerde kontrollü ölçüm motoru kullanıldı; gerçek internet servislerinin tüm koşulları denenmiş sayılmaz.

### 2026-10-01 — İndirme başarısını son dosyayla doğrulama
- **Kısa tanıtım:** Video İndirici, son dosya İndirilenler içinde okunabilir ve dolu olarak doğrulanmadan “kaydedildi” göstermez. Eksik, boş veya yalnızca geçici dosya üreten işlerde mevcut hata durumu üzerinden açıklama görünür. Tamamlanmış dosyalar korunur; iptal edilen eski doğrulama yeni indirmeyi değiştirmez.
- **Durum:** `1.1.2` geliştirme sürümünde doğrulandı; henüz yayımlanmadı. Mevcut görünüm ve kontroller korundu.
- **Doğrulama:** Dokuz yeni test; son dosya, geçici/eksik/boş dosya, yanlış hedef, erişim hatası ve geciken doğrulama kontrolleri geçti. Kurulu gerçek indirme motoruyla yerel HTTP denemesinde yeni ve zaten mevcut dosya doğrulandı; iptal sonrası deneme işlemi/geçici klasör kalmadı. Widgetın 12 boyutu ve iki metin ölçeği render edildi. Bu deneme gerçek uzak video sitesi veya oynatılabilir MP3 dönüşümü doğrulaması değildir.

- 3 Ekim 2026 — 1.1.3 ön sürüm: Sitedeki ana indirme alanı artık doğrudan 1.1.3 ön sürüm DMG’sini sunar. Kararlı 1.1.0 ve Homebrew seçenekleri ayrıca korunur; yeni paketin noter onayı ve Güvenli Raf sınırları aynı alanda açıklanır.

- 3 Ekim 2026 — 1.1.5 (kararlı sürüm yayımlandı): Ekran görüntüsü detayında klasör erişimi yoksa silme ve Finder seçenekleri kaybolmaz; erişim vererek yeniden deneme yolu açık kalır. Yeni pakete Güvenli Raf için uygun Mac imzalama profili eklendi. Apple noter onaylı paket Homebrew ve uygulama içi güncelleme kanalında sunulur.

- 3 Ekim 2026 — 1.1.6 (kararlı sürüm): Widget başlıkları ve kart içindeki düğmeler, basılı tutarak boyutlandırma hareketi tarafından engellenmeden tıklanabilir. Boş alanda uzun basarak boyutlandırma korunur; tıklama sırasında gelen dashboard yenilemeleri bırakma sonrasına ertelenir. Gerçek fare olaylarıyla doğrulandı.

### 2026-10-06 — Görsellerle lansman ve beş dilde kullanım rehberi
- **Kısa tanıtım:** MacMaxxing’in 15 öne çıkan özelliği gerçek uygulama görünümleriyle anlatılıyor. Türkçe ve İngilizce paylaşım görselleri, hazır Twitter/X zincirleri ve kopyalanabilir metin galerisi hazırlandı. Kapsamlı GitHub README artık İngilizce, Türkçe, Almanca, Fransızca ve İspanyolca okunabiliyor; kurulum, kullanım ve gizlilik açıklamaları içeriyor.
- **Durum:** Lansman ve belge hazırlığı tamamlandı; henüz paylaşılmadı. İndirme hedefi yayımlanmış `1.1.6`; `1.1.7` kaynaklarından alınan örnek veri görünümleri ayrıca etiketlendi.
- **Doğrulama:** 32 paylaşım görseli, iki dilde 34 gönderinin karakter sınırları, beş README’nin görselleri ve bağlantıları kontrol edildi. Uygulamanın ilgili 48 görünüm testi geçti; galeri telefon ve masaüstü genişliklerinde incelendi.

### 2026-10-10 — Ekran görüntüsü önizlemesinden silme
- **Kısa tanıtım:** Önizlemedeki çöp kutusu düğmesi, macOS'un ilk taşıma yöntemlerine izin vermediği durumda Finder üzerinden yeniden dener. Başarılı silmede görüntü Çöp Sepeti'ne taşınır, önizleme kapanır ve raf güncellenir; taşıma başarısızsa mevcut erişim uyarısı korunur.
- **Durum:** `1.1.7` geliştirme sürümünde doğrulandı; henüz yayımlanmadı.
- **Doğrulama:** Silme, klasör erişimi ve geçmiş kaydıyla ilgili 25 test geçti. Çalışan uygulamada yalnızca deneme için oluşturulan görsel önizleme düğmesiyle silindi; masaüstünden ve raftan kaldırıldığı, önizlemenin kapandığı ve mevcut iki ekran görüntüsünün yerinde kaldığı doğrulandı.

### 2026-10-10 — Uyarıların önizlemenin arkasında kalmasını önleme
- **Kısa tanıtım:** Uygulama uyarıları ve hata mesajları, açık önizleme ve diğer MacMaxxing pencerelerinin üstünde gösterilir. Dosya açma/kaydetme ve ekran görüntüsü klasörüne erişim pencereleri de aynı sıralamayı kullanır. Uyarı başlığından sürüklenebilir, düğmeleriyle veya Escape tuşuyla kapatılabilir; kapanınca diğer pencerelerin önceki üstte kalma davranışı geri gelir.
- **Durum:** `1.1.7` geliştirme sürümünde doğrulandı; henüz yayımlanmadı.
- **Doğrulama:** Ortak pencere, önizleme yerleşimi ve video indirme kontrollerindeki 21 test geçti. Gerçek uygulamada deneme önizlemesi açıkken hata uyarısının tamamen üstte görünmesi, başlıktan sürüklenmesi, gerçek fare tıklaması ve Escape ile kapanması doğrulandı. Yalnızca bu kontrol için oluşturulan deneme dosyaları kullanıldı.

### 2026-10-10 — Ekran görüntüsü silme hatasında dosyayı yerinde koruma

- **Kısa tanıtım:** İzin verilmeyen bir ekran görüntüsünü silme denemesi artık dosyayı geçici bir klasöre taşımaya çalışmaz. Dosya özgün yerinde kalır; gereken klasör erişimi uygulamanın erişim penceresinden verilebilir.
- **Durum:** `1.1.7 / 117` geliştirme sürümünde; henüz yayımlanmadı.
- **Not:** Önceki özel dosya adı çözümü yeni alınan gerçek görüntülerde sorunu gidermediği için kaldırıldı. macOS’un reddettiği klasör erişimi kullanıcı izni gerektirir; başarılı otomatik silme bütün durumlarda doğrulanmış değildir.

### 2026-10-10 — Ekran görüntüsü klasörüne doğrudan erişim verme

- **Kısa tanıtım:** Ayarlar > İzinler bölümündeki ekran görüntüsü klasörü satırından “Klasörü seç” ile macOS klasör erişimi verilebilir; bunun için önce silme hatası oluşması gerekmez.
- **Durum:** `1.1.7 / 117` geliştirme sürümünde; henüz yayımlanmadı.
- **Doğrulama:** İzin satırı en küçük ve varsayılan Ayarlar boyutunda görüntülendi; 27 ilgili test geçti. Kullanıcının onayıyla Masaüstü erişimi verildi; gerçek ekran görüntüsünün dosya özellikleri korunarak oluşturulan deneme kopyaları, izin sonrası ve uygulama yeniden açıldıktan sonra önizlemeden uyarısız Çöp Sepeti’ne taşındı. Her iki işlemde de birincil macOS taşıma yöntemi başarılı oldu.

### 2026-10-10 — İzinler ekranından yönlendirmeli erişim

- **Kısa tanıtım:** Ayarlar > İzinler, her erişimin ne için kullanıldığını ve mevcut durumunu gösterir. İlk kez istenecek izinlerde “İzin iste”, Sistem Ayarları'ndan yönetilecek izinlerde “Ayarları aç”, ekran görüntüsü klasöründe ise “Erişim Ver” düğmesi sunulur. Klasör yolu görünür; macOS'un son erişim onayını kullanıcı verir.
- **Kullanıcı faydası:** Sistem Ayarları'ndan uygulamaya dönünce durum yenilenir. “İzinleri tekrar kontrol et” yeni izin istemeden durumları kontrol eder. Klasörün okunabilmesi, silme erişiminin de verilmiş olduğu şeklinde gösterilmez.
- **Durum:** `1.1.7 / 117` geliştirme sürümünde; henüz yayımlanmadı.
- **Doğrulama:** 15 ilgili test geçti. En küçük ve varsayılan Ayarlar boyutları Türkçe, İngilizce, Almanca ve Arapça; boş, hazır ve uzun hata açıklamalı içeriklerle kontrol edildi. Yeni açıklama ve düğmelerin 16 desteklenen dilde çevirisi doğrulandı. Güncel uygulamada klasör seçicisinin Masaüstü yolunu açması, izin kontrolünün yeni onay istememesi ve Sistem Ayarları yönlendirmesi doğrulandı; mevcut izinler değiştirilmedi.

### 2026-10-12 — Duvar kâğıdı değişince çentik gizlemeyi koruma (ilk deneme)

- **Sonraki kontrol:** Gerçek macOS duvar kâğıdı seçiminde eski resmi geri getirebildiği görüldü. Bu yaklaşım aynı gün aşağıdaki bağımsız şerit yöntemiyle değiştirildi.

- **Kısa tanıtım:** Hide Notch açıkken uygulama duvar kâğıdı değişikliklerini düzenli kontrol ederek siyah üst şeridi yeni resme uygular. Özellik kapatıldığında son seçilen resmin şeritsiz kopyası geri gelir. Resim hazırlanırken başka bir duvar kâğıdı seçilirse eski işlem sonucu uygulanmaz.
- **Durum:** `1.1.7` geliştirme sürümünde; henüz yayımlanmadı.
- **Doğrulama:** İki otomatik test geçti; yeni resme geçiş, son resme dönüş, kapalıyken değişikliklere dokunmama, işlem sırasında resim değiştirme ve siyah şerit çizimi deneme resimleriyle doğrulandı. Gerçek masaüstünde manuel duvar kâğıdı değişimi ayrıca denenmedi.

### 2026-10-12 — Duvar kâğıdından bağımsız çentik gizleme

- **Kısa tanıtım:** Hide Notch artık duvar kâğıdını işlemek yerine menü çubuğunun arkasında sabit siyah şerit gösterir. Resim değişiklikleri ve açıp kapatma işlemleri duvar kâğıdını değiştirmez. Menü tıklamaları geçer; şerit odak almaz. Ekran ölçüsü değiştiğinde konumu güncellenir.
- **Geçiş:** Eski yöntemin işlenmiş resmi hâlâ seçiliyse yalnızca ilk geçişte onun saklanan şeritsiz kopyası geri yüklenir. Yeni seçilmiş veya dinamik duvar kâğıdı bu geçişte değiştirilmez.
- **Durum:** `1.1.7` geliştirme sürümünde; henüz yayımlanmadı.
- **Doğrulama:** Beş otomatik test geçti; duvar kâğıdına yazmama, açıp kapatma, tek seferlik eski resim geçişi, ekran bağlantısı ve gerçek üst kenar yerleşimi kontrol edildi. Kullanıcı, düzeltilen deneme şeridinin konumunu ve menülerin okunabilirliğini gerçek ekranında doğruladı. Güncel uygulama açıkken Sonoma ve Sequoia seçimlerinin korunması Sistem Ayarları’nda kontrol edildi; uygulamanın siyah şeridi ayrıca görüntülendi. Sonunda önceki resmin şeritsiz kopyasına geçiş ve güncel uygulamanın yeniden açılması doğrulandı.

### 2026-11-02 — Dosya Rafı: sürükle-bırak çıkışı ve dosya işlemleri

- **Kısa tanıtım:** Raftaki dosyaları Finder'a veya başka uygulamalara sürükleyebilirsin. Dosyaya sağ tıklayınca (veya detayda birkaç dosya seçince) Zip'le, görseli JPG/PNG'ye dönüştür, videoyu sıkıştır, görsel ve PDF'leri tek PDF'te birleştir ve AirDrop ile gönder işlemleri çıkar. Her şey Mac'inde çalışır; sonuçlar kaynağın yanına kaydedilir, rafa eklenir ve hiçbir dosyanın üzerine yazılmaz. Uzun işlerde ilerleme görünür ve işlem iptal edilebilir.
- **Durum:** Dosya Rafı paketi `2.2.0`; geliştirme sürümünde, henüz yayımlanmadı.
- **Doğrulama:** Zip, görsel dönüştürme, PDF birleştirme ve video sıkıştırma için geçici deneme dosyalarıyla otomatik testler yazıldı. Gerçek Finder'a sürükleme ve gerçek AirDrop gönderimi elle denenmedi.

### 2026-11-02 — Yeni widgetlar: Hava Durumu ve Odak Zamanlayıcı

- **Kısa tanıtım:** Hava Durumu widgetı bulunduğun yerin anlık sıcaklığını, hissedilen sıcaklığı, rüzgâr ve nemi ile sonraki 12 saatin tahminini gösterir; konum izni vermek istemezsen ayarlardan bir şehir yazabilirsin ve °C/°F seçebilirsin. Odak Zamanlayıcı widgetı Pomodoro düzeniyle odak ve mola sürelerini yönetir; panel kapalıyken de çalışır, çentikte canlı geri sayım gösterir, faz bitince bildirim gönderir ve detayda bugünkü seansların saat başına dağılımını gösterir.
- **Durum:** İki paket de `1.0.0`; Widget Kütüphanesi'nden eklenir (varsayılan kurulumda gelmez), geliştirme sürümünde, henüz yayımlanmadı.
- **Doğrulama:** Hava kodu eşlemesi, önbellek ve hata durumları ile zamanlayıcı durum makinesi için otomatik testler yazıldı; tüm boyutlar ve detay sayfaları gerçek ölçülerde render testine alındı. Gerçek konum izni penceresi ve Open-Meteo'dan canlı veri elle denenmedi.

### 2026-11-03 — Ada Medya sekmesi: sözler, karıştır/tekrarla, kaynak simgesi, çıkış seçici

- **Kısa tanıtım:** Medya sekmesinde "Sözler" düğmesini açınca parçanın zamanlı sözleri, çalma konumuna göre vurgulanıp kayarak görünür (zamanlı söz yoksa düz söz, hiç yoksa "Söz bulunamadı"). Müzik ve Spotify için karıştır/tekrarla düğmeleri durumlarını gösterir. Kapağın köşesinde çalan uygulamanın simgesi görünür; ses çıkışı düğmesi çıkış aygıtlarını listeler ve tıklayınca varsayılan çıkışı değiştirir. Koyu veya gri kapaklarda dalga ve ilerleme çubuğu rengi artık okunaklı kalır.
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı. Sözler yalnızca sen açınca sanatçı/parça/albüm/süre bilgisini lrclib.net'e gönderir.
- **Doğrulama:** LRC ayrıştırıcı, renk kontrastı ve söz önbelleği otomatik test edildi; Medya sekmesi render edildi. Gerçek LRCLIB yanıtı, gerçek Müzik/Spotify AppleScript durumu ve çıkış aygıtı değişimi elle denenmedi. Hareketli Apple Music kapakları ve sıra değiştirme için genel API olmadığından yapılmadı.

### 2026-11-04 — Liquid Glass için açık panel teması

- **Kısa tanıtım:** Ayarlar > Görünüm'de Liquid Glass açıkken "Panel teması" ile Koyu (varsayılan), Açık veya Sistem seçebilirsin. Açık temada ada, sekme çubuğu ve Widgetlar sekmesindeki widget kartları açık cam üzerinde koyu metinle çizilir. Canlı önizleme seçimi yansıtır. Resmî detay sayfaları ve açılır pencereler koyu kalır.
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı. Saydamlığı azaltma veya Düşük Güç Modunda düz siyah yüzey kullanıldığı için tema uygulanmaz.
- **Doğrulama:** Ada sekmeleri ve temsili paketler açık zeminde render edilip birincil metin kontrastı (en az 4,5:1) ölçüldü; koyu çıktı aynı kaldı. Gerçek ekranda cam görünümü elle denenmedi.

### 2026-11-04 — Karşılama turu her ekrana uyuyor

- **Kısa tanıtım:** Karşılama turu artık ekrandan taşmıyor. Pencere 640×600 boyutunda açılır, küçük ekranlarda ekrana sığacak kadar küçülür ve kenarlarından elle boyutlandırılabilir. Pencere küçülünce içerik kesilmez, kaydırılır; alttaki düğmeler yerinde kalır.
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı.
- **Doğrulama:** Gerçek pencere yerleşimden sonra ölçüldü (önce 640×1863, şimdi 640×600). 800×500'den 4K'ya beş ekran boyutu otomatik test edildi; beş adım varsayılan ve en küçük boyutta render edilip incelendi.

### 2026-11-04 — Büyük pencereler küçük ekranlara uyuyor

- **Kısa tanıtım:** Ayarlar, Widget Kütüphanesi, Widget Geliştirici, Teleprompter ve Kamera Stüdyosu artık ekrana sığacak boyutta açılır; küçük ekranlarda ekranla birlikte küçülür. Widget Kütüphanesi ve Widget Geliştirici tasarlanan boyutlarında açılır, önceden en küçük halleriyle açılıyordu. Pencereler artık okunmaz hale gelecek kadar küçültülemez.
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı.
- **Doğrulama:** Dört pencere gerçek denetleyicileriyle yerleşimden sonra ölçüldü; yedi pencere tanımı beş ekran boyutunda otomatik test edildi. Kamera Stüdyosu, Teleprompter ve Ayarlar 1024×640 ekran ölçülerinde render edilip incelendi. Gerçek küçük ekranda ve fareyle kenardan boyutlandırarak elle denenmedi. Bu boyutta Kamera Stüdyosu'nun kısa menü etiketleri kısaltılmış görünür.

### 2026-11-04 — Çentikte siyah şerit kalktı

- **Kısa tanıtım:** Panelin üstünde ayrı duran siyah şerit görünmez; siyah yalnızca menü çubuğunun arkasında kalır.
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı.
- **Doğrulama:** Piksel testiyle camın menü çubuğunun hemen altından tek tonda başladığı doğrulandı.

### 2026-11-04 — Panel menü çubuğuna boşluksuz oturuyor

- **Kısa tanıtım:** Panel artık menü çubuğuna boşluksuz oturur: üstteki ince çizgi ve içeriğin üstündeki boş siyah alan kalktı, içerik menü çubuğunun hemen altından başlar. Bu, ekran çözünürlüğünden ve menü çubuğu yüksekliğinden bağımsız çalışır.
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı.
- **Doğrulama:** Gerçek panel denetleyicisi açılıp pencerenin ekranın tepesine ulaştığı ölçüldü; dokuz menü çubuğu yüksekliği ve altı panel genişliği otomatik test edildi. Başka bir Mac'te ya da harici ekranda elle denenmedi.

### 2026-11-04 — Ana sekmede yeni widget ekleme adımı

- **Kısa tanıtım:** Düzenlemede "Widget ekle" artık kartların üstüne binmiyor: kartlar çekilir, yerine dört sütunlu sade bir seçim ızgarası gelir ve üstteki geri düğmesiyle düzenlemeye dönülür. Sığmayan öğeler kesilmeden alta doğru solar ve kaydırılır; açık yüzeyde de doğru görünür.
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı.
- **Doğrulama:** Boş, az, tam ve taşan listeler gerçek satır ölçüsünde koyu ve açık yüzeyde render edildi. Gerçek panelde tıklayarak elle denenmedi.

### 2026-11-05 — Cam türü ve panel teması belirgin biçimde ayrıldı

- **Kısa tanıtım:** Derin Cam yoğun, buzlu bir yüzeydir ve içerik her zeminde okunur; Şeffaf Cam gerçek Liquid Glass gibi davranır: arkadaki masaüstü görünür, kenarlarda görüntü sistem cam motoruyla bükülür ve hafif renk sapması oluşur. Panel teması her ekranda çalışır, çentikli ekranlar dahil. Ayarlar'daki önizlemeler aynı değerlerden çizilir. Medya çalmıyorken oynatıcının yerinde renkli bir simge, kısa bir açıklama ve "Müzik'i aç" düğmesi görünür; çalışmayan denetimler gösterilmez.
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı.
- **Doğrulama:** Şeffaf ve Derin Cam gerçek pencerede beyaz, renkli ve koyu zemin üzerinde ekrandan yakalandı; kırılmanın animasyon ve cam türü değişiminden sonra korunduğu ölçüldü. Boş ekran dört karo genişliğinde render edildi. Kırılma sistemin genel olmayan cam filtresine dayanır; bir macOS sürümü bunu değiştirirse Şeffaf Cam sıradan buzlu cama döner. Yazılı bir sayfanın üstünde panel yazısı arkadaki yazıyla karışabilir; okunurluk öncelikliyse Derin Cam seçilmeli. Gerçek panelde ve menü çubuğuyla birlikte elle denenmedi.

### 2026-11-05 — Ana ekrana widget eklemek daha anlaşılır

- **Kısa tanıtım:** Düzenlemede boş yerler kesik çizgili alan, belirgin + düğmesi ve "2 boş yer" sayacıyla görünür. Satır doluysa ekleme yeri neden olmadığı ve nasıl yer açılacağı yazar. Seçicide her öğede + işareti ve kısa yönerge vardır; listenin sonundan Widget Kütüphanesi açılır. Kartların üstündeki perde temaya uyar, içerik görünür kalır.
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı.
- **Doğrulama:** Dolu, iki ve üç boş yerli düzenler koyu ve açık yüzeyde render edildi; yönerge metni test edildi. Gerçek panelde tıklayarak elle denenmedi.

### 2026-11-05 — Liquid Glass artık varsayılan görünüm

- **Kısa tanıtım:** MacMaxxing artık Liquid Glass görünümüyle açılıyor; çentiğin yanındaki canlı aktiviteler ve ses, parlaklık göstergesi de açık başlıyor. Yüzen oynatıcı ve kilit ekranı oynatıcısı isteğe bağlı kalıyor. Daha önce bu ayarlardan birini kendin değiştirdiysen seçimin korunur.
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı.
- **Doğrulama:** Varsayılanlar, kayıtlı seçimin korunması ve karşılama turunun diğer ayarlara dokunmaması testlerle doğrulandı.

### 2026-11-05 — Kaydırma hareketleriyle ada

- **Kısa tanıtım:** Çentiğin üzerinde iki parmakla aşağı kaydırarak adayı açabilir, açıkken yukarı kaydırarak kapatabilirsiniz. Açık adada iki parmakla yana kaydırmak sekmeler arasında geçirir. Kapalı çentikte yana kaydırmak çalan şarkıyı atlatır. Üç hareket de Ayarlar > Dinamik ada bölümünden ayrı ayrı kapatılabilir.
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı.
- **Doğrulama:** 13 birim testi; gerçek trackpad ile denenmedi; 44 pt üst şerit ve 6 pt tolerans tahmini.

### 2026-11-05 — Ayarlar'da Araçlar sayfası

- **Kısa tanıtım:** Ayarlar'a yeni Araçlar sayfası: yeni araçlar tek tek açılıp kapatılabilir, gereken izinler buradan verilir; Komut Paleti araçlardan gelen sonuçları da gösterir ve araçlar kendi global kısayollarını kaydedebilir.
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı.
- **Doğrulama:** Birim testleriyle doğrulandı; çalışan uygulamada elle denenmedi.

### 2026-11-05 — Yan yana canlı aktiviteler ve indirme halkası

- **Kısa tanıtım:** Çentiğin iki yanında artık aynı anda iki canlı aktivite görünebiliyor: en önemlisi solda, ikincisi sağda; her birine ayrı tıklayabilir veya üzerine gelip ayrıntısını görebilirsin. Video İndirici'de indirme başlayınca çentikte yüzde etiketli bir ilerleme halkası belirir, bitince onay işareti (hata olursa uyarı) 4 saniye gösterilir. Yan yana gösterim Ayarlar'daki "İki aktiviteyi yan yana göster" anahtarıyla kapatılabilir.
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı.
- **Doğrulama:** 12 yeni + 29 mevcut test, bitmap sınır kontrolü; gerçek ekranda ve gerçek indirmeyle denenmedi.

### 2026-11-05 — Cam bitişleri, cam tonu, hazır renkler ve simge seçimi

- **Kısa tanıtım:** Artık adanın yüzeyini Derin Cam, Şeffaf Cam veya en az güç harcayan Düz Siyah olarak seçebilir, camı vurgu renginle ya da istediğin bir renkle hafifçe boyayabilirsin; yazılar her zaman okunur kalır. 12 hazır renkle vurgu rengini tek tıkla değiştir, menü çubuğu simgesini 6 sembolden, uygulama simgesini 6 renkten seç; hepsi "Varsayılana dön" ile sıfırlanır.
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı.
- **Doğrulama:** 51 test; gerçek camda ton görünümü, ayar yerleşimi ve simge renk adları gözle doğrulanmadı.

### 2026-11-05 — Medya: beğen, uzun sıra, ada içinde uygulama sesleri

- **Kısa tanıtım:** Apple Music çalarken ada ve yüzen oynatıcıdan parçayı tek dokunuşla beğenebilir, Medya sekmesinde sıradaki 12 parçayı görüp istediğine tıklayarak hemen çalabilirsiniz. Medya sekmesindeki yeni "Uygulama sesleri" sayfasıyla her uygulamanın sesini ada içinden ayarlayabilirsiniz. Kilit ekranı oynatıcısı Uyanık Tut durumunu (ve okunabiliyorsa Odak modunu) gösterir; geniş yüzen oynatıcıda sıranın yerine senkron sözler açılabilir.
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı.
- **Doğrulama:** 15 yeni test + render; Music betikleri yalnızca derlendi, gerçek Music'te denenmedi. "Sıradaki çal" (sırayı yeniden düzenleme) yok: güvenilir AppleScript yolu bulunamadı. Odak okuma çoğu kullanıcıda Tam Disk Erişimi ister.

### 2026-11-05 — Pencere yaslama

- **Kısa tanıtım:** Pencere yaslama artık MacMaxxing içinde: ⌃⌥ ile ok tuşlarına basarak pencereyi ekranın yarısına, çeyreğine veya üçte birine oturtabilir, büyütebilir, ortalayabilir ya da başka ekrana taşıyabilirsiniz. Pencereyi ekran kenarına veya köşesine sürüklediğinizde cam bir önizleme hedef alanı gösterir ve bıraktığınızda pencere oraya yaslanır. Tüm kısayollar Ayarlar > Araçlar'dan değiştirilebilir; özellik kapalı başlar ve Erişilebilirlik izni ister.
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı.
- **Doğrulama:** 11 test (geometri, koordinat, kısayol); gerçek pencere taşıma denenmedi.

### 2026-11-05 — Yüzen raf, yeniden adlandırma ve Finder servisi

- **Kısa tanıtım:** Dosya veya metin sürüklerken fareyi sağa sola sallayınca imlecin altında küçük bir Liquid Glass raf açılır; bıraktığın her şey ana rafa eklenir, istediğin yere geri sürükleyebilir, Aç, Finder'da göster, Yeniden adlandır ve Kaldır komutlarını sağ tıkla kullanabilirsin. Raftaki dosyaları artık hem yüzen raftan hem ada rafından yeniden adlandırabilirsin (uzantı korunur, var olan dosyanın üzerine yazılmaz). Finder'da bir dosyaya sağ tıklayıp Servisler > "MacMaxxing rafına ekle" ile dosyaları, seçili metni ise "MacMaxxing rafına metin ekle" ile doğrudan rafa gönderebilirsin.
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı.
- **Doğrulama:** 21 test; gerçek sürükle-salla, Finder Servisler menüsü ve ad isteminin odağı denenmedi. ServicesMenu.strings çevirileri gözden geçirilmeli; build betiği bu dosyayı kopyalıyor mu kontrol et.

### 2026-11-05 — AI ajanı ayrıntı kartı ve çentikten onay

- **Kısa tanıtım:** Çentikteki yapay zekâ ajan göstergesi artık ajanın değiştirdiği satır sayısını (+N −M) gösteriyor. Ajan tarafına tıklayınca hapın altında Liquid Glass bir kart açılıyor: proje adı, geçen süre, toplam değişiklik ve son altı adım. İsteğe bağlı "Çentikten ajan onayı" açılırsa Claude Code'un izin istekleri doğrudan çentikten "İzin ver" veya "Reddet" ile yanıtlanabiliyor; yanıt vermezseniz Claude Code kendi istemini göstermeye devam eder.
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı.
- **Doğrulama:** 29 test, yardımcı betik gerçek soketle uçtan uca; gerçek Claude Code ile denenmedi. Başka ajan eklenmedi: OpenCode/Gemini günlüğü bu Mac'te yok, Cursor dökümlerinde araç çağrısı yok.

### 2026-11-05 — Sistem göstergesinde Caps Lock, Odak, klavye ışığı ve ince şerit

- **Kısa tanıtım:** Çentikteki ses ve parlaklık göstergesi artık Caps Lock'u açıp kapattığında, Odak modun değiştiğinde ("Odak: Çalışma" / "Odak kapalı") ve klavye aydınlatmasını ayarladığında da görünüyor. Yeni "İnce şerit" gösterimi, tam göstergenin yerine çentiğin altına yapışan ince bir çizgi ve küçük bir çip getiriyor; Ayarlar'dan her gösterge ayrı ayrı açılıp kapatılabiliyor ve gösterim biçimi seçilebiliyor.
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı.
- **Doğrulama:** 15 test + render; gerçek tuşlarla denenmedi. Klavye ışığı özel CoreBrightness API'sine dayanır, gerçek Mac'te ilk tuşta denenmeli. Odak okuma Tam Disk Erişimi ister.

### 2026-11-05 — Takvimde doğal dille hızlı ekleme

- **Kısa tanıtım:** Ada takvimindeki yeni "+" düğmesiyle "Yarın 15:00 toplantı", "cumaya rapor teslimi #iş" ya da "10 dk sonra su iç hatırlat" gibi tek satır yazabilirsin; MacMaxxing tarihi, saati, süreyi, listeyi ve yeri anlayıp altta canlı önizler, Enter'a basınca Takvim'e etkinlik ya da Anımsatıcılar'a görev olarak ekler. Türkçe ve İngilizce çalışır, tamamen cihazında işler. Aynı özellik komut paletinde "+" ile ya da "hatırlat" ile başlayan sorgularla da kullanılabilir.
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı.
- **Doğrulama:** 61 satırlık ayrıştırıcı tablosu + render; gerçek panelde klavye odağı ve gerçek EventKit kaydı denenmedi.

### 2026-11-05 — Cam Komut Paleti: dosya, emoji ve birim dönüştürme

- **Kısa tanıtım:** Komut Paleti artık Liquid Glass ayarlarınızı izleyen yüzen bir cam başlatıcı: arama alanı, bölümlere ayrılmış sonuçlar ve klavye ipuçları. Dosyalar adıyla bulunur (↩ açar, ⌘↩ Finder'da gösterir, sağ tıkla rafa eklenir), `:kalp` gibi yazarak emoji aranıp tek tuşla kopyalanır veya yapıştırılır, "12 km mil" ya da "72 f c" gibi yazarak birimler anında dönüştürülür.
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı.
- **Doğrulama:** 75 test + render; gerçek pencerede klavye akışı, gerçek Spotlight sorgusu ve yapıştırma denenmedi.

### 2026-11-05 — Ekran başına ada ve yan bilgiler

- **Kısa tanıtım:** MacMaxxing artık birden fazla ekranda çalışıyor. Adanın hangi ekranda açılacağını (etkin pencere, imleç, yerleşik veya belirli bir ekran) seçebilir, istediğin ekranda adayı tamamen kapatabilir ve çentiksiz ekranlarda adayı yüzen kapsül ya da sanal çentik olarak gösterebilirsin. Ayrıca kapalı adanın iki yanında saat, tarih, sonraki etkinlik veya pil bilgisini sürekli gösteren isteğe bağlı "Yan bilgiler" özelliği geldi.
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı.
- **Doğrulama:** 102 test; ikinci ekranla ve çalışan uygulamada denenmedi. Sanal çentik tıklamayı geçirir (ada orada kaydırma veya tutamaçla açılır).

### 2026-11-05 — Yerel MCP sunucusu

- **Kısa tanıtım:** MCP sunucusu (isteğe bağlı, varsayılan kapalı) Mac'inizdeki Claude Code, Cursor veya Codex gibi yapay zekâ araçlarının, yalnızca sizin açtığınız izinlerle sistem sağlığını okumasına, rafa metin veya dosya eklemesine ve panoyu okuyup yazmasına imkân verir. Bağlantı yalnızca bu Mac'te (127.0.0.1) çalışır, gizli bir belirteçle korunur ve hiçbir veri cihazdan çıkmaz. Ayarlar'dan her izni ayrı ayrı açıp kapatabilir, hazır bağlantı komutlarını kopyalayabilir ve son istekleri görebilirsiniz.
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı.
- **Doğrulama:** 49 test, URLSession ile loopback uçtan uca; gerçek AI istemcisi bağlanmadı.

### 2026-11-05 — Ekran kaydı

- **Kısa tanıtım:** Ekran kaydı artık MacMaxxing içinde: tüm ekranı, bir pencereyi veya seçtiğiniz alanı isteğe bağlı sistem sesi ve mikrofonla kaydedin. Kayıt sürerken çentikte kırmızı nokta ve geçen süre görünür, dokununca kayıt durur. Bitince çıkan cam kartla kaydı açabilir, rafa ekleyebilir, kırpabilir veya silebilirsiniz. (macOS 15 ve üzeri gerekir; izin yalnızca ilk kayıtta istenir.)
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı.
- **Doğrulama:** 32 yeni test (sahte motor); gerçek kayıt, ses yakalama, pencere seçici ve kırpma dışa aktarma denenmedi.

### 2026-11-05 — Metin seçince eylem çubuğu ve hızlı çeviri

- **Kısa tanıtım:** Metin seçtiğinizde seçimin hemen üstünde küçük bir cam çubuk belirir: kopyala, ara, çevir, rafa ekle ve büyük/küçük harf, baş harfler, boşluk temizleme gibi eylemler tek tıkla elinizin altında. Çeviri cihazın kendi Apple çeviri motoruyla çalışır, metniniz cihazdan çıkmaz; kendi arama adresinizi ve en fazla 8 özel eyleminizi ekleyebilirsiniz. Özellik varsayılan olarak kapalıdır, Erişilebilirlik izni ister ve şifre yöneticileri ile terminal uygulamalarında kendiliğinden devre dışı kalır.
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı.
- **Doğrulama:** 36 test + render; gerçek uygulamalarda seçim okuma, sentetik yapıştırma ve çeviri akışı (odak almayan panelde menü/dil indirme) denenmedi. AI ile yeniden yazma yok.

### 2026-11-05 — Eylem halkası

- **Kısa tanıtım:** Eylem halkası: ⌃⌥A tuşuna basılı tutunca imlecin çevresinde cam düğmelerden oluşan bir halka açılır. İmleci bir eyleme doğru çekip tuşu bırakınca komut çalışır. Tuşa kısaca basarsan halka açık kalır ve fareyle tıklayabilirsin. Sekiz eylemi ve kısayolu Ayarlar > Araçlar'dan düzenleyebilirsin.
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı.
- **Doğrulama:** 22 test + render; gerçek kısayol ve ekranda halka denenmedi. Varsayılan kapalı.

### 2026-11-05 — Menü çubuğu kontrol merkezi ve düzenleyici

- **Kısa tanıtım:** Menü çubuğu simgesinden açılan yeni cam kontrol merkezi, çalan müziği, Uyanık Tut'u, odak sayacını, sıradaki etkinliği, pil ve sistem yükünü ve sık kullanılan kısayolları tek panelde toplar. Düzeni Kompakt, Dengeli, Geniş ya da kendi seçtiğin karolarla belirleyebilir, simgeye tıklayınca adanın mı kontrol merkezinin mi açılacağını seçebilirsin. İsteğe bağlı Menü Çubuğu Düzenleyici ise ⌘ ile sürüklediğin simgeleri bir oka tıklayarak gizler ve gösterir.
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı.
- **Doğrulama:** 32 test + 24 render; gerçek menü çubuğunda konum, dış tıklama ve simge gizleme denenmedi.

### 2026-11-05 — Sesten yazıya

- **Kısa tanıtım:** Sesten yazıya: Kısayola (varsayılan ⌃⌥D) basılı tutup ya da bir kez basıp konuşun; konuştuğunuz metin imlecin olduğu uygulamaya yazılır, panoya kopyalanır veya rafa eklenir. Konuşma yalnızca bu Mac'te işlenir, hiçbir sunucuya gönderilmez. "Yeni satır", "nokta", "virgül" gibi sesli komutlar ve ses dosyalarını yazıya çevirme de dahildir.
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı.
- **Doğrulama:** 61 test (sahte motor) + render; gerçek mikrofon, tanıyıcı ve yapıştırma denenmedi. Noktalama komutları yalnızca cümle sonunda değiştirilir. Varsayılan kapalı.

### 2026-11-05 — Xcode derleme takibi ve hızlı terminal

- **Kısa tanıtım:** Xcode bir derlemeyi sürdürürken geçen süreyi ve derlenen projeyi çentiğin yanında gösterir. Derleme bitince ✓ Derlendi veya ✗ Başarısız sonucunu süre, hata ve uyarı sayısıyla 6 saniye gösterir. Çok kısa derlemeleri gizleyebilir, DerivedData konumunu seçebilirsiniz. Yalnızca Xcode açıkken çalışır. Kısayola (⌃⌥T) basınca menü çubuğunun altından cam bir panel iner; komutunuzu yazıp çıktıyı renkli ve akan biçimde görürsünüz. Sık kullandığınız komutları klasörleriyle birlikte tek dokunuşluk çiplere kaydedebilir, çıktıyı kopyalayabilir veya rafa metin olarak ekleyebilirsiniz. Komutlar yalnızca siz Return'e bastığınızda veya kendi çipinize tıkladığınızda çalışır.
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı.
- **Doğrulama:** 62 test; gerçek Xcode derlemesiyle başlangıç sinyali (XCBuildData yazmaları) denenmedi, indeksleme yanlış pozitif verebilir. Terminal varsayılan kapalı; tam ekran programları desteklemez.

### 2026-11-05 — Öğe yakalama ve zengin işaretleme

- **Kısa tanıtım:** Öğe yakalama ile fare altındaki arayüz öğesini, pencereyi, seçtiğin alanı veya tüm ekranı tek tıkla yakalayabilirsin; yakalama otomatik olarak ekran görüntüsü klasörüne kaydedilir, istersen panoya kopyalanır ve doğrudan işaretleme penceresinde açılır. İşaretleme editörü artık kalemin yanında ok, dikdörtgen, metin, bulanıklaştırma ve adım numarası araçlarını, seçip taşıma ve boyutlandırma ile geri al/yinele desteğini sunuyor. Özellik komut paletinden veya isteğe bağlı kısayolla başlatılır ve ilk yakalamaya kadar hiçbir izin istemez.
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı.
- **Doğrulama:** 74 test + render; gerçek ekran yakalama, AX öğe bulma ve çok ekranlı kaplama denenmedi. İşaretleme penceresinin en küçük boyutu 480×420 oldu.

### 2026-11-05 — Rafta görsel araçları ve pano etiketleri

- **Kısa tanıtım:** Rafa bıraktığın dosyalar için artık ada, "Az önce eklendi" şeridiyle en uygun işlemleri hemen önerir: görseli HEIC'e veya TIFF'e dönüştür, 2048/1280/640 px'e küçült ya da Vision ile cihazında arka planını sil. Pano geçmişinde öğelere en fazla 5 kısa etiket verebilir; tür (Metin, Bağlantı, Görsel, Dosya) ve etiket süzgeçleriyle ve aramayla istediğini hızla bulabilirsin.
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı.
- **Doğrulama:** 137 test + render; gerçek adada bırakma hareketi ve bağlam menüleri denenmedi. Dosya Rafı paketi 2.3.0 oldu.

### 2026-11-05 — Görüşme kontrolleri

- **Kısa tanıtım:** Görüşme sürerken çentikte geçen süre görünür. Karttan mikrofonu tek dokunuşla sessize alabilir, Zoom ve Teams için kamera ve paylaşım düğmelerini kullanabilirsiniz. Mikrofon kapalıyken çentik sizi 'Sessiz' etiketiyle uyarır.
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı.
- **Doğrulama:** Derleme temiz; testler ana dalda çalıştırılacak. Gerçek görüşmede, gerçek mikrofon susturma ve Zoom/Teams kısayolları denenmedi. Meet/FaceTime/Webex/Slack/Discord için uygulama düğmesi yok (kısayolları doğrulanamadı).

### 2026-11-05 — Uygulama kaldırıcı

- **Kısa tanıtım:** Uygulama kaldırıcı, bir uygulamayı ve Library içindeki artık dosyalarını (önbellek, tercihler, günlükler, kapsayıcılar) boyutlarıyla gösterir. Onayınızla hepsini Çöp Sepeti'ne taşır, böylece her şey geri alınabilir. Apple uygulamaları, MacMaxxing ve açık uygulamalar korunur. Ayrı bir sekme, uygulama önbelleği ve günlük klasörlerini boyuta göre sıralayıp güvenle temizlemenizi sağlar.
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı.
- **Doğrulama:** 27 test (yalnızca geçici klasörlerde, sahte geri dönüşüm); gerçek bir uygulama kaldırılmadı, pencere çalışan uygulamada denenmedi.

### 2026-11-05 — Bildirimler çentikte (deneysel)

- **Kısa tanıtım:** Bildirimler çentikte (deneysel): macOS'un ekranda gösterdiği bildirim afişleri, Erişilebilirlik izniyle okunup çentikte gönderen uygulamanın simgesiyle görünür; dokununca Liquid Glass kartta metni okuyabilir, afişi açabilir ya da kapatabilirsiniz. Özellik varsayılan olarak kapalıdır, hiçbir bildirimi diske yazmaz veya göndermez, önizleme metni gizlenebilir ve uygulama bazında hariç tutulabilir. Sistem afişi de görünmeye devam eder ve macOS güncellemeleriyle çalışmayabilir.
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı.
- **Doğrulama:** 105 test (fixture); GERÇEK AFİŞ YAPISI GÖZLENEMEDİ — ayrıştırıcı varsayıma dayanıyor, tanıyamazsa hiçbir şey göstermez. Yanıtlama yok.

### 2026-11-05 — Widget Kütüphanesi Liquid Glass görünümünde

- **Kısa tanıtım:** Widget Kütüphanesi artık adayla aynı Liquid Glass diliyle geliyor: seçtiğin cam türünü ve koyu/açık temayı izleyen pencere, ince ışıklı kenarlı cam kartlar, cam arama alanı ve sıralama menüsü, kategori çipleri ve Tümü / Yeni widgetlar anahtarı. Yüklü, Güncelleme var, Resmî ve İzin gerekli rozetleri tek bakışta okunuyor. Yükleme, çevrimdışı, hata ve boş durumlar tek eylemli çizimlerle gösteriliyor, ⌘F aramaya odaklanıyor ve oklarla kartlar arasında gezilebiliyor.
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı.
- **Doğrulama:** Render matrisi + süzgeç testleri; açık temanın gerçek kontrastı ve klavye gezinmesi canlı pencerede denenmedi. Kartlarda canlı widget önizlemesi yok (paket kurulmadan çizilemiyor).

### 2026-11-05 — Pencere Düzeni ve Ekran Kaydı widgetları

- **Kısa tanıtım:** Pencere Düzeni: Pano üzerindeki düğmelerle odaktaki pencereyi tek dokunuşla yarım, çeyrek, üçte bir, büyük veya başka ekrana yerleştirirsin. Hangi uygulamanın taşınacağı görünür, izin yoksa "İzin ver" düğmesi çıkar. Kısayol özelliği kapalı olsa da çalışır. Ekran Kaydı: Ekranı, bir pencereyi veya seçtiğin alanı panodan başlatıp durdurursun. Kayıt sırasında süre canlı akar, bitince "Aç", "Finder'da göster" ve "Rafa ekle" düğmeleri çıkar. Ses, mikrofon ve geri sayım ayarları Ayarlar > Araçlar ile paylaşılır; macOS 15'ten eski sistemlerde gereksinim notu görünür.
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı.
- **Doğrulama:** 74 test, tüm boyutlar gerçek ızgara ölçüsünde; gerçek pencere taşıma ve gerçek kayıt denenmedi. Paket sayısı 31 → 33.

### 2026-11-05 — Yerel ağda gönder

- **Kısa tanıtım:** "Yerel ağda gönder" ile raftaki dosyaları aynı Wi-Fi ağındaki LocalSend uygulamalı telefon, tablet ve bilgisayarlara tek tıkla gönderebilirsin. Raftaki bir dosyaya sağ tıkla ya da komut paletini kullan; yakındaki cihazlar listelenir, ilerleme gösterilir ve alıcı PIN istiyorsa sorulur. Dosyalar yalnızca ağındaki seçtiğin cihaza gönderilir; özellik varsayılan olarak kapalıdır ve Ayarlar > Araçlar'dan açılır.
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı.
- **Doğrulama:** 28 test, loopback'te sahte alıcıyla gerçek aktarım; gerçek LocalSend cihazı, çoklu yayın keşfi ve kendinden imzalı HTTPS denenmedi. Yalnızca gönderme (alma yok), yalnızca IPv4.

### 2026-11-05 — Hızlı Notlar ve Geliştirici Araçları widgetları

- **Kısa tanıtım:** Hızlı Notlar: Notlarını artık çentikte ve adada widget olarak yazabilir, düzenleyebilir ve Markdown olarak önizleyebilirsin. Widget, not penceresiyle aynı notları kullanır; bir yerde yaptığın değişiklik diğerinde hemen görünür. Geliştirici Araçları: Base64, JSON biçimlendirme, karma (MD5/SHA), JWT çözme, URL kodlama, UUID, zaman damgası, QR ve harf biçimi dönüştürme araçları tek widget'ta. Her şey cihazında çalışır, hiçbir veri dışarı çıkmaz; küçük boyutlarda tek dokunuşla UUID veya zaman damgası üretip kopyalayabilirsin.
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı.
- **Doğrulama:** Render matrisi 36/36 + yetenek testleri; çalışan uygulamada ada döşemesi ve canlı yazma akışı denenmedi. Paket sayısı 33 → 35. Component Kit'e Markdown, textField submit/value, textEditor autosave eklendi.

### 2026-11-06 — Gerçek ekran kontrolü ve küçük düzeltmeler

- **Kısa tanıtım:** Komut Paleti'ndeki dosya araması artık yalnızca ev klasörüne değil, bağlı diğer disklere de bakar; projelerini harici diskte tutanlar dosyalarını bulur. "kayıt" yazınca ekran kaydı komutları çıkar. Ses ve parlaklık göstergesi çentikte görünürken canlı aktivite kenarından taşmaz. Yüzen raf iki tam satır dosya gösterir.
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı.
- **Doğrulama:** Gerçek ekranda görülenler: ada ve dört sekmesi (Liquid Glass varsayılan), çentikte AI ajanı aktivitesi (Claude Code araç adlarıyla canlı), Ayarlar > Araçlar sayfasının tamamı, Özelleştirme ve Dynamic Island sayfaları, cam Komut Paleti (emoji, birim çevirme, dosya araması), Widget Kütüphanesi (35 paket), yüzen raf, menü çubuğu kontrol merkezi, uygulama kaldırıcı, Hızlı Notlar, ses göstergesi. Denenemeyenler: trackpad hareketleri, öğe yakalama, Erişilebilirlik veya mikrofon izni isteyen araçlar (pencere yaslama, seçim çubuğu, eylem halkası, dikte, çentikte bildirimler), ikinci ekran, LocalSend, MCP istemcisi.
- **Not:** Debug derlemeye gerçek ekran kontrolü için dağıtık bildirim kancaları eklendi (`com.local.MacMaxxing.debug.open`, `runCommand`, `setFeature`, `dumpCommands`, `scroll`, `closeWindows`); yayın derlemesinde yoktur. Uygulama harici diskten çalışırken disk bağlantısı koparsa çöker (SIGBUS); bu kod hatası değildir.

### 2026-11-06 — Sekme geçişinde Şeffaf Cam hemen şeffaf

- **Kısa tanıtım:** Şeffaf Cam açıkken adada sekme değiştirince cam artık geçişin ilk karesinden itibaren şeffaf ve kırılmalı; eskiden her sayfa yaklaşık bir saniye derin (buzlu) cam gibi başlıyordu.
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı.
- **Doğrulama:** Gerçek ekranda debug kaydıyla ölçüldü: önce her geçişte filtre 0,8–1,1 sn boyunca her karede sıfırlanıyor ve geç yazılıyordu (331 yazımın 313'ü yerleşim sonrası); şimdi değerler Core Animation kaydının gönderiminden hemen önce yazılıyor, geçişten 0,25 sn sonraki görüntü şeffaf. Yöntem genel olmayan `addCommitHandler:forPhase:` seçicisine dayanır; seçici yoksa eski davranışa döner, bir test bunu izler.

### 2026-11-07 — Komut Paleti kısayolu özelleştirilebilir

- **Kısa tanıtım:** Komut Paleti'nin açılış kısayolu artık Ayarlar > Araçlar'ın en üstündeki karttan değiştirilebilir. İstediğin tuş birleşimini kaydedebilir, ⌃⌥Space veya Spotlight benzeri ⌥Space'i tek tıkla seçebilir ya da kısayolu tamamen kapatabilirsin. Menüdeki "Komut ara…" satırı güncel kısayolu gösterir; mevcut kullanıcılar için varsayılan ⌃⌥Space aynen kalır.
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı.
- **Doğrulama:** Derleme ve 5 mantık testi (varsayılan, temizlenmiş/hiç ayarlanmamış ayrımı, kalıcılık, yerel eşleşme, çıplak Space reddi) geçti. Başka uygulamadayken gerçek tuş basışı ve kartın görsel kontrolü yapılmadı. Sistem kısayolu reddederse kartta turuncu uyarı gösterilir.

### 2026-11-07 — İndirme takibi (tarayıcı indirmeleri çentikte)

- **Kısa tanıtım:** "İndirme takibi" aracı Safari, Chrome, Edge, Brave, Firefox ve Opera indirmelerini İndirilenler klasöründen izleyip çentikte ilerleme halkasıyla gösterir; tarayıcı eklentisi gerekmez. Toplam boyutu bilinmeyen indirmelerde inen veri miktarı yazılır, bitince 4 saniyelik yeşil "İndirildi" hapı çıkar, 3'ten fazla eşzamanlı indirme tek "N indirme" hapında birleşir. İndirme adresleri hiç okunmaz.
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı. Varsayılan kapalıdır; Ayarlar > Araçlar'dan açılır ve açılınca macOS İndirilenler klasörü erişim izni isteyebilir.
- **Doğrulama:** Ayrıştırıcı (Safari `Info.plist`, Chromium/Firefox/Opera ad türetme), 24 saat eski ve gizli dosya filtresi, toplu hap ve tamamlanma/iptal durum makinesi için 10 birim testi geçti. Gerçek tarayıcı indirmesi, izin penceresi ve hapın çentikteki görünümü elle denenmedi. Yoklama yoktur; klasör `DispatchSource` ile izlenir, 1 sn zamanlayıcı yalnızca aktif indirme varken çalışır.

### 2026-11-07 — Bluetooth cihaz bildirimleri anında ve AirPods ayrıntılı

- **Kısa tanıtım:** AirPods ve diğer Bluetooth cihazlar bağlandığı anda çentikte pil hapı çıkar; eskiden 30 saniyeye kadar gecikebiliyordu. AirPods'ta sol ve sağ kulaklık ile kutu pili ayrı ayrı görünür, cihaz ayrılınca kısa bir "ayrıldı" bildirimi, pil yüzde 20'nin altına inince de turuncu bir uyarı gösterilir (aynı cihaz için en fazla 30 dakikada bir).
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı. IOBluetooth olay kaydı yapılamazsa eski 30 sn yoklama devrede kalır; olaylı modda yoklama 120 sn'ye seyrelir.
- **Doğrulama:** Derleme ve 8 birim testi (bağlanma → tek okuma, ayrılma hapı, AirPods satırları, sol/sağ/kutu ayrıştırma, düşük pil geçişi ve 30 dk sınırı, yoklama yedeği) geçti; mevcut cihaz testi hâlâ geçiyor. Gerçek AirPods bağlanması ve `IOBluetoothDevice.name` ile `system_profiler` adının her cihazda eşleşmesi doğrulanmadı; eşleşmezse hap pilsiz "bağlandı" olarak çıkar.

### 2026-11-07 — AI ajanı canlı aktivitesinde dört yeni ajan

- **Kısa tanıtım:** Çentikteki AI ajanı aktivitesi artık Claude Code ve Codex'in yanında Cursor, Gemini CLI, GitHub Copilot CLI ve OpenCode'u da izler: araç adı, dosya adı ve +/− satır sayısı. Mesaj, komut, dosya içeriği ve tam yol hiçbir zaman okunmaz. Ayarlar'daki "İzlenen ajanlar" anahtarlarıyla her ajan ayrı ayrı kapatılabilir.
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı. Cursor dökümlerinde araç çağrısı olmadığından Cursor yalnızca "Çalışıyor" bilgisi gösterir; Antigravity'nin okunabilir oturum günlüğü olmadığı için desteklenmez.
- **Doğrulama:** 27 test geçti (12 yeni, 15 mevcut). Cursor bu Mac'teki gerçek günlükle, Gemini CLI, Copilot CLI ve OpenCode yalnızca belgelerden yazılan örnek verilerle sınandı; gerçek kurulumla doğrulanmadı. Ayar ızgarası derlendi ama ekranda görülmedi.

### 2026-11-08 — Görüşme kontrolleri: Meet, Webex, Slack, WhatsApp ve tek tıkla katılma

- **Kısa tanıtım:** Çentikteki görüşme kartı artık Google Meet (tarayıcı sekmesinin başlığından tanınır), Webex, Slack huddle ve WhatsApp görüşmelerini de algılıyor; Meet, Webex ve Slack için mikrofon, kamera veya paylaşım düğmeleri sunuyor. Yaklaşan toplantı hapına dokununca bağlantısı olan Zoom, Meet, Teams, Webex ve FaceTime toplantılarına tek tıkla katılabilirsin. Ayarlar'da desteklenen uygulamalar ve hangilerinin Erişilebilirlik istediği listelenir.
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı. FaceTime için Apple'ın kısayol belgesinde sessize alma veya kamera kısayolu bulunmadığından FaceTime yalnızca algılanır; Discord'un sabit varsayılan kısayolu yok.
- **Doğrulama:** 105 test geçti (katalog, Meet başlık eşleşmesi, toplantı bağlantısı tanıma, katılma eyleminin yalnızca bağlantı varken çıkması). Kısayollar satıcı belgelerinden alındı (Webex için belgedeki ⇧⌘M, ⌃⇧V, ⌃⇧D). Gerçek Zoom, Meet, Webex veya Slack görüşmesinde ve gerçek takvim etkinliğiyle denenmedi; Meet başlığı kart açılırken bir kez okunur.

### 2026-11-08 — Dosya Rafı dönüştürme araçları genişledi

- **Kısa tanıtım:** Dosya Rafı artık videodan ses çıkarıyor (M4A), sesi WAV'a çeviriyor, videoyu GIF yapıyor, video ve sesi kırpıyor, MOV/M4V/WebM/MKV/AVI dosyalarını MP4'e dönüştürüyor, videoyu 8, 25, 50 veya 100 MB hedefine sıkıştırıyor, görsel ve videodaki konum gibi meta verileri siliyor, PDF'i sayfalara bölüyor ve destekleyen sistemlerde WebP üretiyor. Eylemler Görsel, Video, Ses, PDF ve Arşiv alt menülerinde toplandı; kırpma için cam bir zaman aralığı formu açılır.
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı. Her şey cihazda AVFoundation, ImageIO ve PDFKit ile çalışır; FFmpeg yalnızca Video İndirici zaten kurduysa iki geçişli sıkıştırma için kullanılır, indirilmez.
- **Doğrulama:** 32 test geçti (20 yeni: ses çıkarma süresi, GIF kare sayısı, kırpma süresi, MP4 okunabilirliği, hedef bit hızı hesabı ve FFmpeg argümanları, meta veri silme, PDF bölme sayısı, WebP kapısı). Gerçek ekranda alt menüler ve kırpma formu görülmedi; FFmpeg yolu gerçek ffmpeg ile çalıştırılmadı; uzun videolarda kalite ölçülmedi. Dosya Rafı widget paketinin kendi arayüzü yeni yöntemleri henüz kullanmıyor.

### 2026-11-08 — Kilit ekranı widgetları

- **Kısa tanıtım:** Kilit ekranında artık müzik çalmasa bile pil, Odak, Uyanık Tut, sıradaki etkinlik, hava durumu, odak zamanlayıcısı, bağlantı ve Bluetooth pili cam çipler olarak görünebilir. Ayarlar > kilit ekranı bölümünden hangilerinin görüneceğini ve sırasını seçersin; en çok altı çip iki satırda dizilir, müzik çalıyorsa cam oynatıcı üstte kalır.
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı. Yüzey özel bir sistem API'si (SkyLight) kullanır ve varsayılan olarak kapalıdır; hava ve takvim yalnızca izin zaten verilmişse okunur, veriler yalnızca kilitliyken 30 saniyede bir yenilenir ve cihazdan çıkmaz.
- **Doğrulama:** 11 yeni test ve mevcut kilit ekranı testleri geçti (varsayılan küme, kayıt, sıralama, verisiz türlerin atlanması, boyut hesabı, koyu ve açık temada çizim). Gerçek kilit ekranında hiç görülmedi: panelin yeniden boyutlanması ve cam efektinin SkyLight uzayında doğru çizilmesi bilinmiyor; hava, takvim, Bluetooth ve ağ okumaları gerçek kaynaklarla denenmedi.

### 2026-11-08 — Yedi yeni özelliğin gerçek ekran kontrolü

- **Kısa tanıtım:** 7–8 Kasım'da eklenen yedi özellik debug derlemede gerçek ekranda denendi; kilit ekranı widget bölümünün açıklaması iki satıra sığmadığı için kısaltıldı.
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı.
- **Doğrulama:** Gerçek ekranda görülenler: İndirme takibi uçtan uca (sahte Safari `.download` paketi ilerleme halkasıyla, sahte Chrome `.crdownload` "3 MB → 12 MB" metniyle yan yana göründü, bitince iki yeşil onay çıkıp 4 sn sonra kayboldu); AI ajanı aktivitesinde sahte Gemini CLI oturumu "Gm" rozeti ve "Write +5 −1 Yeni.swift" ile göründü, Claude Code aktivitesi geri geldi; Ayarlar > Araçlar'da Komut Paleti kısayol kartı (kayıt alanı, iki hazır düğme, Varsayılana dön), Görüşme kontrolleri kartındaki "Desteklenen uygulamalar" listesi ve İndirme takibi kartı; Ayarlar > Özelleştirme'de "İzlenen ajanlar" altı anahtarlı ızgara ve "Kilit ekranı widgetları" bölümü (dokuz tür, yukarı/aşağı okları). Denenemeyenler: gerçek tuş basışı, gerçek AirPods bağlanması, gerçek görüşme ve toplantıya katılma, Dosya Rafı alt menüleri ve kırpma formu (sağ tık gerektirir), gerçek kilit ekranı (screencapture kilitliyken çalışmaz).
- **Not:** Yöntem: dağıtık debug bildirimleri + `screencapture`; uygulama harici disk kopmalarına karşı dahili diskteki kopyadan (`~/.cache/mm-glass-test/dist`) çalıştırıldı. Mac Düşük Güç Modu'ndayken cam düz koyu yüzeye düştüğü için "açık cam" bekleyen çizim testleri düşer; bu bir kod hatası değildir.

### 2026-11-08 — Dynamic Island ana sekmesinde dolu widget karoları

- **Kısa tanıtım:** Ada ana sekmesine eklediğin widgetlar artık dashboard'daki 2x2 görünümleriyle çizilir: Güç Merkezi başlığı, pil halkası ve Giren/Çıkan satırı; Uygulama Trafiği indirme/yükleme hızları ve en çok kullanan uygulama; Pano Geçmişi son kayıt listesi. Önceden karo 146 pt olmasına rağmen yalnızca 81 pt'lik 1x1 tarifi ortada küçücük duruyordu. Geniş (iki birimlik) karo eskisi gibi 4x2 tarifini kullanır.
- **Durum:** Geliştirme sürümünde (`feature/liquid-glass`), henüz yayımlanmadı. Tarif seçimi artık karoyu en çok dolduran boyutu seçer; %75'ten fazla küçülecek tarifler elenir, bu yüzden 2x2 %85 ölçekle, okunur kalarak sığar.
- **Doğrulama:** `IslandHomeLayoutTests` 13 test geçti (yeni test: kare karo 2x2 ve %85 ölçek, geniş karo 4x2, yalnızca 1x1 sunan paket 1x1, aşırı küçülecek tarifler yerine 1x1). Debug derlemede gerçek ekranda ana sekme açılıp yakalandı: üç paket karosu başlıklı 2x2 görünümüyle taşmasız çizildi.
- **Ek (aynı gün):** Medya sekmesindeki oynatıcı artık 480 pt'lik bir sınırda ortalanmak yerine satırın tamamını kaplıyor; kapak sol kenara yaslanır, ilerleme çubuğu sağ kenara kadar uzar. Kuyruk veya şarkı sözü sütunu varsa kalan genişliği alır. Gerçek ekranda medya sekmesi açılıp yakalandı; `Island` süzgeçli 82 test geçti.

### 2026-11-08 — Doğrulanmamış özelliklerin ikinci gerçek ekran turu

- **Kısa tanıtım:** Rakip raporundaki "kodda var, ekranda görülmedi" listesinden bu makinede izinsiz denenebilenler debug kancalarıyla gerçek ekranda çalıştırıldı.
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı.
- **Doğrulama:** Görülenler: Finder servisi "MacMaxxing rafına ekle" sistem servis kaydında (pbs) görünüyor; MCP sunucusu açılınca 127.0.0.1'de dinliyor ve belirteçsiz veya yanlış belirteçli isteklere 401 veriyor; Uygulama kaldırıcı penceresi uygulamaları boyut ve son kullanımla listeliyor, açık uygulamayı ve sistem uygulamalarını kaldırılamaz işaretliyor; Hızlı terminal menü çubuğunun altında cam panel olarak açılıyor; "Ekranı yakala" 3420×2214 rozetiyle yakalama sonucunu gösterdi (Ekran Kaydı izni verili); tarayıcıdaki video için medya aktivitesi kapak, başlık ve 10 sn atlama düğmeleriyle çentikte çıktı. Denenemeyenler: Erişilebilirlik izni verilmediği için pencere yaslama, bildirim yansıtma, seçim çubuğu, eylem halkası ve görüşme kartı düğmeleri; Xcode derleme izleyicisi (SwiftPM paketiyle xcodebuild `Logs/Build` manifesti üretmedi, gerçek .xcodeproj gerekir); gerçek Music/Spotify oturumu (kullanıcının sesini açmamak için çalınmadı); AirDrop, LocalSend cihazı, ikinci ekran, trackpad, kilit ekranı, Touch ID, Intel, macOS 14/15.

### 2026-11-08 — Uygulama sesi hatırlanıyor ve %200'e yükseltilebiliyor

- **Kısa tanıtım:** Uygulama başına ses seviyeleri artık hatırlanıyor ve uygulama yeniden ses çaldığında kendiliğinden geri yükleniyor. Seviye %200'e kadar yükseltilebiliyor (100 % işaretli, "yükseltildi" ipucuyla), "Hatırlanan seviyeleri sıfırla" ile hepsi temizlenebiliyor. TIDAL, Amazon Music, Podcasts, Apple TV, YouTube Music, Deezer, VLC, IINA, QuickTime ve AirPlay için ad ve yedek simge tanınıyor.
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı.
- **Doğrulama:** 10 yeni test (kayıt/yükleme, kazanç sınırlama ve kırpma, kaynak kataloğu) ve mevcut ses aktarımı testleri geçti. Gerçek Spotify veya Music ile %200 yükseltme, çatlama ve geri yükleme denenmedi; ada ve pencere arayüzü ekranda görülmedi.

### 2026-11-08 — Wi-Fi, çevrimdışı, VPN ve harici disk hapları

- **Kısa tanıtım:** Çentik artık Wi-Fi bağlantısını, 5 saniyeden uzun süren çevrimdışı durumunu, VPN bağlanma ve ayrılmasını (bağlı kalma süresiyle) ve takılan harici diskleri kapasiteleriyle gösteriyor; çıkarılabilir diskler hapa dokununca güvenle çıkarılıyor. Her olay sistem göstergesi ayarlarındaki "Bağlantı ve diskler" bölümünden ayrı kapatılabiliyor.
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı. Yoklama yok, yeni izin yok; SSID konum izni olmadan okunamazsa hap yalnızca "Wi-Fi bağlandı" yazar. Bağlıyken düşük öncelikli kalıcı bir VPN hapı görünür; rahatsız ederse VPN anahtarı kapatılabilir.
- **Doğrulama:** 12 test (çevrimdışı süzgeci, VPN ve Wi-Fi geçişleri, disk hapı içeriği, iç disk ve ağ paylaşımı eleme, süre biçimi) geçti. Gerçek Wi-Fi değişimi, gerçek VPN (bölünmüş tünel dahil) ve gerçek USB disk denenmedi; "Bluetooth cihazları" canlı aktivite anahtarı kapalıysa bu haplar da kapanır.

### 2026-11-08 — Yerel ağdan dosya alma (LocalSend v2)

- **Kısa tanıtım:** "Yerel ağda gönder" artık dosya da alıyor: ayarlardan açınca bu Mac aynı ağdaki LocalSend uygulamalarında görünür. Biri dosya göndermek istediğinde çentikte kim ve kaç dosya olduğunu gösteren onay kartı çıkar; kabul edilen dosyalar Dosya Rafı'na düşer. İstersen PIN koyabilir ya da daha önce kabul ettiğin cihazları otomatik kabul edebilirsin.
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı. Alma varsayılan kapalıdır; dinleme başlayınca macOS yerel ağ izni isteyebilir. Sertifika kendinden imzalıdır (P-256); otomatik kabul göndericinin kendi bildirdiği kimliğe dayanır, güvenilmeyen ağlarda kapalı tutulmalıdır.
- **Doğrulama:** 28 test geçti: sertifika üretimi ve parmak izi, PIN ve belirteç kapıları (401/403/429), meşgul (409), zaman aşımı, 4 GB ve disk sınırları (413/507), sağlama toplamı (422), dosya adı temizleme, düz HTTP ile uçtan uca alım. Gerçek TLS el sıkışması, anahtar zincirine kimlik yazma, gerçek LocalSend telefon ve çoklu yayın denenmedi; onay kartı ajan onay kartını yeniden kullandığı için düğmeler "İzin ver / Reddet" yazar.

### 2026-11-08 — Yakalamada sabitleme ve zamanlayıcı, Rafta OCR

- **Kısa tanıtım:** Ekran yakalamalarını artık ekranda sabitleyebilir (sürüklenebilir cam panel, çift tık kopyalar, sağ tık menüsünde Kopyala, Kaydet, Opaklık), 5 veya 10 saniyelik geri sayımla yakalama başlatabilirsin. Rafa attığın görsel ve PDF'lerden tek tıkla metin çıkarılır; metin panoya kopyalanır, yanına .txt olarak kaydedilir ve Komut Paleti'ndeki OCR geçmişinden tekrar kopyalanabilir. Her şey bu Mac'te kalır.
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı. Yeni araç: `shelf-ocr`; pano "Gizli içeriği yoksay" seçeneği zaten vardı, yedi gizli işaret türü için test eklendi.
- **Doğrulama:** 29 test geçti; OCR testi "MacMaxxing 2026" yazılı görseli gerçekten okudu, PDF'te iki sayfa iki blok döndü. Gerçek yakalamayla sabitleme paneli, çentikteki geri sayım hapı ve "Sabitle" düğmesi ekranda görülmedi.

### 2026-11-16 — Arşiv Aç widgetı

- **Kısa tanıtım:** Yeni "Arşiv Aç" widgetına ZIP, RAR, 7z, TAR (.tar.gz, .tgz, .tar.bz2, .tar.xz), XAR veya CPIO arşivini sürükleyip bırakabilir ya da "Dosya seç" ile seçebilirsin; arşiv cihazında, kendi adıyla yeni bir klasöre açılır (tek üst klasör varsa ikinci kez iç içe açılmaz) ve istersen açılınca Finder'da gösterilir. Çalışan işlemi iptal edebilir, bitenleri Finder'da gösterebilir veya klasörü açabilirsin.
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı; sonraki sürümle çıkması planlanıyor. Parolalı arşivler bu sürümde desteklenmez ("Parola korumalı arşiv" uyarısı gösterilir). Arşiv ağ üzerinden hiçbir yere gönderilmez.
- **Doğrulama:** Arşiv açma testleri (ZIP, tar.gz, tek üst klasör, desteklenmeyen uzantı, `..` içeren yol, dışarı çıkan sembolik bağ, parolalı ZIP, yabancı tutamaç) ve 12 boyutun render testi eklendi; derleme ve testler ana oturumda çalıştırılacak. Gerçek 7z ve RAR arşivi ve widgetın sürükle-bırak etkileşimi bu makinede denenmedi.

### 2026-12-01 — Daha düşük boşta enerji kullanımı

- **Kısa tanıtım:** Çalan medya artık tek bir paylaşılan kaynaktan izleniyor (ada, canlı etkinlik ve widgetlar aynı akışı kullanır); ekran uykuya geçince ya da oturum devre dışı kalınca arka plan yoklamaları duruyor, uyanınca hemen yenileniyor. Ekran görüntüsü klasörü sürekli taranmak yerine değişiklik olunca izleniyor, pano tek zamanlayıcıyla kontrol ediliyor, ağ uygulamaları ölçümü 3 saniyeye indi ve metin okuyucu ile eylem halkası ekran yenilemesine bağlandı. Müzik, Spotify ve tarayıcı için AppleScript okumaları yalnızca ada paneli açıkken çalışıyor.
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı. Davranış değişmeden yalnızca boşta CPU ve uyanma sayısı azaltıldı; ölçülmüş bir enerji karşılaştırması yapılmadı.
- **Doğrulama:** Etkinlik kapısı, ortak çalan-medya sağlayıcısı (sahte akış ve saat ile), klasör izleyicisi, pano zamanlayıcısı ve zaman çizelgesi testleri geçti. Gerçek adaptör akışı, gerçek uyku/uyanış ve Etkinlik Monitörü ile enerji ölçümü bu makinede denenmedi.

### 2026-12-01 — Çakışmayan pencere kısayolları ve canlı kısayol güncellemesi

- **Kısa tanıtım:** Pencere yaslamadaki üçte bir ve üçte iki kısayolları artık ⌃⌥⇧ ile başlıyor (⌃⌥⇧D/F/G sol-orta-sağ üçte bir, ⌃⌥⇧E sol üçte iki, ⌃⌥⇧T sağ üçte iki); böylece Dikte (⌃⌥D), Emoji seçici (⌃⌥E) ve Hızlı terminal (⌃⌥T) ile çakışmıyor. Kısayolu hiç değiştirmediysen yeni değer kendiliğinden gelir; kendi seçtiklerine dokunulmaz. Ayarlar > Kısayollar'da yaptığın değişiklik özelliğin kendi ayar kartına da hemen yansır. "Arayüz metin boyutu" yüzen oynatıcıya, kilit ekranı oynatıcısına ve canlı etkinlik hapına da uygulanır; ekran başına seçilen cam türü yüzen ve kilit ekranı oynatıcısında da geçerlidir.
- **Durum:** Geliştirme sürümünde, henüz yayımlanmadı. Canlı etkinlik hapı çentikle bütünleşmesi için hep siyah kalır (cam türü uygulanmaz).
- **Doğrulama:** Tüm varsayılan kısayolların benzersizliği, eski varsayılanın taşınması ve kısayol sayfası değişikliğinin özellik modellerine ulaşması testlerle doğrulandı; gerçek ekranda canlı denenmedi.
