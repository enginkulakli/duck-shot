# Duck Shot v0.1.0 – Apple Watch Kontrollü Oyun Prototipi

Apple Watch Series 8 hareket sensörleriyle (60 Hz jiroskop + ivmeölçer) iPhone 15 Pro yatay ekranındaki nişangâhı gerçek zamanlı kontrol eden, tamamen özgün görselli ve düşük gecikme odaklı iOS + watchOS oyun prototipi.

> **Telif Notu:** Tüm ördekler, arka plan ve ıskalama durumunda çıkan **"Kıkırdayan Tilki"** çizgi karakteri SpriteKit `SKShapeNode` ile sıfırdan çizilmiştir. Nintendo Duck Hunt'a ait hiçbir görsel, ses veya karakter içermez.

---

## Proje Yapısı

```text
duck-shot/
├── DuckShot.xcodeproj/            # Xcode 15+ ile doğrudan açılabilir iOS + watchOS projesi
├── project.yml                    # XcodeGen şeması (isteğe bağlı yeniden üretim için)
├── Packages/
│   └── DuckShotCore/              # Saf Swift çekirdek paketi (iOS, watchOS ve Linux'ta test edilebilir)
│       ├── Sources/DuckShotCore/
│       │   ├── Models.swift               # Veri modelleri ve tanılama yapısı
│       │   ├── AimProcessor.swift         # Kalibrasyon, deadzone titreme filtresi, EMA yumuşatma, hassasiyet
│       │   ├── PinchFireDetector.swift    # Series 8 uyumlu sensör tabanlı parmak birleştirme algılayıcısı
│       │   ├── TelemetryTracker.swift     # Sensör/aktarım Hz, RTT gecikmesi, eski paket eleme, yanlış ateşleme
│       │   ├── PacketCodec.swift          # WatchConnectivity kompakt paket kodlayıcı
│       │   └── GameEngine.swift           # Ördek hareketi, çarpışma, düşme ve maskot durumu
│       └── Tests/DuckShotCoreTests/
├── Sources/
│   ├── DuckShotApp/               # iOS 17+ (iPhone 15 Pro – yatay ekran)
│   └── DuckShotWatchApp/          # watchOS 10+ (Apple Watch Series 8)
└── README.md
```

---

## Özellik Özeti

1. **Oyun Mekanikleri (iOS / SpriteKit)**
   - Yatay (Landscape) kilitli ekran, gökyüzü, hareketli bulutlar ve çimenlik alan.
   - Rastgele yönlerde uçan özgün vektör ördekler, vurulunca dönerek düşme + tüy parçacıkları + puan artışı.
   - Iskalama durumunda çimenlerin arkasından çıkıp oyuncuyla dalga geçen özgün **Kıkırdayan Tilki** çizgi karakteri.
   - iPhone 15 Pro için Core Haptics isabet/ıskalama titreşimi.

2. **Apple Watch Series 8 Kontrolü (watchOS / CoreMotion)**
   - `CMMotionManager` ile **60 Hz** hedefiyle jiroskop + ivmeölçer (`CMDeviceMotion`).
   - Series 8'de bulunmayan sistem jest API'lerine **bağımlı değildir**; parmak birleştirme (başparmak + işaret parmağı) yüksek geçiren ivme darbesi + jerk + açısal hız reddiyle (`PinchFireDetector`) saf Swift'te algılanır.
   - Parmak algılaması güvenilir olmadığında saat ekranında büyük **"ATEŞ ET"** (dokunarak ateş etme) düğmesi her zaman hazırdır; parmak algılama açılıp kapatılabilir ve eşiği (*Hassas / Orta / Sert*) değiştirilebilir.
   - **"Kalibre Et"** düğmesi mevcut bilek pozisyonunu ekranın merkezine `(0.5, 0.5)` sabitler.
   - Ateş edildiğinde `WKInterfaceDevice.current().play(.click)` ile anlık saat titreşimi verir.

