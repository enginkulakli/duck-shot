# Duck Shot v0.4.2 (6) – Apple Watch kontrollü oyun

Apple Watch hareket sensörleriyle iPhone'daki nişangâhı kontrol eden iOS ve watchOS oyunu. SpriteKit sahnesi özgün çizimlerden oluşan `CartoonSprites` atlasını kullanır.

> Ördekler, arka plan ve **Kıkırdayan Tilki** bu oyun için çizilmiştir. Nintendo Duck Hunt'a ait hiçbir görsel, ses veya karakter içermez.

**[Türkçe performans incelemesi ve cihaz test planı](docs/performans-0.4.2.md)** · v0.3.0, v0.4.0 ve v0.4.1 karşılaştırması, ekran görüntüsü, test matrisi, JSON alanları ve Instruments kılavuzu.

- Telefonda **Tanılama → Performans testi**, saatte **Performans testi** ile bileşenleri ayrı ayrı kapatın. Ayarlar o cihazdaki sonraki tam açılışta uygulanır. Varsayılan olarak tüm bileşenler açıktır.
- Ölçüm sonunda telefonda **Tanılama → JSON raporu hazırla → Raporu paylaş** yolunu kullanın. Tanılamanın kapalı olduğu koşul için Xcode Instruments kullanın.
- 60 FPS hedefi ve açılış süresi bu sürüm için gerçek cihazda henüz doğrulanmadı.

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
   - Rastgele yönlerde uçan özgün çizimli ördekler, vurulunca dönerek düşme + tüy parçacıkları + puan artışı.
   - Iskalama durumunda çimenlerin arkasından çıkıp oyuncuyla dalga geçen özgün **Kıkırdayan Tilki** çizgi karakteri.
   - iPhone 15 Pro için Core Haptics isabet/ıskalama titreşimi.

2. **Apple Watch Series 8 Kontrolü (watchOS / CoreMotion)**
   - `CMMotionManager` ile **60 veya 100 Hz** hedefiyle jiroskop + ivmeölçer (`CMDeviceMotion`).
   - Series 8'de bulunmayan sistem jest API'lerine **bağımlı değildir**; parmak birleştirme (başparmak + işaret parmağı) yüksek geçiren ivme darbesi + jerk + açısal hız reddiyle (`PinchFireDetector`) saf Swift'te algılanır.
   - Parmak algılaması güvenilir olmadığında saat ekranında büyük **"ATEŞ ET"** (dokunarak ateş etme) düğmesi her zaman hazırdır; parmak algılama açılıp kapatılabilir ve eşiği (*Hassas / Orta / Sert*) değiştirilebilir.
   - **"Kalibre Et"** düğmesi mevcut bilek pozisyonunu ekranın merkezine `(0.5, 0.5)` sabitler.
   - Ateş edildiğinde `WKInterfaceDevice.current().play(.click)` ile anlık saat titreşimi verir.

3. **Düşük Gecikmeli WatchConnectivity Bağlantısı**
   - **Tek in-flight (son-değer-kazanır) hareket gönderimi:** Önceki hareket paketi henüz ulaşmadan yeni sensör örneği gelirse kuyruğa yığılmaz; yalnızca en güncel paket saklanıp gönderilir.
   - **Sıra numarası ve yaş filtresi:** Telefon, sırası geçmiş hareketleri ve bağlantıdaki en düşük gecikmeye göre 250 ms üzerinde ek gecikmesi olan hareketleri filtreler.
   - **Anlık ateş önceliği:** Ateş ve kalibrasyon paketleri hareket kuyruğunu beklemeden ayrı kanaldan gönderilir.
   - **Otomatik yeniden bağlanma:** Kopmalarda `WCSessionDelegate` ve periyodik izleyici oturumu yeniden etkinleştirir.
   - **RTT/2 gecikme ölçümü:** Saniyede bir ping/pong ile tek yönlü gecikme tahmin edilir.

4. **Canlı Tanılama Ekranı (iPhone -> "Tanılama")**
   - Bağlantı durumu
   - Sensör frekansı (Hz)
   - Saat gönderim ve telefon alım hızları (Hz)
   - Ortalama ve minimum FPS, kare süreleri, açılış, ana kuyruk gecikmeleri, CPU ve bellek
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
     - Sensör frekansının seçili 60 veya 100 Hz hedefiyle karşılaştırılması
     - Watch gönderim ve iPhone alım hızlarının ayrı ayrı kaydedilmesi
     - İletişim gecikmesi (ms) ve elenen eski paket sayısı
     - Canlı jiroskop `X / Y / Z` değerlerinin bilek hareketiyle değişmesi
