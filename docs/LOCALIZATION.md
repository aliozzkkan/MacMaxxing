# Yerelleştirme ve çeviri rehberi

MacMaxxing’in masaüstü uygulamasında `Sources/` altındaki kullanıcıya gösterilen metinler ortak yerelleştirme kaynağına bağlandı. Kapsam; Ayarlar, widgetlar, detay pencereleri, menüler, bildirimler, izin yönlendirmeleri, hata ve durum açıklamaları, erişilebilirlik metinleri ve Sony kulaklık arayüzünü içerir. Bu çalışma yeni dil çevirisi eklemez; kaynak dil Türkçedir. Kullanıcı dosya adları, müzik/etkinlik adları, dış hizmetlerden gelen içerikler ve teknik protokol değerleri çeviri kaynağına alınmaz. Bu rehber ayrı iOS yardımcı uygulamasının yerelleştirme kapsamını tanımlamaz.

İlk altyapıdaki 81 sabit `L10n.Key` anahtarı ve `selectedCount` / `templateAreas` yardımcıları korunur. Yeni metinler `L10n.tr(...)` ile tanımlanır ve kaynak dosyalardan otomatik çıkarılır. Çeviri yapmak için Swift kodunu değiştirmek gerekmez.

## Ortak kaynak ve dil seçimi

| Dosya | İşlevi |
| --- | --- |
| `Sources/MacMaxxingCore/L10n.swift` | Dil seçimi, Türkçe geri dönüş ve mevcut anlamlı anahtarlar |
| `Sources/MacMaxxingCore/LocalizedMessage.swift` | `L10n.tr` ve değişkenli metin desteği |
| `Sources/MacMaxxingCore/Resources/tr.lproj/Localizable.strings` | Sabit ve değişkenli kaynak metinler |
| `Sources/MacMaxxingCore/Resources/tr.lproj/Localizable.stringsdict` | Sayıya bağlı çoğul metinler |
| `Resources/Localizations/tr.lproj/InfoPlist.strings` | macOS izin pencerelerindeki açıklamalar |
| `scripts/extract_localizations.py` | Swift kaynaklarından Türkçe kataloğu güncelleme |
| `scripts/check_localizations.py` | Anahtar, değişken, çoğul ve dil bütünlüğü kontrolü |
| `scripts/copy_localization_resources.sh` | Ortak kaynakları debug/release uygulama paketine kopyalama |

Tüm masaüstü modülleri aynı Core kaynak paketini kullanır. `SonyHeadphonesKit` de `MacMaxxingCore` bağımlılığı üzerinden bu pakete erişir; ayrı Sony çeviri tablosu yoktur.

SwiftPM geliştirme dili `tr` olarak tanımlıdır. `L10n.bundle`, paketlenmiş uygulamada `Contents/Resources/MacMaxxing_MacMaxxingCore.bundle` konumunu; SwiftPM çalıştırmalarında `Bundle.module` kaynağını kullanır. Sistem dil tercihleri mevcut `.lproj` klasörleriyle eşleştirilir. Eksik çeviri Türkçe kaynak metne döner. Uygulama içi dil seçici yoktur; dil denemelerinde uygulamayı yeniden açın. Bölgesel sayı/tarih biçimi ile arayüz dili farklı olabilir.

Proje `swift build` ile derlendiğinden kaynak biçimi `.strings` ve `.stringsdict` dosyalarıdır; `.xcstrings` derlemesine dayanmaz.

## Geliştirici: yeni metin ekleme

```swift
import MacMaxxingCore

let title = L10n.tr("Ayarlar")
let greeting = L10n.tr("Merhaba, \(name)")
let files = L10n.tr("\(count: items.count) dosya")
let measurement = L10n.tr("Yaklaşık \(megabytes, specifier: "%.1f") MB indirildi")
```

Normal `\(expression)` metne dönüştürülür ve katalogda `%1$@`, `%2$@` gibi numaralı yer tutucular olur. Tam sayı olması tek başına çoğul kuralı başlatmaz. Dil bilgisi açısından adet belirten sayılarda `\(count: expression)` kullanın; bu değer `Int64` olarak taşınır, `%1$lld` biçimine ve `.stringsdict` çoğul tablosuna bağlanır. Yüzde, port, sürüm veya kimlik numaralarını adet gibi işaretlemeyin.

`specifier:` sayıyı `Locale.current` ile biçimler, ardından metin argümanı olarak taşır. `format:` biçim stilleri de desteklenir. Makine tarafından okunan tarih, dosya biçimi veya protokol çıktısının ayrıştırmasını kullanıcı diline göre değiştirmeyin.