3. **Düşük Gecikmeli WatchConnectivity Bağlantısı**
   - **Tek in-flight (son-değer-kazanır) hareket gönderimi:** Önceki hareket paketi henüz ulaşmadan yeni sensör örneği gelirse kuyruğa yığılmaz; yalnızca en güncel paket saklanıp gönderilir.
   - **Sıra numarası ve yaş filtresi:** iPhone tarafında eski sıra numaralı veya >250 ms gecikmiş hareket paketleri atılır.
   - **Anlık ateş önceliği:** Ateş ve kalibrasyon paketleri hareket kuyruğunu beklemeden ayrı kanaldan gönderilir.
   - **Otomatik yeniden bağlanma:** Kopmalarda `WCSessionDelegate` ve 2 saniyelik izleyici oturumu yeniden etkinleştirir.
   - **RTT/2 gecikme ölçümü:** Saniyede bir ping/pong ile saat farkından bağımsız gerçek gecikme ölçülür.

4. **Canlı Tanılama Ekranı (iPhone -> "Tanılama")**
   - Bağlantı durumu
   - Sensör frekansı (Hz)
   - Veri aktarım frekansı (Hz)
   - Ölçülebilen iletişim gecikmesi (son ve ortalama ms)
   - Canlı jiroskop değerleri (`X`, `Y`, `Z` rad/s)
   - Algılanan son ateş hareketi (kaynak, darbe şiddeti G, zaman, toplam sayı)
   - Yanlış ateşleme sayısı + tek dokunuşla **"Yanlış Ateşleme (+1)"** (hem oyun ekranında hem tanılama ekranında)

---

## Kurulum Talimatları (Apple Silicon MacBook Air + Xcode)

### Gereksinimler
- Apple Silicon MacBook Air (macOS 14+ önerilir)
- **Xcode 15.0 veya üzeri** (iOS 17+ ve watchOS 10+ SDK'ları yüklü)
- **iPhone 15 Pro** (iOS 17+, Geliştirici Modu açık)
- **Apple Watch Series 8** (watchOS 10+, iPhone ile eşleşmiş, Geliştirici Modu açık)
- Apple ID (ücretsiz kişisel Apple Developer hesabı yeterlidir)

### Adım 1: Projeyi Açma
```bash
git clone https://github.com/enginkulakli/duck-shot.git
cd duck-shot
open DuckShot.xcodeproj
```
*(İsteğe bağlı: XcodeGen kullanıyorsanız `xcodegen generate` ile projeyi `project.yml` dosyasından yeniden üretebilirsiniz.)*

### Adım 2: İmzalama (Signing) Ayarları
1. Xcode'da sol panelden **DuckShot** projesini seçin.
2. **TARGETS -> DuckShot -> Signing & Capabilities**:
   - **Automatically manage signing** işaretli olsun.
   - **Team** olarak kendi Apple Developer hesabınızı seçin.
   - Gerekirse `Bundle Identifier` alanını benzersiz bir değerle güncelleyin (ör. `com.<adiniz>.duckshot`).
3. **TARGETS -> DuckShotWatch -> Signing & Capabilities**:
   - Aynı **Team**'i seçin.
   - `Bundle Identifier` alanının iOS paket kimliğinin `.watchkitapp` uzantılı hali olmasına dikkat edin (ör. `com.<adiniz>.duckshot.watchkitapp`).
   - Bundle ID'yi değiştirdiyseniz `Sources/DuckShotWatchApp/Info.plist` içindeki `WKCompanionAppBundleIdentifier` değerini yeni iOS Bundle ID ile eşleştirin.

### Adım 3: Gerçek Cihazlara Yükleme ve Çalıştırma
1. iPhone 15 Pro'yu USB-C kablosuyla Mac'e bağlayın ve cihazda "Bu Bilgisayara Güven" onayını verin.
2. Üst şema seçiciden **DuckShot** şemasını ve hedef olarak kendi **iPhone 15 Pro** cihazınızı seçin, ardından **Run (`⌘R`)** ile çalıştırın.
   - iOS uygulaması yüklenirken gömülü **DuckShotWatch** uygulaması da eşleşmiş Apple Watch Series 8'e otomatik olarak aktarılır.
3. Apple Watch'ta **Duck Shot Watch** uygulaması otomatik açılmazsa saatin uygulama listesinden açın (veya Xcode'da **DuckShotWatch** şemasını seçip doğrudan saate `⌘R` ile çalıştırın).
4. İlk kurulumda iPhone'da *Ayarlar -> Genel -> VPN ve Aygıt Yönetimi* altından geliştirici profiline güvenmeniz gerekebilir.

