# MacMaxxing Widget SDK (v2)

MacMaxxing'deki bütün widget'lar paket. Bir paket; bildirim dosyası (manifest), görünüm tarifleri,
isteğe bağlı yalıtılmış bir JavaScript betiği ve dil dosyalarından oluşur. Paket arayüz ÇİZMEZ:
betik yalnızca veri üretir, arayüzü her zaman MacMaxxing görünüm tarifinden kendi bileşenleriyle çizer.

Zorunlu okuma: [`PRODUCT_RULES.md`](PRODUCT_RULES.md) (özellikle §3) ve
[`WIDGET_DESIGN_STANDARD.md`](WIDGET_DESIGN_STANDARD.md). Ürün kurallarına uymayan paket teknik olarak
geçerli olsa da topluluk kataloğuna kabul edilmez. Tasarım gerekçesi:
[`superpowers/specs/2026-10-24-widget-paket-platformu-design.md`](superpowers/specs/2026-10-24-widget-paket-platformu-design.md).

## Hızlı başlangıç

```bash
cp -R Catalog/templates/starter my-widget      # başlangıç şablonu
# manifest.json içindeki "id" değerini kendi ters alan adınla değiştir
swift run mxwidget validate my-widget          # CI ile birebir aynı denetim
```

Tam çalışan, `mxwidget validate` geçen paketler:

| Paket | Ne gösterir | Konum |
| --- | --- | --- |
| Başlangıç şablonu | Düğmeyle artan, depolamada saklanan sayaç | `Catalog/templates/starter/` |
| Statik örnek | Betiksiz, yeteneksiz, alan adsız | `Catalog/examples/static/` |
| HTTP veri örneği | Tek bildirilmiş alan adından `host.fetch` | `Catalog/examples/http/` |
| Yetenek örneği | Tek yetenek (`system.timeMachine`) çağrısı | `Catalog/examples/capability/` |

Önizleme görüntüleri `docs/images/sdk/<paket>/<boyut>.png` altındadır; `mxwidget validate <dizin>
--screenshots <klasör>` ile üretilir.

## 1. Paket formatı

Kaynak dizin düzeni:

```
manifest.json
views/<boyut>.json        # 2x3.json ve 2x4.json ZORUNLU; ayrıca detail.json, settings.json
script.js                 # isteğe bağlı
locales/tr.json           # tr ve en ZORUNLU
locales/en.json
release-notes.json        # {"tr": "...", "en": "..."}  (her biri en çok 500 karakter)
test/fixtures.json        # isteğe bağlı: kuru koşu yanıtları
```

`mxwidget pack` bu dizini tek bir kanonik `.mxwidget` zarfına (envelope: manifest, views, script, locales)
çevirir. Zarf en çok **2 MiB** olabilir.

### manifest.json

| Alan | Kural |
| --- | --- |
| `schemaVersion` | `2` |
| `id` | Ters alan adı biçimi, kalıcı (`community.ornek.hava`). `app.macmaxxing.` öneki yalnızca MacMaxxing ekibinindir |
| `version` | Semantik sürüm; yayınlanmış sürümün içeriği değiştirilemez |
| `minimumHostVersion` | Gereken en düşük uygulama sürümü |
| `author` | `name` (+ isteğe bağlı `url`) |
| `presentation` | `title` ≤ 32, `summary` ≤ 120, `category` ≤ 24 karakter; gerçek bir SF Symbol (`systemImageName`); isteğe bağlı `accentHex` (`#RRGGBB`, host rol tablosuna eşler); `defaultSize`; `allowedSizes` (2x3 ve 2x4 zorunlu) |
| `componentKitVersion` | `1` veya `2`; kullanılan en yeni düğüm hangisini gerektiriyorsa o |
| `capabilities` | `[{ "name": "system.timeMachine", "version": 1 }]` — betikte gerçekten kullanılanlarla birebir aynı |
| `allowedNetworkHosts` | Betiğin bağlandığı alan adları — kullanılanlarla birebir aynı |
| `refreshIntervalSeconds` | 5 – 86 400 |
| `defaultSettings` | Ayar anahtarı → varsayılan değer (en çok 64 anahtar, 16 KiB) |
| `languages` | Verilmezse `locales/` dosyalarından türetilir |