Cümleyi çevrilecek parçalara bölmek yerine değişkenleri bütün cümlenin içine yerleştirin. Kullanıcının girdiği metin, dosya adı veya API yanıtı anahtar değildir; değişken olarak kalmalıdır. `L10n.tr(dynamicString)` kullanmayın: çıkarıcı kaynakta yazılı bir metin bekler.

SwiftUI ve AppKit aynı `String` sonucunu kullanır:

```swift
Text(verbatim: L10n.tr("Ayarlar"))
menuItem.title = L10n.tr("Widget ayarları")
Text(verbatim: L10n.text(.actionDetails))
```

`Text(verbatim:)`, çözülmüş sonucu başka kaynak paketinde yeniden anahtar olarak aramayı önler. Widget adı, kayıtlı ayar değeri, servis kimliği veya komut anahtarı çevrilmez. Bunlar kullanıcıya gösterilecekse ayrı çevrilmiş başlık kullanılır.

Kaynak kod değişince çalıştırın:

```sh
python3 scripts/extract_localizations.py
```

Betik yalnızca Türkçe kaynak katalogları günceller; hedef dil dosyalarını değiştirmez. `.strings` içindeki `BEGIN EXTRACTED MESSAGES` / `END EXTRACTED MESSAGES` bölümü üretilmiştir; buraya elle metin eklemeyin. `.stringsdict` içinde mevcut `template.areas` korunur, çıkarılan çoğul anahtarlar yeniden oluşturulur. Kaynak kullanım yerleri `.strings` yorumlarında bulunur.

## Çevirmen veya başka AI IDE: izin verilen dosyalar

Her hedef dil için yalnızca aşağıdaki üç dosyayı oluşturun veya güncelleyin:

```text
Sources/MacMaxxingCore/Resources/<dil>.lproj/Localizable.strings
Sources/MacMaxxingCore/Resources/<dil>.lproj/Localizable.stringsdict
Resources/Localizations/<dil>.lproj/InfoPlist.strings
```

Başlangıç olarak karşılık gelen `tr.lproj` dosyalarını kopyalayın. Örnek dil kodları: `en`, `de`, `pt-BR`, `ja`, `zh-Hans`, `zh-Hant`. Üç dosyanın tamamını çevirin.

- Anahtarları aynen koruyun. Yeni anahtarlar Türkçe cümleye benzese de bunlar sabit kimliktir; yalnızca değer tarafı çevrilir.
- Türkçe kaynakları, Swift dosyalarını, `Package.swift`, `Info.plist`, testleri, derleme betiklerini ve proje ayarlarını değiştirmeyin. Bağlamı anlamak için kod okunabilir.
- `%1$@`, `%2$lld` gibi yer tutucuların numaraları ve türleri değişmez. Hedef dil gerektiriyorsa cümle içindeki sıraları değişebilir.
- Sabit metinlerde `%100` veya `50%` olduğu gibi yazılır. Değişkenli biçimlerde gerçek yüzde işareti `%%` olmalıdır. Örneğin `%%%1$@ kaldı`, bir yüzde işareti ve bir metin argümanı içerir.
- Ürün/marka adlarını, teknik birimleri ve izin açıklamalarının erişim amacını koruyun. Yeni vaat eklemeyin. macOS’a uygun kısa, doğal ve tutarlı ifadeler kullanın.
- Kaynak cümle belirsizse kullanım yerini okuyun; çözülmeyen anlamı raporlayın. Kodda yeni düzenleme yaparak belirsizliği çözmeye çalışmayın.

Kaynak cümlede değişiklik yapılması yeni anahtar oluşturabilir. Eski çeviriyi yeni anahtara aktarırken anlamı yeniden kontrol edin; eski anahtarları bilinmeyen anahtar denetimi yakalar.

### Çoğul çevirileri

`.stringsdict` içindeki `NSStringLocalizedFormatKey`, `NSStringFormatSpecTypeKey`, `NSStringFormatValueTypeKey` ve değişken adları arasındaki bağlantıyı koruyun. Sayı türü `lld` olarak kalır. Hedef dilin gerektirdiği `zero`, `one`, `two`, `few`, `many` dalları eklenebilir; `other` her zaman gereklidir.