---

## Gerçek Cihaz Saha Test Talimatları

1. **Bağlantı Kontrolü:**
   - İki uygulamayı da ön planda açın.
   - iPhone üst çubuğunda ve Watch üst satırında yeşil **Bağlı** durumunu doğrulayın.
2. **Kalibrasyon & Nişangâh Testi:**
   - Bileğinizi iPhone ekranına doğru doğal bir nişan pozisyonunda tutun ve Watch'ta **Kalibre Et** düğmesine basın.
   - iPhone ekranında *"Nişangâh Merkezlendi"* uyarısı çıkmalı ve nişangâh ekranın ortasına gelmelidir.
   - Bileğinizi sağa/sola ve yukarı/aşağı çevirerek gecikmeyi ve akıcılığı test edin.
   - Gerekirse iPhone'da **Ayarlar** panelinden *Hassasiyet*, *Hareket Yumuşatma (EMA)*, *Titreme Filtresi (Deadzone)* ve eksen ters çevirme seçeneklerini bileğinize göre ince ayarlayın.
3. **Parmak Birleştirme (Pinch) ve Yedek Ateş Testi:**
   - Watch'ta **Parmak Ateşi** açıkken başparmak ve işaret parmağınızı seri şekilde birbirine vurun.
   - Saat hafifçe titreşmeli ve iPhone'da ateş tetiklenmelidir.
   - Çok fazla yanlış tetikleme olursa Watch'ta eşiği **Sert** yapın; algılanmakta zorlanırsa **Hassas** yapın.
   - Her yanlış tetiklemede iPhone'daki **Yanlış Ateşleme (+1)** düğmesine basarak gerçek yanlış pozitif oranını ölçün.
   - Alternatif olarak saat ekranındaki büyük kırmızı **ATEŞ ET** düğmesiyle dokunarak ateş etmeyi test edin.
4. **Tanılama Metrikleri Doğrulaması:**
   - iPhone'da **Tanılama** ekranını açın ve şu değerleri gözlemleyin:
     - Sensör frekansının ~60 Hz civarında olması
     - Veri aktarım frekansının WatchConnectivity üzerinden akıcı ilerlemesi (tipik 20–50 Hz)
     - İletişim gecikmesi (ms) ve elenen eski paket sayısı
     - Canlı jiroskop `X / Y / Z` değerlerinin bilek hareketiyle değişmesi
5. **Bağlantı Kopma / Yeniden Bağlanma Testi:**
   - Watch uygulamasını kısa süre arka plana alıp tekrar öne getirin; durumun *Yeniden Bağlanıyor* -> *Bağlı* geçişini otomatik yaptığını doğrulayın.

---

## Çekirdek Birim Testlerini Çalıştırma

Saf Swift çekirdek paketi (`DuckShotCore`) hem Mac'te hem Linux'ta doğrudan test edilebilir:

```bash
swift test --package-path Packages/DuckShotCore
```

---

## Alternatif Düşük Gecikmeli İletişim Yöntemleri Araştırması (v0.2 İçin)

WatchConnectivity (`sendMessageData`) kurulum gerektirmediği ve Apple Watch <-> iPhone arasında yerleşik çalıştığı için v0.1.0'da birincil kanal olarak seçilmiştir; ancak Bluetooth üzerinden tipik tek yön gecikmesi **20–60 ms** ve pratik paket hızı **25–45 Hz** aralığındadır. Gerçek cihaz testlerinde gecikme hedefin üzerinde kalırsa v0.2'de şu iki alternatif değerlendirilebilir:

| Yöntem | Beklenen Gecikme | Pratik Hız | Artıları | Eksileri / watchOS Kısıtları |
| :--- | :--- | :--- | :--- | :--- |
| **WatchConnectivity (`sendMessageData`)** *(v0.1.0)* | ~20–60 ms | 25–45 Hz | Sıfır ağ/izin kurulumu, otomatik eşleşme | Sistem aracı katmanı ek gecikme ekler, yüksek Hz'de tıkanabilir (latest-wins ile azaltıldı) |
| **CoreBluetooth (BLE GATT Notification)** | ~15–30 ms | 30–60 Hz | Doğrudan GATT notify, çok düşük paket boyutu (12–20 bayt) | iPhone `CBPeripheralManager` + Watch `CBCentralManager` gerektirir, ek Bluetooth izni ve arka plan yönetimi ister |
| **Network.framework (Yerel Wi-Fi UDP / Bonjour)** | ~3–12 ms | 60+ Hz | En düşük gecikme ve gerçek 60 Hz akışı, paket birikmesi yok | Her iki cihazın aynı Wi-Fi ağında olması gerekir; watchOS pil tasarrufu için Wi-Fi'yi agresif kapatabilir |

**Öneri:** Önce v0.1.0'da `Tanılama` ekranıyla gerçek iPhone 15 Pro + Apple Watch Series 8 üzerinde WatchConnectivity gecikmesini ölçün. Ortalama gecikme >50 ms çıkarsa v0.2'de aynı `WatchPacket` protokolü üzerine **CoreBluetooth (BLE GATT)** veya aynı Wi-Fi için **NWConnection (UDP)** taşıyıcı katmanı eklenebilir.

---

## v0.2.0 – Parmakla Ateşleme Araştırması ve Geliştirmeleri

### 1. v0.1.0 `PinchFireDetector` Neden Gerçek Cihazda Çalışmadı?
- v0.1.0'da `impulseThresholdG = 0.34 G` ve `jerkThresholdG = 0.24 G` eşikleri kullanılmıştı.
- Apple Watch bileğe takılıyken başparmak + işaret parmağı birleştirmesi bilekte **0.34 G** gibi yüksek bir ivme oluşturmaz; tendon hareketi ve parmak teması tipik olarak **~0.03–0.14 G** aralığında çok kısa süreli bir mikro-darbe üretir.
- Ayrıca `baselineAlpha = 0.22` taban filtresi sinyali gereğinden hızlı sönümlüyordu.
- **v0.2.0 çözümü:** Yavaş DC-engelleyici filtre (`baselineAlpha = 0.08`), gerçekçi varsayılan eşikler (`0.068 G` darbe / `0.042 G` jerk), hızlı nişan dönüşlerini eleyen **darbe/jiroskop oranı (`minImpulseToGyroRatio`)** filtresi ve kullanıcıya özel **20 tekrarlı kalibrasyon profili**.

### 2. Apple Watch Series 8 Alternatif Jest ve AssistiveTouch Analizi
- **AssistiveTouch (Parmak Birleştirme):** Apple Watch Series 8'de sistem genelinde AssistiveTouch parmak birleştirme özelliği bulunur ve Apple bu özellikte optik PPG (tendon/kan akışı) + yüksek hızlı IMU füzyonu kullanır. Ancak **Apple, 3. parti uygulamalara doğrudan AssistiveTouch "Pinch" olayı veya ham PPG tendon verisi API'si sunmaz.**
- **Dolaylı kullanım yolu:** Kullanıcı Apple Watch'ta *Ayarlar -> Erişilebilirlik -> AssistiveTouch -> El Hareketleri -> Parmak Birleştirme* eylemini **Dokunma (Tap)** olarak atarsa, uygulamadaki odaklanabilir **ATEŞ ET** düğmesi (erişilebilirlik etiketi eklenmiştir) AssistiveTouch ile dolaylı tetiklenebilir.
- **SwiftUI `handGestureShortcut(.primaryAction)`:** Sistemin evrensel Çift Dokunuş (Double Tap) donanımı yalnızca **Series 9 / Ultra 2 ve üzeri** modellerde desteklenir; Series 8'de çalışmaz.