Her boyut için bir görünüm dosyası bulunmalı (`allowedSizes` ile `views/` birebir örtüşür). `detail` ve
`settings` görünümleri isteğe bağlıdır. Bir görünüm en çok 32 düzey derin ve 2 000 düğüm olabilir.

### Dil dosyaları ve bağlama

`locales/<dil>.json` düz bir anahtar→metin sözlüğüdür. `widget.title` ve `widget.summary` anahtarları
ZORUNLUDUR (yerel başlık/özet; uygulama dili için kullanılır). Görünümde iki tür yer tutucu çalışır:

- `{{state.yol.alt}}` — betiğin `widget.setState` ile verdiği duruma noktalı yol (`state.` öneki isteğe bağlı).
  Tam sayılar kesirsiz yazılır.
- `{{t.anahtar}}` — uygulama diline göre dil dosyasından metin.

Desteklenen diller: tr, en, ar, de, es, fr, it, ja, ko, nl, pl, pt-BR, ru, uk, zh-Hans, zh-Hant.

## 2. Bileşen Kiti kataloğu

Görünümler `type` alanlı düğüm ağaçlarıdır. Ana renk, yazı tipi, boşluk ve kart kabuğu host'a aittir.
Aşağıdaki "Kit" sütunu düğümün gerektirdiği en düşük `componentKitVersion` değeridir.

| Düğüm (`type`) | Anahtarlar | Kit |
| --- | --- | --- |
| `vstack`, `hstack` | `children`, `spacing` | 1 |
| `spacer` | — | 1 |
| `text` | `text`, `style` (`title`, `value`, `body`, `caption`; `hero` kit 2), `markdown` (kit 2) | 1 / 2 |
| `value` | `label`, `value`, `unit` | 1 |
| `symbol` | `name` (SF Symbol) | 1 |
| `ring`, `bar` | `label`, `percent` (durum yolu) | 1 |
| `rows` | `items` (dizi yolu), `title`, `value` (öğe alanları) | 1 |
| `chart` | `kind` (`bar`, `line`), `series`, `isLive`; kit 2: `seriesInfo`, `legend`, `accessibilityLabel` | 1 / 2 |
| `badge` | `text`, `tone` (`neutral`, `positive`, `warning`, `critical`, `accent`) | 1 |
| `button` | `title`, `symbol`, `action`; `confirm` (başlık, ileti, yıkıcı düğme) kit 2 | 1 / 2 |
| `toggle` | `title`, `key` (`defaultSettings` anahtarı) | 1 |
| `when` | `condition` (durum yolu, doğruluk değeri), `then` | 1 |
| `list` | `items`, `id`, `title`, `detail`, `symbol`, `image`, `action`, `menu`, `selection`, `emptyText` | 2 |
| `textField` | `key`, `placeholder`, `action`, `submit`, `value` | 2 |
| `picker` | `key`, `options`, `style` (`segmented`, `menu`) | 2 |
| `stepper` | `key`, `min`, `max`, `step`, `unit` | 2 |
| `slider` | `key`, `min`, `max`, `step`, `action` | 2 |
| `checklist` | `key`, `options`, `minimum`, `maximum` | 2 |
| `appPicker` | `key` | 2 |
| `countdown` | `until`, `style` | 2 |
| `elapsed` | `base`, `rate`, `at`, `duration` | 2 |
| `progress` | `value`, `total`, `label` | 2 |
| `donut` | `items`, `label`, `value`, `unit` | 2 |
| `image` | `handle`, `fallbackSymbol`, `shape` (`rounded`, `circle`, `square`) | 2 |
| `grid` | `items`, `columns` (1–8), `thumbnail`, `title`, `action`, `menu` | 2 |
| `dragSource` | `handle`, `child` | 2 |
| `dropTarget` | `accepts` (`file`, `url`, `text`, `image`), `action`, `child` | 2 |
| `mediaTransport` | `state`, `actions` (`playPause`, `next`, `previous`, `skipBack`, `skipForward`) | 2 |
| `scrubber` | `elapsed`, `duration`, `rate`, `at`, `action` | 2 |
| `textEditor` | `handle`, `action`, `autosave` | 2 |
| `panel` | `title` (isteğe bağlı küçük başlık), `spacing`, `children` | 2 |
| `stat` | `label`, `value`, `unit`, `tone`, `style` (`value` varsayılan, `hero`) | 2 |

