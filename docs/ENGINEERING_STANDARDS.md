# Engineering Standards

MacMaxxing'de yeni ozellik veya davranis degisikligi bu kalite kapisindan gecmeden tamamlanmis sayilmaz.

## Degismez Kural

Her ozellik icin su soru sorulur:

> Bu is kullanici deneyimi, guvenilirlik, gizlilik, test edilebilirlik ve release kalitesi acisindan endustri standardina uygun mu?

Cevap "hayir" ise is tamamlanmis sayilmaz. Kapsam disi kalan kisim varsa PR veya commit notunda acikca "kalan risk" olarak yazilir.

## Definition of Done

- Kullanici icin net bir deger uretir.
- Basarisiz durumda sessizce bozulmaz; anlasilir bos durum veya hata mesaji vardir.
- Gizlilik etkisi acik ve minimumdur.
- Yeni saf mantik XCTest ile testlidir.
- UI metinleri kisa, anlasilir ve teknik olmayan kullaniciya uygundur.
- Ayar ekleniyorsa varsayilan degeri guvenlidir ve sanitize edilir.
- Release kontrolu `./scripts/release_check.sh` ile gecer.
- Paketleme veya dagitim degisiyorsa `.app` ve `.dmg` dogrulanir.
- Apple kimlik bilgisi gerektiren isler otomasyona hazirlanir, ama gercek sertifika olmadan tamamlandi denmez.

## UI Standardi

- Panel ilk bakista prototip gibi gorunmemeli.
- Kapsul, kart ve butonlar sabit olculere sahip olmali; metinler tasmamali.
- Ikonlu kontrollerde tooltip/help olmali.
- Koyu tema birinci sinif deneyim olmali.
- Izin gerektiren ozellikler hata gibi degil, yonlendirme gibi gorunmeli.

## Release Standardi

- Local build: `swift test`
- Release build: `./scripts/release_check.sh`
- Dagitim icin hedef:
  - Developer ID imza
  - notarized DMG
  - GitHub Release artifact
  - QA checklist

## Kapsam Disi Ama Acik Yazilmasi Gerekenler

- Apple Developer hesabi olmadan notarization tamamlanamaz.
- Farkli Mac modellerinde manuel QA otomatik testin yerine gecmez.
- macOS uygulama bazli kesin watt verisi vermedigi icin app watt degeri tahminidir.