### 3. Örnekleme Hızları Değerlendirmesi (60 Hz vs 100 Hz vs 200/800 Hz)
- **`CMMotionManager` 60 Hz (`1/60 s`) vs 100 Hz (`1/100 s`):** Series 8 üzerinde `CMMotionManager` gerçek zamanlı olarak **100 Hz'e kadar** destekler ve her örneği anlık teslim eder. 100 Hz (10 ms periyot), kısa parmak darbelerini yakalamada 60 Hz'e (16.7 ms) göre belirgin avantaj sağlar; Watch uygulamasında her iki hız da seçilebilir.
- **`CMBatchedSensorManager` (200 Hz DeviceMotion / 800 Hz Accelerometer):** Series 8'de desteklenir ancak saniyede 1 kez toplu (batch) veri teslim ettiği (~1000 ms gecikme) ve aktif bir HealthKit Workout oturumu gerektirdiği için **gerçek zamanlı ateşlemeye uygun değildir**.

### 4. 20x Parmak Kalibrasyonu ve Ham CSV Dışa Aktarma Testi
1. Apple Watch uygulamasında **Sensör Hızı** olarak önce **100 Hz (Maks)** (ve karşılaştırma için **60 Hz**) seçin.
2. **20x Parmak Kalibrasyonu** düğmesine dokunun ve **Başlat** deyin:
   - **Aşama 1 (5 sn):** Normal nişan alır gibi bileğinizi hareket ettirin (parmak birleştirmeyin).
   - **Aşama 2 (1/20 .. 20/20):** Her denemede 1 kez başparmak + işaret parmağınızı birleştirip **Deneme X/20 Kaydet** düğmesine basın.
3. 20 deneme bittiğinde:
   - Normal bilek gürültüsü (P95) ile parmak birleştirme darbeleri (P25/Medyan) karşılaştırılır, kişiselleştirilmiş eşik otomatik uygulanır.
   - Tüm ham ivmeölçer (`raw_acc_*`), kullanıcı ivmesi (`user_acc_*`), ham jiroskop (`raw_gyro_*`), `rot_rate_*`, `pitch/roll/yaw`, `hp_mag_g`, `jerk_g` ve `detector_fired` sütunları CSV olarak otomatik iPhone'a (`WCSession.transferFile`) aktarılır.
4. iPhone'da **Tanılama** ekranını açın:
   - **Parmak Kalibrasyon Özeti (20x)** bölümünde ayrım oranını (SNR) inceleyin.
   - **Ham Sensör CSV Kayıtları** bölümünden **Paylaş** (`ShareLink`) ile CSV dosyasını AirDrop veya Dosyalar üzerinden MacBook Air'e aktarıp analiz edin.

---

## Doğrulama Durumu (Şeffaf Rapor)

- **Linux (Swift 6.4.3) üzerinde doğrulananlar:**
  - `DuckShotCore` paketi derlendi ve **13/13 birim testi** (v0.2.0 mikro-darbe algılama, jiroskop oranı reddi, CSV dışa aktarımı ve 20-tekrarlı kalibrasyon profili dahil) başarıyla geçti.
  - Tüm iOS ve watchOS Swift dosyaları (`HapticFeedbackManager.swift` içindeki `makePlayer(with: pattern)` düzeltmesi dahil) `swiftc -parse` sözdizimi kontrolünden 0 hatayla geçti.
- **Henüz doğrulanmayanlar (macOS + Xcode + gerçek cihaz gerektirir):**
  - `xcodebuild` ile iOS 17 / watchOS 10 SDK tam derlemesi.
  - Apple Watch Series 8 üzerinde gerçek 100 Hz / 60 Hz ham sensör kaydı, 20x kalibrasyon ayrım oranı (SNR) ve gerçek bilek üzerinde parmak birleştirme ateşleme güvenilirliği.
  - AssistiveTouch dolaylı odak/dokunma davranışının gerçek saatte doğrulanması.