5. **Bağlantı Kopma / Yeniden Bağlanma Testi:**
   - Watch uygulamasını kısa süre arka plana alıp tekrar öne getirin; durumun *Yeniden Bağlanıyor* -> *Bağlı* geçişini otomatik yaptığını doğrulayın.

---

## Çekirdek Birim Testlerini Çalıştırma

Saf Swift çekirdek paketi (`DuckShotCore`) hem Mac'te hem Linux'ta doğrudan test edilebilir:

```bash
swift test --package-path Packages/DuckShotCore
swift test --package-path Packages/DuckShotCore -c release
```

---

> Aşağıdaki bölümler eski sürümlere ait geliştirme notlarıdır. Güncel ölçüm tanımları ve doğrulama kapsamı [0.4.2 raporunda](docs/performans-0.4.2.md) yer alır.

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

## v0.3.0 – Kontrol ve Performans İyileştirmesi

### 1. Otomatik 20x Kalibrasyon ve Kalıcı Profil
- Her parmak birleştirme sonrası yeşil düğmeye elle basma zorunluluğu kaldırıldı.
- 5 saniyelik normal bilek hareketi ardından 20 tekrar **otomatik algılanır ve kaydedilir**; 20. tekrar tamamlandığında kalibrasyon otomatik biter.
- Algılanamayan zayıf hareketler 2.6 sn pencere sonunda `pinch_calibration_missed` etiketiyle yine tam sensör verisiyle CSV'ye kaydedilir.
- Hesaplanan `PinchCalibrationProfile` hem Apple Watch hem iPhone üzerinde `UserDefaults` ile kalıcı olarak saklanır.

### 2. Parmakla Ateşleme ve Titreşim Bastırma
- 100 Hz'de 2–3 örneğe yayılan parmak darbelerinin kaçırılmasını önlemek için **3-örnek kayan pencere yükselme (`windowRise`)** kontrolü eklendi.
- **Ateş Titreşimi** Watch arayüzünden açılıp kapatılabilir. Titreşim çalındığında `PinchFireDetector.notifyHapticTriggered` ile **140 ms titreşim bastırma penceresi** uygulanır; Taptic Engine darbesi asla tekrar ateşlemeye yol açmaz, ancak **220 ms cooldown + re-arm** ile hızlı ardışık ateşlemeler engellenmez.

### 3. Performans Optimizasyonu
- **Kök nedenler giderildi:**
  - `WatchSessionReceiver.currentAim` alanından `@Published` kaldırıldı; nişangâh güncellemeleri SwiftUI'yı saniyede 60 kez yeniden çizdirmeden doğrudan `GameScene` tamponuna aktarılır.
  - `diagnostics` SwiftUI yayını 5 Hz (200 ms) ile sınırlandı (bağlantı/ateş olayları anlık).
  - Watch üzerinde ham ivmeölçer ve jiroskop akışları yalnızca CSV kaydı/kalibrasyon açıkken çalıştırılır (normal oyunda CPU yükü azalır).
  - Hareket gönderimi ~60 Hz ile tavanlandı; ateş paketleri 0 ms gecikmeyle anlık gönderilmeye devam eder.
  - `GameScene` içinde canlı **FPS** ve Watch'tan gelen **sensör işleme süresi (ms)** `Tanılama` ekranında gösterilir.

### 4. Nişangâh Eksen Düzeltmesi
- Bilek eğik (ör. 45° roll) tutulduğunda dünya-eksenli Euler farklarının oluşturduğu çapraz kayma, **göreli kuaterniyon (`q_ref⁻¹ * q_cur`)** ve Euler fallback'te **roll kompanzasyonu** ile giderildi.
- Sabit tutarken titremeyi azaltıp hızlı dönüşlerde gecikmeyi artırmayan **hıza duyarlı adaptif yumuşatma** eklendi.

---

## v0.4.0 – Oyun Deneyimi ve Performans

