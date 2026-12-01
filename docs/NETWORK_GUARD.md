# Ağ Denetimi (Network Guard)

MacMaxxing Network Guard, uygulama bazında ağ trafiğini engelleyen veya hız sınırı uygulayan bir macOS sistem uzantısıdır (system extension). Uygulama bu uzantı olmadan da çalışır; uzantı yoksa yalnızca izleme (trafik görüntüleme) modu kullanılır.

## Ne yapar

Uzantı tek bir süreçte iki sağlayıcı çalıştırır ve kuralları paylaşır:

- **FilterDataProvider** (içerik filtresi): kuralı "engelli" olan uygulamaların yeni bağlantılarını düşürür.
- **TransparentProxyProvider** (şeffaf proxy): hız sınırı olan uygulamaların TCP ve UDP akışlarını kendi üzerinden geçirir ve indirme/yükleme için ayrı token bucket ile yavaşlatır. Sınırı olmayan akışlara dokunmaz (sistem işler). macOS 14'te proxy akış üstlenmez; hız sınırı macOS 15 ve üzerinde çalışır, engelleme her ikisinde çalışır.
- **XPC servisi**: MacMaxxing uygulaması kuralları `NetworkGuardXPC` üzerinden gönderir/okur. Yalnızca `com.local.MacMaxxing` kimliğiyle ve uzantıyla aynı takım imzasıyla gelen bağlantılar kabul edilir.

Kurallar `/Library/Application Support/com.local.MacMaxxing.NetworkGuard/rules.json` dosyasında (0600) saklanır ve uzantı yeniden başladığında yüklenir. MacMaxxing uygulaması ve uzantının kendi süreci hiçbir zaman engellenmez veya sınırlanmaz.

## Apple Developer portalı adımları

1. **App ID'ler** (Certificates, Identifiers & Profiles > Identifiers):
   - `com.local.MacMaxxing`: *System Extension* ve *Network Extensions* yeteneklerini açın.
   - `com.local.MacMaxxing.NetworkGuard`: *Network Extensions* yeteneğini açın.
2. **İki Developer ID provisioning profile** oluşturun (Profiles > Developer ID, platform macOS):
   - Uygulama profili: `com.local.MacMaxxing` App ID'si. Profilin yetkileri `com.apple.developer.system-extension.install` ve `com.apple.developer.networking.networkextension` içermeli; ağ uzantısı değerleri `content-filter-provider-systemextension` ve `app-proxy-provider-systemextension` olmalı.
   - Uzantı profili: `com.local.MacMaxxing.NetworkGuard` App ID'si, aynı iki ağ uzantısı değeriyle.
   - Her iki profil de imzalama sertifikanızı (Developer ID Application) içermeli ve süresi dolmamış olmalı.
3. Profilleri indirip çift tıklayarak yükleyin (`~/Library/Developer/Xcode/UserData/Provisioning Profiles` veya `~/Library/MobileDevice/Provisioning Profiles` altına yerleşir). Betikler bu klasörlerde uygun profili kendisi arar.
4. Başka bir yerdeki profilleri kullanmak için ortam değişkenleri:
   - `NETWORK_GUARD_APP_PROFILE=/yol/uygulama.provisionprofile`
   - `NETWORK_GUARD_EXTENSION_PROFILE=/yol/uzanti.provisionprofile`
5. İmzalama kimliği `DEVELOPER_ID_APPLICATION` ortam değişkeniyle (veya `scripts/select_signing_identity.sh` mantığıyla) seçilir. Ad-hoc imza (`-`) ile uzantı gömülmez.

## Derleme davranışı

`scripts/build_app.sh` ve `scripts/build_debug_app.sh`, `--deep` imzasından sonra ve `sign_secure_shelf.sh` öncesinde `scripts/embed_network_guard.sh` çalıştırır.

- İki profil de bulunursa uzantı `Contents/Library/SystemExtensions/com.local.MacMaxxing.NetworkGuard.systemextension` olarak gömülür ve imzalanır (`--options runtime`, Developer ID için `--timestamp`). Ardından `sign_secure_shelf.sh` uzantının varlığını algılar, ağ özellikli uygulama profilini seçer ve uygulama yetkilerine `system-extension.install`, `networkextension` ve app group ekler.
- Profillerden biri eksikse betik şu uyarıyı verir ve hiçbir şey gömmeden başarıyla biter: "Ağ denetimi motoru için ... bulunamadı; uygulama izleme moduyla derlendi." Uygulama yine derlenir.

## Onay akışı (System Settings)

1. Uygulamayı **/Applications** klasöründen çalıştırın. Sistem uzantıları yalnızca /Applications altındaki uygulamalardan etkinleştirilebilir.
2. Uygulamada Ağ Denetimi'ni etkinleştirdiğinizde macOS "Sistem Uzantısı Engellendi" bildirimi gösterir.
3. **System Settings > Gizlilik ve Güvenlik** bölümünde MacMaxxing Network Guard için **İzin Ver** deyin (yönetici parolası gerekebilir).
4. macOS ayrıca "içerik filtreleme" ve "VPN/proxy yapılandırması ekleme" izni isteyebilir; ikisini de onaylayın (System Settings > Ağ > Filtreler / VPN ve Filtreler).

## Kontrol

```
systemextensionsctl list
```

Çıktıda `com.local.MacMaxxing.NetworkGuard` satırı `[activated enabled]` durumunda olmalıdır. Kuralları dosyadan görmek için (yönetici yetkisiyle): `sudo cat "/Library/Application Support/com.local.MacMaxxing.NetworkGuard/rules.json"`. Günlükler için: `log stream --predicate 'subsystem == "com.apple.networkextension"'`.

Uzantıyı kaldırmak için: uygulamadan devre dışı bırakın veya `systemextensionsctl uninstall <TEAM_ID> com.local.MacMaxxing.NetworkGuard` (SIP kapalıyken geliştirme için).
