# MacMaxxing gizlilik açıklaması

MacMaxxing, yerel çalışan bir Mac yardımcı uygulamasıdır. Pano, dosya rafı, notlar ve Güvenli Raf içeriklerini MacMaxxing'e ait bir sunucuya yüklemez. Ağ kullanan özelliklerin alıcıları aşağıda açıklanır.

## Pano ve ekran görüntüsü geçmişi

Pano geçmişi, özellik açıkken kopyalanan metinleri, dosya yollarını ve görselleri okuyabilir. Gizli/parola yöneticisi pano işaretleri varsayılan olarak dışlanır; bütün hassas metinlerin otomatik tanınacağı garanti edilmez. Hassas içerikleri kopyalarken geçmişi kapatabilir, kayıtları silebilir veya temizleyebilirsiniz.

Kapasite ayarlardan değişir; sabitlenmiş kayıtlar ve boyut bütçesi de saklanan içeriği etkiler. Süreli geçmiş silme ve sistem panosunu temizleme ayrı ayarlardır. Geçmiş kaydını silmek asıl dosyayı veya başka uygulamada bulunan içeriği kendiliğinden silmez.

Pano ve ekran görüntüsü geçmişi, uygulama kapandıktan sonra da korunmak üzere `~/Library/Application Support/MacMaxxing/history.json` dosyasına yazılır. Metin, dosya yolu ve görsel baytları bu kayıtta bulunabilir. Dosyanın izinleri yalnızca kullanıcı hesabının erişebileceği şekilde sınırlandırılır; **bu geçmiş Güvenli Raf gibi ayrıca şifrelenmez**. Bozuk geçmiş kurtarılırken özgün içeriğin özel izinli bir yedek kopyası korunabilir.

Ekran görüntüsü rafı seçilen klasörü tarar; önizleme, yerel OCR ve işaretleme kullanabilir. Açık silme eylemi asıl görüntüyü silebilir; işaretleme kaydı seçilen dosyanın üzerine veya ayrı kopyaya yazılır. Normal uygulama kapanışında macOS ekran görüntüsü önizlemesinin önceki tercihi geri yüklenir.

## Dosyalar, notlar ve Güvenli Raf

Normal Dosya Rafı, Hızlı Notlar ve Kısa Metinler yerel olarak saklanır ve ayrıca şifreli kasa değildir. Dosya yolları, metinler ve bağlantılar içerebilir. Silme/dışa aktarma işlemleri ilgili özellik içinde yönetilir.

Güvenli Raf dosya içeriğini ve adını şifreler. Anahtara erişim macOS Keychain ve Touch ID/Mac parolasıyla kullanıcı varlığına bağlanır. Dışa aktarılan dosya artık kasanın şifreleme korumasında değildir. Anahtar kaybında mevcut içerik yeni boş kasayla değiştirilmez. Kasa kilitlenince içerikler arayüzden kaldırılır.

## İzinle kullanılan veriler

- **Takvim/hatırlatıcılar:** ilgili macOS izniyle etkinlik ve hatırlatıcılar okunur.
- **Kamera/mikrofon:** Mirror ve kayıt akışları kullanır. Mac kayıtları Movies içindeki MacMaxxing kayıt klasöründe kalır.
- **Konuşma tanıma:** Teleprompter mikrofonu ve macOS konuşma tanımasını kullanır. Çevrim içi tanıma kullanılırsa Apple'ın hizmet koşulları geçerlidir.
- **Dalga formu ses tepkisi:** "Dalga formu müziğe tepki versin" varsayılan olarak kapalıdır. Açarsanız macOS sistem ses kaydı izni istenir; çıkış sesi yalnızca bu Mac'te, bellekte kısa süreli analiz edilip 5 düzey değerine indirilir. Ses kaydedilmez, saklanmaz, paylaşılmaz; yalnızca bir dalga formu görünürken ve müzik çalarken çalışır. İzin verilmezse hazır animasyon kullanılır.
- **Erişilebilirlik:** başka uygulama pencerelerini bulma/öne getirme ve otomatik düz metin yapıştırma için kullanılabilir.
- **Apple Events:** Music, Spotify ve tarayıcı medya bilgisi/kontrolü için kullanılabilir.
- **Bluetooth/ses:** Sony kulaklık, ses cihazı kontrolleri ve uygulama ses mikseri ilgili sistem erişimini kullanır.
- **Dosya/ekran erişimi:** seçilen klasör ve özellik için gerekli izinler kullanılır. Ekran kaydı izni klasör izninin yerine geçmez.