**Tek değişkeni tek adet olan cümle:** Çıkarıcı cümlenin tamamını `one` ve `other` dallarına koyar. Örneğin `%1$lld dosya` anahtarında İngilizce `one` değeri `%lld file`, `other` değeri `%lld files` olabilir. Türkçede dalların aynı görünmesi beklenebilir; bunu diğer dillere otomatik kopyalamayın.

**Birden fazla değişkenli cümle:** Ana cümle `NSStringLocalizedFormatKey` içindedir; adetler `%2$#@count2@` gibi ayrı çoğul değişkenlerine bağlanır. Çıkarılan dallar başlangıçta yalnızca `%lld` içerir. Çeviride adetle değişen sözcükleri de ilgili dala taşıyın. Örneğin `%1$@ ve %2$#@count2@ dosya daha` yapısı İngilizcede `%1$@ and %2$#@count2@` olabilir; `count2.one` = `%lld more file`, `count2.other` = `%lld more files`. Böylece sayıdan sonra gelen isim de doğru çoğullaşır.

Çoğul dalı yalnızca kendi sayısını `%lld` veya `%1$lld` ile kullanır. Üst cümlenin diğer argümanlarını dalın içine taşımayın. Sözcük sırası ve birden fazla sayının birlikte etkilediği dil bilgisi için cümlenin tamamını gözden geçirin.

## Davranışı metinden ayırma

Üretim yollarındaki widget kimliği, boş/izin/hata durumu, medya durumu ve uyanık tutma bilgisi çevrilmiş metinden çıkarılmak yerine durum alanları ve anlık veri modelleriyle taşınır. AI kullanım satırlarında kalan yüzde, sıfırlanmaya kalan süre ve sağlayıcı bilgileri ayrı alanlardır. Eski Türkçe başlık/durum/süre ayrıştırıcıları uyumluluk için kalabilir; yeni üretim kodu bunlara bağlanmamalıdır. Ekranda gösterilen metni karşılaştırarak hesaplama, izin veya işlem kararı eklemeyin.

## Kontroller ve uygulamada deneme

Proje kökünde:

```sh
python3 scripts/extract_localizations.py --check
python3 scripts/check_localizations.py --strict
python3 scripts/check_localization_coverage.py
python3 -m unittest discover -s scripts/tests -p 'test_check_localizations.py'
git diff --check
```

`--check`, kaynak katalogların Swift koduyla güncel olduğunu denetler. Katalog denetimi yinelenen/bilinmeyen anahtarları, değişken türü veya sırası sorunlarını, çoğul kurallarını ve Türkçe izin açıklamalarının `Info.plist` ile eşleşmesini kontrol eder. `--strict` eksik çevirileri ve karşılığı olmayan dil klasörlerini de hata sayar; bu seçenek olmadan eksikler uyarıdır. CI kaynak çıkarımını, katalog doğrulamasını ve doğrulayıcı testlerini sürüm denetiminden önce çalıştırır.

`check_localization_coverage.py`, doğrudan arayüz metni alanlarına eklenen sabit dizgeleri denetler; ortak sembol ve marka adlarını dışarıda bırakır. Her sabit değerin amacı otomatik belirlenemediğinden dolaylı ve iç içe metinler ayrıca gözden geçirilmelidir. Yeni kullanıcı metinlerini bu ayrımın dışında bırakmak yerine `L10n.tr` ile ekleyin. Kapsam denetimi bir çevirinin anlam veya görsel kalite kontrolünün yerine geçmez.

Derleme ve uygulama testlerinde proje talimatlarını izleyin. Tam Xcode gerektiğinde `xcode-select` ile seçili ya da `DEVELOPER_DIR` ile belirtilen tam Xcode kurulumunu kullanın. Kod değişikliği ve ilgili kontroller tamamlandıktan sonra:

```sh
scripts/relaunch_debug_app.sh
```

Paketlenmiş uygulamanın `Contents/Resources` klasöründe hem `MacMaxxing_MacMaxxingCore.bundle` hem de izin açıklamalarını içeren `<dil>.lproj` klasörleri bulunmalıdır. Kopyalama betiği dil klasörlerini otomatik alır; her dil için betik değişikliği gerekmez.

Gerçek çeviriler eklendiğinde widgetların desteklediği bütün gerçek boyutlarında ve detay pencerelerinde uzun metin, çoğul, boş/yükleniyor/hata durumlarını görsel olarak denetleyin. Sağdan sola yazılan dilleri ayrıca kontrol edin. Derleme veya katalog testinin geçmesi, çevrilmiş arayüzün görsel olarak doğrulandığı anlamına gelmez.