Bir düğmenin, listenin veya menü öğesinin `action` değeri betiğin `widget.onAction` işleyicisine gider.
Güncel sözleşme kaynağı: `Sources/MacMaxxingCore/WidgetPlatform/WidgetViewRecipe.swift`.
`list` öğelerinde isteğe bağlı `dragHandle` alanı (bir dosya `handle`'ı) satırı Finder'a/başka uygulamalara sürüklenebilir yapar.

### Modern düzen ilkelleri (kit 2)

- `text` + `"style": "hero"`: tile'ın ana değeri için büyük (34 pt), yuvarlak, sabit genişlikli rakamlı yazı; sığmazsa %40'a kadar küçülür.
  Örnek: `{"type":"text","text":"{{state.cpu}}%","style":"hero"}`
- `panel`: çocukları soluk, yuvarlatılmış bir iç yüzeyde (macOS "section" stili) gruplar; `title` küçük büyük-harfe yakın bir başlık olarak üstte durur.
  Örnek: `{"type":"panel","title":"{{t.cpu}}","children":[{"type":"bar","label":"CPU","percent":"state.cpu"}]}`
- `stat`: küçük etiket + büyük değer (+ birim); değer `tone` rengini alır (`neutral` beyaz). `"style":"hero"` değeri 34 pt yapar.
  Örnek: `{"type":"stat","label":"{{t.power}}","value":"{{state.watts}}","unit":"W","tone":"positive"}`
- Kompakt tile'lar (1x1, 2x1): host başlığı çizmez; sol üstte yalnızca ikon rozeti (dokununca ayrıntıları açar) durur ve tarif kalan alanda ortalanır
  (1x1 ortada, 2x1 dikey ortada). Bir boyutun tarifi boşsa (`spacer` ya da yalnızca spacer'lı yığınlar) host büyük ikonu ve adı kendisi çizer.
  Bu yüzden 1x1/2x1 tarifleri widget'ın ikonunu veya adını tekrarlamamalıdır.
- `ring` 3x3 ve daha büyük tile'larda ve ayrıntıda (en çok 112 pt) alanla birlikte büyür; diğer boyutlarda 52 pt kalır.

### Markdown, Return ile gönderme ve otomatik kayıt (kit 2)

- `text` + `"markdown": true`: metni küçük bir Markdown alt kümesi olarak çizer: satır içi biçimler (`**kalın**`, `*eğik*`, `` `kod` ``, `~~üstü çizili~~`),
  başlıklar (kalın satır), madde ve numaralı listeler, alıntı, çitli kod bloğu ve ayraç. Bağlantılar etkin değildir (metin kalır, adres atılır),
  görseller yalnızca alt metin olarak görünür, HTML yorumlanmaz. Kaynak 20 000 karakter / 400 satırla sınırlıdır.
- `textField` + `"submit": "<eylem>"`: Return'e basınca metin bu eyleme `.string` olarak gider ve alan boşalır. `"value": "state.yol"`: alan,
  `settings.<key>` yerine bu durum yolunu yansıtır; betik alanı doldurabilir (ör. panodan yapıştırma).
- `textEditor` + `"autosave": true`: son düzenlemeden 600 ms sonra metni tutamacına kaydeder ve `action`'ı `{handle}` ile gönderir; Kaydet düğmesi görünmez.

### Faz 1 kit sözleşme değişiklikleri

- `.body` stili en çok 2 satır gösterir; daha uzun metin kısaltılır.
- Dikey yığınlarda aralık +1 pt büyütüldü.
- Yerel anahtarlar `widget.title` ve `widget.summary` zorunludur.
- `accentHex` doğrudan renk olarak değil, host'un rol tablosundaki en yakın role eşlenerek kullanılır;
  okunabilirliği bozan değer güvenli varsayılana döner.

Tasarım kuralları için bkz. [`WIDGET_DESIGN_STANDARD.md`](WIDGET_DESIGN_STANDARD.md).

## 3. Betik API'si

Betik, kendi `JSContext`'inde ayrı bir kuyrukta çalışır. Standart ECMAScript'e ek olarak yalnızca
`widget`, `host` ve `console.log` vardır; DOM, dosya sistemi ve doğrudan ağ yoktur. Token'lar betiğe
hiç verilmez.

| API | Açıklama |
| --- | --- |
| `widget.setState(obj)` | Görünümün okuduğu durumu değiştirir (en çok 256 KiB) |
| `widget.onAction(fn(name, payload))` | Görünümden gelen düğme/kontrol eylemleri |
| `widget.onSettings(fn(settings))` | Ayarlar değişti |
| `widget.onVisible(fn())` | Pano yeniden görünür oldu. Yetenekler yalnızca pano görünürken çalışır; yenilemeyi ve `host.on` kayıtlarını burada tekrarla |
| `widget.every(saniye, fn)` | Zamanlayıcı |
| `widget.settings` | Güncel ayarlar (salt okunur; `defaultSettings` üzerine birleşir) |
| `widget.storage.get()` / `set(değer)` | Kalıcı depolama (en çok 1 MiB) |
| `host.call(yetenek, yöntem, args)` | Bildirilmiş bir yeteneği çağırır, `Promise` döner |
| `host.on(yetenek, olay, fn(payload))` | Yetenek olayı; olay başına tek işleyici |
| `host.fetch(url, seçenekler)` | Bildirilmiş alan adına HTTPS isteği, `Promise` döner |
| `console.log` | Kayıt |

Reddedilen bir `host.call`/`host.fetch` kayda da yazılır; yine de reddi yakalayın. Yetenek kısa yolu
`host.<yetenek>.<yöntem>(...)` de kullanılabilir.

### Kurallar (statik çözümleyici denetler)

- Yetenek adı **sabit metin** olmalı: `host.call("system.timeMachine", ...)`. `host[...]` veya
  hesaplanmış ad `script.dynamicHostAccess` bulgusu verir.
- `fetch`/`host.fetch` adresi `https://` ile başlayan **sabit metin** olmalı (`script.dynamicFetchURL`).
- Kullanılan yetenek/alan adı manifestte bildirilmeli (`capability.undeclared`, `host.undeclared`);
  bildirilen ama kullanılmayan da hatadır (`capability.unused`, `host.unused`).
- Küçültülmüş/karartılmış kod reddedilir: satır başına en çok 1 000 karakter.
- Kullanıcı eylemiyle başlayan çağrılar `userInitiated` işaretlenir; hassas yetenekler buna bakabilir.

## 4. Sınırlar

| Sınır | Değer |
| --- | --- |
| Tek betik çağrısı | 250 ms |
| Betik yüklenmesi (başlatma) | 1 s |
| `setState` durumu | 256 KiB |
| `widget.storage` | 1 MiB |
| Çağrı başına bellek büyümesi | 128 MiB (aşılırsa widget askıya alınır) |
| Hata penceresi | 10 dk içinde 3 hata → 10 dk askı |
| Paket zarfı | 2 MiB |

Topluluk betikleri her zaman yürütme süre sınırlayıcısı altında çalışır; sınırlayıcı yoksa hiç çalışmaz.

### ReDoS notu

JavaScriptCore çalışmakta olan bir düzenli ifadeyi yarıda kesemez. `(a+)+$` gibi **katastrofik geri izleme**
yapan bir ifade yaklaşık 2,2 sn sonra sonlanır ve ancak o zaman süre ihlali sayılır
(`call-time`): kuru koşu bu paketi reddeder, çalışma zamanında widget askıya alınır. Girdisi dış veri
olan ifadelerde iç içe nicelik belirteçlerinden (`(x+)+`, `(x*)*`, `(x|x)+`) kaçının; mümkünse `indexOf`/
`split` kullanın, ifadeleri sabit uzunluklu girdiyle sınırlayın.

## 5. Yetenekler ve izin kategorileri

Paket yalnızca MacMaxxing'in sunduğu yetenekleri kullanabilir; yeni yetenek adı icat edemez. Kurulum
ekranı bildirilen yetenekleri ve alan adlarını listeler, izin kategorisi olan her yetenek için kullanıcıdan
onay ister. Tablo `Sources/MacMaxxingApp/WidgetPlatform/Capabilities/` içindeki kayıtlardan çıkarılmıştır.

| Yetenek | İzin kategorisi |
| --- | --- |
| `app.open` | — |
| `power.metrics` | — |
| `system.health` | — |
| `system.timeMachine` | — |
| `app.commands` | `appControl` |
| `system.awake` | `appControl` |
| `system.controls` | `appControl` |
| `calendar.events` | `calendar` |
| `reminders.list` | `reminders` |
| `camera.studio` | `camera` |
| `clipboard.history` | `clipboard` |
| `devices.batteries` | `bluetooth` |
| `sony.headphones` | `bluetooth` |
| `files.shelf` | `fileRead` |
| `screenshots.history` | `fileRead` |
| `system.localServers` | `localProcessControl` |
| `power.processes` | `processRead` |
| `network.apps` | `processRead` |
| `network.control` | `networkControl` |
| `network.health` | `network` |
| `media.nowPlaying` | `mediaControl` |
| `secure.shelf` | `secureVault` |
| `teleprompter` | `speechRecognition` |
| `video.download` | `executableDownloads` |
| `ai.usage` | `accountCredentials` |
| `github.notifications` | `accountCredentials` |
| `weather.current` | `location` |
| `focus.timer` | `notifications` |
| `window.layout` | `accessibility` |
| `screen.recorder` | `screenRecording` |
| `notes.scratchpad` | `notes` |
| `dev.tools` | — |
| `files.archive` | `fileRead` |
| `apps.portable` | `shellCommand` |

İzin kategorileri (`WidgetPackageCapability`): `network`, `shellCommand`, `calendar`, `reminders`,
`bluetooth`, `microphone`, `camera`, `fileRead`, `processRead`, `accessibility`, `notifications`,
`clipboard`, `mediaControl`, `speechRecognition`, `secureVault`, `executableDownloads`, `appControl`,
`localProcessControl`, `accountCredentials`, `networkControl`, `location`, `screenRecording`, `notes`. `network` ve `notifications` dışındakiler hassastır ve
paket başına ayrı onay ister. `host.fetch` için ayrıca `allowedNetworkHosts` bildirimi gerekir.

### Ağ yetenekleri

| Yetenek | Metot | Girdi → çıktı |
| --- | --- | --- |
| `network.apps` (`processRead`, yalnızca dashboard görünürken) | `top` | `{limit?: 1…20 (varsayılan 6), sort?: "total"\|"down"\|"up"}` → `{items:[{id, name, bundleID?, icon?, downBps, upBps, totalIn, totalOut}], totalDownBps, totalUpBps}` |
| `network.control` (`networkControl`) | `status` | – → `{engine: "unavailable"\|"needsApproval"\|"disabled"\|"ready", rules:{<id>:{blocked, limitKBps?}}, blockCount, limitCount}` |
| | `setBlocked` | `{id, blocked}` → `{ok}` (yalnızca kullanıcı eylemiyle) |
| | `setLimit` | `{id, kbps \| null}` → `{ok}`; `kbps` 16…1048576 KiB/sn aralığına sıkıştırılır (yalnızca kullanıcı eylemiyle) |
| | `enableEngine` | – → `{ok, engine}` (yalnızca kullanıcı eylemiyle) |

`id` uygulamanın en dıştaki `.app` paketinin bundle kimliğidir (bundle'ı olmayan süreçte süreç adı).
`network.control` kural değişince ve motor durumu değişince `changed` olayını gönderir
(`host.on("network.control", "changed", …)`; yük `status` çıktısıyla aynıdır). Kurallar motor hazır
olmasa da saklanır, motor hazır olunca uygulanır; MacMaxxing'in kendisi için kural konamaz.

## 6. Kuru koşu ve test verisi

`mxwidget validate` betiği kayıt tutan sahte bir host'ta bir kez çalıştırır: yükleme süresi, en yavaş
çağrı, bellek büyümesi ve durum boyutu ölçülür; her `widget.every` işleyicisi bir kez çağrılır
(`onAction` çağrılmaz). Fixture olmayan yetenekler `null`, fixture olmayan `host.fetch` ise
`{status: 503, body: ""}` döner — betik bu durumlarda çökmeden çalışmalıdır. `test/fixtures.json`:

```json
{
  "capabilities": { "system.timeMachine": { "summary": "2 saat önce" } },
  "fetch": { "https://api.ornek.com/v1/x": { "status": 200, "body": "{}" } }
}
```

## 7. CLI: `mxwidget`

`mxwidget validate` GitHub Actions'taki katalog denetimiyle **birebir aynı** hattı çalıştırır
(okuma → statik denetimler → kayıt kuralları → kuru koşu → isteğe bağlı önizleme).

```
mxwidget validate <dizin> [--registry <dosya>] [--submitter <login>] [--published <index.json>] [--screenshots <klasör>] [--json]
mxwidget pack <dizin> [-o <dosya-veya-dizin>]
mxwidget site --packages <dizin> --registry <dosya> [--previous <dizin>] --base-url <url> --key-env CATALOG_SIGNING_KEY --out <dizin>
mxwidget revocations --source <dosya> --key-env CATALOG_SIGNING_KEY --out <dizin>
mxwidget keygen --out <dizin>
mxwidget verify <index.json> <index.json.sig>
```

`validate` başarıda `OK` yazar ve 0 döner; bulgu varsa `kod [yol]: ileti` satırları ve 1; kullanım hatasında 2.
`--json` kararlı makine çıktısı verir. Derleme: `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift run mxwidget ...`.
`site`, `revocations`, `keygen` ve `verify` katalog bakımcılarının araçlarıdır; imzalama anahtarı yalnızca
ortam değişkeninden okunur.

### Paketleme: `mxwidget pack`

`pack` önce `validate` ile aynı hattı çalıştırır (okuma → statik denetimler → kuru koşu); bulgu varsa
bulguları yazar, 1 döner ve **dosya yazmaz**. Temizse tek dosyalık `.mxwidget` zarfını yazar ve yolunu basar:

```bash
swift run mxwidget pack my-widget                  # ./<id>-<sürüm>.mxwidget
swift run mxwidget pack my-widget -o ~/Desktop     # var olan klasöre <id>-<sürüm>.mxwidget
swift run mxwidget pack my-widget -o widget.mxwidget   # tam dosya yolu (eski `--out` de çalışır)
```

Çıktı kanoniktir: aynı kaynak her seferinde aynı baytları üretir.

### `.mxwidget` dosyasını kurma

Tek bir `.mxwidget` dosyası, katalogla aynı doğrulama ve aynı onay ekranından geçerek kurulur. Üç yol vardır:

- Dosyayı çentik panosuna (dashboard) veya Widget Kütüphanesi penceresine **sürükleyip bırak**
  (dosya rafına eklenmez; bırakırken “Widget'ı kurmak için bırakın” yazar).
- Finder'da dosyaya **çift tıkla** (veya “Birlikte aç → MacMaxxing”).
- Birden fazla dosya birlikte bırakılırsa sırayla, her biri için ayrı onay ekranı açılır.

Her yolda sıra aynıdır: dosya okunur (en çok 2 MiB), statik denetimler ve betik çözümlemesi çalışır
(kuru koşu yok: dosya `test/fixtures.json` taşımaz), host'un desteklemediği yetenek varsa güncelleme istenir,
iptal edilmiş sürüm reddedilir ve ancak bunlar geçince onay ekranı açılır. **Onaydan önce hiçbir şey yazılmaz.**
Denetimden geçmeyen dosya kurulmaz; bulgular Widget Kütüphanesi'nde gösterilir.

Güven, dosyanın adından değil baytlarından belirlenir:

| Dosya | Köken | Koşul |
| --- | --- | --- |
| İmzalı katalogdaki bir kayıtla kimlik + sürüm + SHA-256 olarak **aynı** | Katalog kaydı gibi (`official` veya `community`) | Geliştirici modu gerekmez; kütüphaneden kurmakla birebir aynı güven |
| Başka herhangi bir dosya (yerel, imzasız) | `developer` (topluluk uyarısıyla) | **Geliştirici modu açık olmalı** (Widget Geliştirici paneli → “Geliştirici modu”); kapalıysa kurulum reddedilir ve panele giden bir düğme gösterilir |

Yerel bir dosya `app.macmaxxing.` kimliği alamaz; yalnızca geliştirme (`DEBUG`) derlemelerinde ekip,
resmi paketleri yerelde denemek için bu kimliği `developer` kökeniyle kurabilir ve bu kayıt yine “Resmi” rozeti
veya yerel resmi ayrıntı ekranı kazanmaz. Var olan bir paketin üstüne kurmak ayarları ve yerleşimi korur; önceki sürüm
geri dönüş için saklanır. Kurulumdan sonra widget, katalog kurulumundaki gibi ilk boş yere varsayılan boyutta eklenir.

Bulgu kodları: `package.unreadable`, `package.invalid`, `locale.missing`, `releaseNotes.invalid`,
`capability.undeclared`, `capability.unused`, `host.undeclared`, `host.unused`, `script.dynamicHostAccess`,
`script.dynamicFetchURL`, `fixtures.invalid`, `preview.failed`, `registry.officialPrefix`, `registry.idOwned`,
`registry.versionImmutable`, `registry.versionNotIncreasing` ve kuru koşu bulguları (`load-time`, `call-time` …).

## 8. Geliştirici modu

Widget Kütüphanesi → Topluluk ekranından açılır. Resmi geliştirme kataloğundaki taslakları gösterir ve
yerel, imzasız paketlerin denenmesine izin verir; aynı doğrulama hattını çalıştırır ve kullanıcıların
güvenlik kurallarını değiştirmez. Geliştirici modu dağıtım veya doğrulanmış yayın anlamına gelmez.

## 9. Yayınlama

1. Depoyu **çatalla** (fork), paketi `Catalog/packages/<id>/` altına koy.
2. Yerelde `swift run mxwidget validate Catalog/packages/<id>` çalıştır; temiz çıkmadan PR açma.
3. **Çekme isteği (PR)** aç. Otomatik kontrol aynı `mxwidget validate` hattını `--registry`, `--submitter`
   ve `--published` ile çalıştırır.
4. Kontroller geçince PR **otomatik birleşir**; ardından katalog yeniden üretilir ve **imzalı indeks**
   (`index.json` + `index.json.sig`, Ed25519) yayımlanır. Uygulama indeksi imzayla doğrular ve her
   paketi indeksteki SHA-256 ile karşılaştırır.
5. **Sahiplik:** kimlik ilk gelene aittir; yalnızca sahibi güncelleme gönderebilir. `app.macmaxxing.`
   öneki ekibe ayrılmıştır. Yayınlanmış bir sürümün içeriği değişmez; güncelleme sürümü yükseltir.
6. **İptal ve şikâyet:** sorunlu bir paket imzalı iptal listesiyle (`mxwidget revocations`) katalogdan
   düşürülür ve kurulu kopyalar devre dışı kalır. Kullanıcılar ve bakımcılar depodaki sorun kaydıyla şikâyet eder.

Topluluk widget'ı kullanıcıya "kendi sorumluluğunuzda kullanın" uyarısıyla gösterilir; "doğrulanmış"
rozeti ayrıca kod incelemesi gerektirir.

## 10. v1 uyumluluğu

`schemaVersion: 1` JSON paketleri (`staticSnapshot`, `httpJSON`, `commandJSON`, `hostCapability`)
çalışmaya devam eder: host onları betiksiz bir v2 zarfına yükseltir (`componentKitVersion: 1`, birincil
metin + ikincil metin + satırlar görünümü) ve v1 kurallarını uygular. Yeni paketler v2 yazmalıdır; v1
biçimi yeni özellik almaz.