İzin reddedilince ilgili özellik sınırlı çalışabilir. İzinler Sistem Ayarları'ndan geri alınabilir; yalnızca gereken özellik bağlamında izin istenmelidir.

## Sistem verileri

Güç, pil, süreç/CPU payı, bellek, disk, ağ, termal durum ve medya bilgisi yerel olarak okunur. Uygulama başına watt değeri CPU payından türetilmiş bir **tahmindir**, macOS'un kesin ölçümü değildir. Yerel sunucuyu durdurma kullanıcının açık eylemidir.

## Ağ kullanan özellikler

- **AI Kullanım Merkezi:** açıkken Mac'inizde yüklü Codex, Claude Code, Gemini CLI, GitHub Copilot/gh ve Cursor araçlarının mevcut oturum bilgilerini okur. Bu bilgiler ilgili aracın kendi dosyalarından (ör. `~/.codex/auth.json`, `~/.claude/.credentials.json`, `~/.gemini/oauth_creds.json`, `~/.config/github-copilot`, `~/.config/gh/hosts.yml`, Cursor'ın yerel veritabanı) veya macOS Anahtar Zinciri'nden (`/usr/bin/security` ile) alınır. Okunan oturum bilgileri yalnızca kota/kullanım bilgisi almak için ilgili sağlayıcının HTTPS uç noktalarına gönderilir: chatgpt.com, api.anthropic.com, api.github.com, cloudcode-pa.googleapis.com ve api2.cursor.sh. Süresi dolan Gemini oturumunu yenilemek için oauth2.googleapis.com, Cursor oturumunu yenilemek için api2.cursor.sh kullanılır; Gemini için Google'ın herkese açık Gemini CLI istemci kimliği kullanılır. Kimlik bilgileri başka hiçbir yere gönderilmez ve MacMaxxing tarafından saklanmaz; önbellekte yalnızca kota yanıtı tutulur. Windsurf plan bilgisi de yerel veritabanından okunur.
- **Internet Health:** gecikme/paket kaybı hedefleri ve hız testi Fast.com/Netflix; gerektiğinde Cloudflare altyapısına bağlanır. Hız testi, Fast.com'un herkese açık web token'ı ile api.fast.com'a istek gönderir. Test veri indirir ve internet kotasını etkileyebilir.
- **Video İndirici:** kullanıcının bıraktığı bağlantı ilgili siteye gönderilir. İlk kullanımda yt-dlp GitHub'dan, MP3 için FFmpeg `ffmpeg.martin-riedl.de` üzerinden indirilir; yayınlanan SHA-256 özetiyle doğrulanır. Çıktı yerel İndirilenler klasöründe kalır. Araçlar kendi lisans koşullarına tabidir.
- **Medya:** ilgili uygulama/tarayıcı ve albüm görseli kaynaklarıyla bağlantı kurulabilir.
- **Şarkı sözleri:** Ada'daki Medya sekmesinde "Sözler" yalnızca siz açınca çalışır; sanatçı, parça adı, albüm ve süre bilgisi sözleri bulmak için lrclib.net'e (LRCLIB, anahtarsız) gönderilir. Sözler yalnızca bellekte önbelleğe alınır.
- **Güncellemeler:** Sparkle `https://macmaxxing.appnor.io/sparkle/appcast.xml` adresini kontrol eder; paket dağıtım sunucusundan indirilir. Otomatik kontrol widgetlardan bağımsızdır.
- **Topluluk widgetları:** ağ yetkisi verilen manifest izin verilen alan adlarıyla sınırlı bağlantı kurabilir.

Bu servisler standart IP/istek bilgilerini görebilir. Sağlayıcıların gizlilik koşulları ayrıca geçerlidir.

## Tanılama ve mobil yardımcı uygulama

Yerel günlükler hata/izin durumlarını içerebilir. Hata bildirirken pano içeriğini, anahtarları ve kişisel dosya yolunu paylaşmayın. GitHub'a log veya görüntü yüklemek kullanıcının ayrı eylemidir.

Teleprompter mobil yardımcı uygulaması ayrı bir hedeftir. Kamera/mikrofon/Fotoğraflar ve yerel ağ izinleri kendi cihazında yönetilir. Aktarılamayan kayıt korunur; kullanıcı Fotoğraflar'a aktarabilir veya paylaşabilir. Mac sürümünün testi fiziksel mobil cihaz kabulü yerine geçmez.

Son güncelleme: 6 Ekim 2026; 1.1.7 yayın adayı.