### 1. Silah Tutuşu Hissinde Doğal Nişangâh & Hafif Hedef Yardımı
- **Yerçekimi-Hizalı Namlu Işını (`AimProcessor`)**: Kalibrasyon anında saatin önkol doğrultusu dünya yatay düzlemine kilitlenir. Apple Watch ister düz ister 90° tam tabanca tutuşu gibi dik tutulsun, sağa/sola hareket tam yatay, yukarı/aşağı hareket tam dikey gider; bileğin kendi ekseninde bükülmesi (roll) nişangâhı kaydırmaz.
- **Ayrı Yatay ve Dikey Hassasiyet + İnce Nişan Eğrisi**: `Kontrol Ayarları` ekranından yatay ve dikey hassasiyet bağımsız ayarlanabilir; `precisionCurve` (varsayılan `1.25`) küçük hareketlerde hassas nişan sağlarken hıza duyarlı adaptif filtre hızlı savurmalarda nişangâhın geride kalmasını önler.
- **Uzaktan Merkezleme & Hafif Hedef Yardımı**: iPhone üst çubuğundaki **Merkezle** düğmesi Watch'ta anında kalibrasyon tetikler. Açılıp kapatılabilen **Hedef Yardımı (Aim Assist)** uçan ördeklere yaklaştığında nazik çekim ve yeşil hedef kilidi geri bildirimi sunar.

### 2. Hızlı Ateşleme (4–5 Atış/sn Hedefi)
- **v0.3.0'da ardışık hareketlerin kaçırılma kök nedenleri**:
  1. `220 ms` cooldown + `140 ms` titreşim bastırma + katı `%55` re-arm birleşimi 200 ms aralıklı (5 Hz) seri vuruşları engelliyordu.
  2. Bastırma ve darbe anlarında `baselineAccel`'in yukarı sürüklenmesi, 3.–4. seri vuruşun `highPassMagnitude` değerini küçültüyordu.
- **v0.4.0 çözümü (`PinchFireDetector`)**:
  - `cooldownSeconds`: **150 ms**, mutlak titreşim bastırma (`hapticBlankingSeconds`): **75 ms** + ardından **45 ms yankı koruması** (eşik x1.35).
  - Bastırma sırasında `baselineAccel` dondurulur, darbe anında yalnızca %8 ağırlıkla güncellenir -> saniyede 5 seri vuruşta taban çizgisi sürüklenmez; re-arm eşiği `%72` olarak hızlandırıldı.

### 3. Apple Watch Ekran Kararması, `WKExtendedRuntimeSession` ve Bağlantı Sürekliliği
- **Yapılan iyileştirmeler**:
  - `WatchContentView.onDisappear` içindeki hatalı `controller.stop()` çağrısı kaldırıldı; yaşam döngüsü uygulama düzeyinde `@Environment(\.scenePhase)` ve `@Environment(\.isLuminanceReduced)` ile yönetilir.
  - Ekran karardığında (Always On / `.inactive`) Watch UI sadeleştirilip güncelleme yükü düşürülür, ancak sensör ve bağlantı akışı watchOS izin verdiği sürece kesilmez.
  - `WatchSessionSender` içine **0.75 sn in-flight zaman aşımı** eklendi (ekran kararması veya anlık Bluetooth kopmasında hareket kanalının takılı kalmasını önler); uyanınca `ensureConnected()` ile bağlantı anında tazelenir.
  - iPhone'da `UIApplication.shared.isIdleTimerDisabled = true` ile oyun ekranının kararması engellendi.
- **watchOS Teknik ve Politika Sınırları (Şeffaf Rapor)**:
  - **Programatik ekran açık tutma yok:** watchOS'ta `isIdleTimerDisabled` benzeri bir API bulunmaz; sistem ekran kararmasını ve "Saate Dön" (Return to Clock) süresini kullanıcı ayarlarına göre zorunlu uygular (`WKApplication.isFrontmostTimeoutExtended` watchOS 7'den beri etkisizdir).
  - **`WKExtendedRuntimeSession` sınırları:** Yalnızca `self-care` (10 dk), `mindfulness` (1 saat), `physical-therapy` (1 saat) ve `alarm` (30 dk) türlerine izin verir ve amortize CPU sınırı uygular (`exceededResourceLimits`). Apple, oyunların sahte `HKWorkoutSession` veya amacına aykırı `WKExtendedRuntimeSession` kullanmasını yasakladığı için bu projede **amacına aykırı arka plan modu eklenmemiştir**.
  - **Önerilen resmi Apple Watch ayarı:** Kesintisiz uzun oyun seansları için saatte *Ayarlar -> Ekran ve Parlaklık -> Uyanma Süresi -> 70 Saniye* ve *Ayarlar -> Genel -> Saate Dön -> Duck Shot Watch -> Özel -> 1 Saat* seçilmesi önerilir.

