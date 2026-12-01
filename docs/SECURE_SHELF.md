# Güvenli Raf

Raf widgetı varsayılan olarak Güvenli Raf'ı açar. Normal Raf sekmesi mevcut dosya referanslarını korur. Güvenli widgeta veya güvenli detay alanına bırakılan dosyalar şifreli kopya olarak alınır; kaynak dosya otomatik silinmez. Kilitli/bekleyen güvenli hedef bırakmayı normal rafa aktarmaz ve yeniden bırakma açıklaması gösterir.

## Kullanım

- Touch ID veya Mac giriş parolası ile açılır; ayrı bir kasa parolası yoktur.
- Dosya, sürüklenen metin ve bağlantı eklenebilir; yeni not oluşturulur ve düzenlemeler otomatik kaydedilir.
- Görseller ve PDF'ler bellekten görüntülenir. Diğer dosyalar, kullanıcının seçtiği konuma açıkça dışa aktarılır. Dışa aktarılan kopya şifreli değildir.
- Dosya başına 256 MB, not başına 1 MB sınırı vardır. Klasörler önce ZIP yapılmalıdır. Sembolik bağlantılar kabul edilmez.
- Son kasa işleminden iki dakika sonra, ekran kilidinde, uykuya geçerken veya oturum değişince kilitlenir. Kasa arayüzündeki Kilitle düğmesi hemen kilitler.
- Uygulamanın not kopyalama düğmesiyle panoya alınan içerik, başka bir uygulama panoyu değiştirmediyse kilitlenince temizlenir. Dış uygulamaların tuttuğu kopyalar uygulamanın kontrolünde değildir.

## Saklama ve anahtar

Yerel konum: `~/Library/Application Support/MacMaxxing/SecureShelf`. Klasör 0700, kayıtlar 0600 izinlidir. Dosya isimleri, not başlıkları ve içerikler birlikte AES-GCM ile şifrelenir. Diskte rastgele UUID adları bulunur. Kayıt kimliği doğrulanmış ek veri olarak bağlanır; kayıtların yer değiştirmesi, yanlış anahtar ve değiştirilmiş içerik reddedilir. Yazmalar atomiktir. Bozuk kasa veya kayıp anahtar durumunda otomatik sıfırlama yapılmaz.

256 bit rastgele kasa anahtarı Data Protection Keychain'de `userPresence` ve `WhenUnlockedThisDeviceOnly` koşullarıyla saklanır. Uygulamanın açılış doğrulaması LocalAuthentication kullanır; anahtarın okunması da Keychain tarafından doğrulama koşuluna bağlıdır. Kilitleme oturum kimliğini değiştirir, anahtar referansını ve içerik listesini kaldırır, bekleyen doğrulama/okuma sonuçlarını geçersiz kılar. Swift/AppKit bellek kopyalarının fiziksel olarak sıfırlandığı iddia edilmez.

İlk sürüm yereldir; bulut eşitleme ve taşınabilir yedek/kurtarma yoktur. Kasa dizini otomatik yedekten hariç tutulur; anahtar silinirse şifreli içerik kurtarılamaz. Kullanıcı önemli dosyaları ayrıca dışa aktarabilir.

## İmzalama

`scripts/sign_secure_shelf.sh`, uygulamanın gerçek takım kimliğini ve sertifikasını kullanır, geçerli ve sertifikayla eşleşen Mac profilini bulup pakete ekler. Anahtarlık hakları ana uygulamaya uygulanır. Profil `SECURE_SHELF_PROVISIONING_PROFILE` ile de belirtilebilir. İmzalı bir derlemede geçerli profil yoksa derleme durur; korumayı sessizce zayıflatmaz. Ad-hoc derlemede kasa anahtarlık erişimi kullanılamaz.

GitHub yayın derlemesinde sertifikayla eşleşen Developer ID Mac profilinin base64 içeriği `SECURE_SHELF_PROVISIONING_PROFILE_BASE64` adlı Actions secret üzerinden sağlanmalıdır. CI profili geçici ve yalnızca kullanıcıya açık bir dosyaya yazar, `SECURE_SHELF_PROVISIONING_PROFILE` yolunu imzalama adımına aktarır ve iş sonunda profil ile geçici anahtarlığı temizler. Profil depoya eklenmez. Secret eksikse yayın başlamadan açık bir hata verilir; normal test derlemesi bu secret'a ihtiyaç duymaz.

Güvenli Raf'ın kopyalama düğmesi pano içeriğine gizli/geçici işaretleri ekler. MacMaxxing'in normal pano geçmişi bu içeriği, genel gizli içerik filtresi kapalı olsa bile kaydetmez. Kilitlenme yalnızca hâlâ aynı kopyayı taşıyan panoyu temizler; sonradan kopyalanan başka içerik korunur. Bu düzeltme önceki sürümlerde normal pano geçmişine alınmış kopyaları kendiliğinden silmez.

Bu Mac için Xcode otomatik imzalamayla Mac geliştirme profili hazırlanmış ve mevcut Mac geliştirici hesabına kaydedilmiştir. Developer ID dağıtımında ayrıca o dağıtım sertifikasını içeren uygun Mac profili gerekir.

## Doğrulama

`SecureShelfTests`: şifreli saklama, değiştirilmiş kayıt, yanlış anahtar, kayıt kimliği değiştirme, bozuk kasayı koruma, not düzenleme/yeniden açma, kilitliyken erişim/yazma engeli, otomatik kilit, kaynak dosyayı koruma, güvenli silme ve tüm desteklenen gerçek widget ölçülerinde %100/%200 yazı boyutuyla güvenli kenar sınırı kontrolleri. Detay görselleri 600 px genişlikte ve gerçek popup içeriği bütçesinde üretilir.

Geçici, aynı uygulama kimliğiyle imzalanan Keychain kontrolünde korumalı test anahtarının eklenmesi başarılı (`0`), doğrulamasız okuma engelli (`-25308`), test anahtarının kaldırılması başarılı (`0`).

11 Eylül 2026: son değişikliklerle 36 ilgili test geçti. `scripts/relaunch_debug_app.sh` tamamlandı; çalışan süreç proje `dist/MacMaxxing.app` yolundan ve paket imzası doğrulandı. Kullanıcı gerçek Apple doğrulamasını tamamlayıp kilidin açıldığını bildirdi; açık kasa arayüzü ayrıca görüldü. Arayüzden deneme notu oluşturuldu, otomatik kayıt ve sekme değiştirip tekrar seçerek diskten okuma doğrulandı. Normal Raf'ın eski dosyaları koruduğu görüldü. Kilitle düğmesinden sonra içerik ve düzenleyici gizlendi. Yalnızca oluşturulan deneme kaydı temizlendi. Gerçek Finder sürükle-bırak ve dışa aktarma arayüzü henüz uçtan uca denenmedi; dosya içe aktarma/kaynak koruma otomatik test kapsamındadır.