### 4. Özgün Çizgi Film Görselleri ve 60 FPS Performans Mimarisi
- **Ön Yüklenen Çizgi Film Dokuları (`CartoonAssetFactory`)**: Gradyan gökyüzü, ışıltılı güneş, 2 stil kabarık bulut, dağ/tepe manzarası, meşe ve çam ağaçları, kır çiçekli çimenlik, 3 tür özgün çizgi film ördeği (4 karelik akıcı kanat çırpma + şaşkın vurulma karesi), fularlı/şapkalı geliştirilmiş **Kıkırdayan Tilki** maskotu ve taktik nişangâh başlangıçta tek seferde `SKTexture` olarak üretilir (`SKShapeNode` CPU tessellation kaldırıldı).
- **Nesne Havuzları & Sıfır Tahsis (`GameScene`)**: Tüy parçacıkları, yıldız vurulma parıltısı, ıskalama halkaları ve puan etiketleri önceden oluşturulmuş havuzlardan yeniden kullanılır.
- **41 Baytlık İkili Hareket Paketi (`PacketCodec`)**: Yüksek frekanslı hareket paketleri ~220 bayt JSON yerine **41 bayt sabit ikili formatta** iletilir (~%80 daha az bant genişliği ve sıfır JSON tahsisi).
- **Modern Düşük-Yük HUD (`ContentView`)**: SpriteKit üstündeki ağır canlı bulanıklaştırma (`.ultraThinMaterial`) yerine yüksek kontrastlı hafif kapsüller ve `preferredFramesPerSecond: 60` eklendi.

---

## v0.4.1 – Kritik Performans Düzeltmesi

### 1. v0.3.0 ve v0.4.0 karşılaştırmasında incelenen olası maliyetler
1. **Açılışta ana iş parçacığındaki işlemler**
   - `ContentView`'daki `@State private var scene = { GameScene(...) }()` başlatıcısı `GameScene` içinde `CartoonAssetFactory.shared` (`init()`'te **25+ `@2x` CoreGraphics bitmap senkron çizimi**) ve `HapticFeedbackManager()` (`CHHapticEngine.start()` senkron IPC) çağrılarını ana iş parçacığında gerçekleştiriyordu.
2. **`didChangeSize` ile Tekrar Eden Dev Bitmap Üretimi:**
   - `GameScene.didMove(to:)` ve 1 kare sonraki `didChangeSize(_:)` her çağrıldığında 1704×360 px tepe ve 1704×220 px çiçekli çimen bitmap'leri ana thread'de sıfırdan çizilip GPU'ya yükleniyordu.
3. **SwiftUI `SpriteView` 5 Hz Yeniden Değerlendirmesi ve 2 sn Settings Spam:**
   - `ContentView` doğrudan `receiver.diagnostics`'ı gözlemlediği için her 200 ms'de bir `SpriteView` içeren tüm görünüm ağacı yeniden değerlendiriliyordu.
   - `WatchSessionReceiver.reconnectTimer` zaten bağlıyken bile her 2 saniyede bir `sendSettingsToWatch(aimSettings)` gönderiyordu.
4. **Ateş Anında CoreHaptics Senkron Başlatma & Kare İçi Tahsisler:**
   - `HapticFeedbackManager` her atışta yeni `CHHapticPattern` + `makePlayer` + `try engine.start()` çalıştırıyordu.
   - `GameScene.syncDucks()` her karede yeni `Set<UUID>` heap tahsisi yapıyor ve `NSLock.lock()` render thread'ini bekletebiliyordu.

### 2. Yapılan Düzeltmeler
- **Önceden Hazırlanmış Texture Atlas (`CartoonSprites.spriteatlas` + `CartoonAssetFactory`):** 30 çizgi film görseli derleme zamanında paketlenen `Assets.xcassets/CartoonSprites.spriteatlas` (toplam ~676 KB) içine alındı; `SKTextureAtlas.preload` ile **asenkron** ön yüklenir, çalışma anında hiçbir bitmap tekrar çizilmez.
- **Sıfır Yeniden Çizimli `GameScene`:** Çevre sprite'ları 1 kez kurulur; `didChangeSize` yalnızca mevcut sprite'ların konum/boyutunu günceller. `os_unfair_lock_trylock` ile render thread asla kilit beklemez; `syncDucks()` sıfır tahsisli tampon kullanır.
- **İzole SwiftUI Mimarisi (`ContentView`):** `GameSceneHolder` sahneyi kesin olarak 1 kez oluşturur; `GameCanvasView` (`Equatable`) `SpriteView`'ı HUD/telemetri yayınlarından tamamen izole eder.
- **Arka Plan CoreHaptics (`HapticFeedbackManager`):** Motor ve `hitPlayer`/`missPlayer` arka plan kuyruğunda 1 kez ön-oluşturulur.
- **WatchConnectivity Optimizasyonu (`WatchSessionReceiver` + `TelemetryTracker`):** 2 sn settings spam kaldırıldı, hareket paketleri ana thread'e uğramadan doğrudan sahneye akar, `TelemetryTracker` O(1) amortize pencereye geçirildi.
- **Performans Tanılama & Instruments Hazırlığı (`PerformanceProfiler` + `DiagnosticsView`):** Açılış süresi (ms), FPS, ortalama/en kötü kare süresi (ms), canlı CPU (%) ve fiziksel bellek (`phys_footprint` MB) izleme + `OSSignposter` işaretleri (`AtlasPreload`, `SceneSetup`, `FireEvent`, `FrameDrop`) eklendi.

### 3. Debug vs Release Derleme Farkı ve Xcode Instruments Ölçüm Rehberi
- Debug ve Release derlemelerinin optimizasyonları farklıdır. Karşılaştırmalı ölçüm için aynı cihazda ve aynı yapılandırmada Release profilini kullanın.
- **Xcode Instruments ile Gerçek Cihaz Ölçümü (iPhone 15 Pro):**
  1. Xcode'da hedef olarak bağlı **iPhone 15 Pro**'yu ve şema olarak **DuckShot**'ı seçin.
  2. Menüden **Product → Profile (`⌘I`)** seçin (`DuckShot.xcscheme` içinde `ProfileAction` doğrudan **Release** olarak yapılandırılmıştır).
  3. Instruments penceresinde **Animation Hitches** veya **Time Profiler** şablonunu seçin ve **Points of Interest** aracını ekleyin.
  4. Kaydı başlatıp 30–60 saniye oynayın; `com.enginkulakli.duckshot` altındaki `AtlasPreload`, `SceneSetup`, `FireEvent` ve varsa `FrameDrop` (>20 ms) işaretlerini inceleyin.

---

## v0.4.1 doğrulama durumu

- **Linux (Swift 6.4.3) üzerinde doğrulananlar:**
  - `DuckShotCore` paketi derlendi ve **23/23 birim testi** (yeni O(1) telemetri ve performans metrikleri dahil) başarıyla geçti.
  - Tüm iOS ve watchOS Swift dosyaları (`PerformanceProfiler.swift` ve güncellenmiş `CartoonAssetFactory.swift` dahil) `swiftc -parse` sözdizimi kontrolünden 0 hatayla geçti.
  - `CartoonSprites.spriteatlas` içindeki tüm 30 `@2x` PNG + `Contents.json` dosyası, `DuckShot.xcscheme` (`ProfileAction`), `Info.plist` dosyaları, `project.pbxproj` ve `project.yml` (`0.4.1` / build `5`) doğrulandı.
- **Henüz doğrulanmayanlar (macOS + Xcode + gerçek cihazlar gerektirir):**
  - `xcodebuild` ile iOS 17 / watchOS 10 derlemesi ve `Assets.xcassets` derleme zamanı `.spriteatlas` paketlemesi.
  - iPhone 15 Pro üzerinde açılış süresi, kararlı 60 FPS, kare süreleri (ms), CPU/bellek değerleri ve Xcode Instruments (`⌘I`) ölçüm sonuçları.
