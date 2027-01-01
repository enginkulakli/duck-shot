# Duck Shot 0.4.2 (6) performans incelemesi

**Durum** — iPhone 15 Pro ve Apple Watch Series 8 için yeni bir cihaz kaydı yok. Açılışta bildirilen yaklaşık 20 saniyelik donmanın ve oyun sırasındaki düşük kare hızının tek bir nedeni henüz doğrulanmadı. Bu sürümde, kodda görülen sorunlar giderildi ve bu iki belirtiyi ayrı ayrı ölçme olanağı eklendi.

## Ekran görüntüsü nasıl okunmalı?

v0.4.1 görüntüsünde üç ördek, çizimli arka plan, ıskalama maskotu, nişangâh, bağlantı ve skor göstergeleri aynı anda görünüyor. Sayaçlar 100 puan, 1 isabet ve 4 ıska gösteriyor. Bu görüntü oyun sırasında alınmış. Açılışın hangi aşamada beklediğini gösteremiyor.

| Gözlem | Koddan doğrulanabilen anlamı |
|---|---|
| 2 FPS ve 417,2 ms | 1000 / 417,2 ≈ 2,397. HUD eski sürümde FPS'yi tam sayıya yuvarlıyordu. İki değer de aynı SpriteKit zaman penceresinden türetiliyordu. GPU'nun ekrana sunduğu kare sayısı için bağımsız bir doğrulama yok. |
| Saat 101 Hz | Bir saniyelik pencerede sensör geri çağrılarının sayısı. Önceki sayaç iki uçtaki örneği de içerebiliyordu. 100 Hz hedefiyle uyumlu. |
| Aktarım 4 Hz | Telefonda çözümlenen hareket, ateş ve merkezleme paketlerinin toplamı. Göndericide kaç istek yapıldığı ayrı ölçülmüyordu. |
| Bağlı, 167 ms | Ping gidiş-dönüş süresinin yarısı. Gerçek tek yönlü gecikmeyi ölçmüyor. Hareket onayı da yaklaşık 334 ms sürerse aynı anda tek onay bekleyen gönderici yaklaşık 3 hareket/sn ile sınırlanabilir. Ping ve hareket onayı süreleri farklı olabilir. Bu hesap 2 FPS'nin nedenini kanıtlamaz. |

## Sürüm karşılaştırması

Depoda sürüm etiketi yoktu. Her sürüm için `main` üzerindeki birleştirme anı incelendi. Depoda hazır bir grafik veritabanı bulunmadığından `code-review-graph` 2.4.0.1 ile aynı Git anlık görüntülerinin bağımsız dizinleri oluşturuldu. `callees_of` ve `callers_of` sorguları Git farkları ve satırlarla karşılaştırıldı. Swift temsilci ve closure çağrılarında yalnız isimle eşleşen kenarlar var. Örneğin `super.didChangeSize` çağrısı grafikte özyineleme gibi görünebiliyor.

| Sürüm | Grafik | Ana iş parçacığı ve SpriteKit | Watch ve giriş |
|---|---|---|---|
| [0.3.0](https://github.com/enginkulakli/duck-shot/tree/b100619) | 313 düğüm, 1887 kenar | `GameScene.swift` 33 ve 42'de çevreyi yeniden kuruyor. `update` 114'te kilit alıyor. SwiftUI sahnesi `@State` ile başlatılıyor. | `handleIncomingData` 151'de doğrulama, 161'de nişan. Tek hareket onayı ve bekleyen örnek var. |
| [0.4.0](https://github.com/enginkulakli/duck-shot/tree/5f54100) | 354 düğüm, 2774 kenar | `didMove` ve boyut değişikliği 58/67'de çevreyi kuruyor. Yeni görsellerde 289/320'de eşzamanlı bitmap üretimi ve kare başına kimlik kümesi var. | 41 baytlık ikili hareket paketi, 60 Hz üst sınır ve 750 ms zaman aşımı ekleniyor. Doğrulama hâlâ nişandan önce. |
| [0.4.1](https://github.com/enginkulakli/duck-shot/tree/7a463b4) | 683 düğüm, 2697 kenar | 91'de atlas ön yüklemesi, 104'te yerleşim, 242'de kilit denemesi. `GameSceneHolder`, kurulum koruması ve eşitlik kontrolü var. | watchOS Swift dosyaları 0.4.0 ile aynı. Telefonda 233'te nişan uygulanıyor, 238'de eski paket kontrol ediliyor. |

Düğüm ve kenar adetleri kaynak dizininin kapsamını gösterir. Çalışma süresini veya iyileşmeyi ölçmez. İncelemeyi yeniden üretmek için depo kökünde aşağıdaki komutlar kullanılabilir.

```sh
for rev in b100619 5f54100 7a463b4
do
  dir=$(mktemp -d)
  git archive "$rev" | tar -xf - -C "$dir"
  code-review-graph build --repo "$dir"
  for name in didMove didChangeSize update handleIncomingData handleDeviceMotion sendMotion finishMotionInFlight
  do
    code-review-graph query --repo "$dir" callees_of "$name"
  done
done
```

## Önceki düzeltmeler neden yeterli olmadı?

v0.4.1, tepe ve çimen görsellerinin boyut değişiminde yeniden çizilmesini ve her atışta haptik oynatıcı oluşturulmasını kaldırdı. Bağlıyken yinelenen ayar gönderimi de kaldırılmıştı. Bunlar somut iş azaltımları. Önceki sürümde bu işlemlerin süresi cihaz üzerinde ayrıştırılmadan 1–2 FPS'nin temel nedeni olarak yorumlanmıştı. Yeni ekran görüntüsü, bu düzeltmelerle birlikte sorunun devam ettiğini gösteriyor.

- **Sahne ve kilitler.** v0.4.1'de her HUD bildiriminde yeni bir `GameScene` oluşturulduğunu gösteren çağrı yolu yok. Atlas kilidi yükleme bitene kadar tutulmuyordu. Statik incelemede karşılıklı senkron bekleme döngüsü bulunmadı. Buna karşılık ateş yolunda bloklayan kilit, adresi `&` ile aktarılan kilit alanı ve birden fazla kuyruktan yazılan `currentAim` vardı. Artık nişan için `OSAllocatedUnfairLock` kullanılıyor. Render ve ateş beklemeden kilidi deniyor. Atlasın tek yükleme durumu ana aktörde tutuluyor. Sahne grafiği ilk hazır güncellemede bir kez kuruluyor.
- **Kare başına iş.** 44 efekt düğümü yalnızca kullanıldığında sahneye ekleniyor. Ördekler için geçici filtre dizisi kaldırıldı. Sahneden çıkış yoksa kimlik kümesi yeniden doldurulmuyor. Normal ayarlarda aynı atlas, efekt sayıları, fizik, nişan yardımı ve atış kuralları kullanılıyor.
- **SwiftUI ve açılış.** Sahne sahibinin içindeki alıcı ve skor durumunu HUD gözlemliyor. Önceden kök görünüm de ikisini gözlemliyordu. Telemetri artık hareket paketi başına ana kuyruk işi üretmiyor. Canlı gösterge saniyede bir güncelleniyor. Bağlantı ve kullanıcı eylemleri ayrıca yayınlanabiliyor. Haptik donanım sorgusu, bağlantı aktivasyonu ve CSV dosya işleri ana kuyruktan ayrıldı.
- **Giriş ve sıra.** Telefon bağlantı geçişlerini seri hâle getiriyor, onayı erken veriyor ve geçerli hareketi tek nişan tamponuna iletiyor. Saatte her örnek için gönderim işi biriktirmek yerine tek güncel örnek ve tek planlı iş tutuluyor. Geç kalan yanıt yalnız kendi sıra numarasını tamamlayabiliyor. Ateş ve merkezleme hareket onayını beklemiyor.
- **Çapraz cihaz zamanı.** Mutlak saat farkıyla 250 ms sınırı koymak, 167 ms gecikme ve 100 ms saat farkında bütün hareketleri eleyebiliyordu. Telefon artık aynı bağlantıdaki en düşük varış ve gönderim zamanı farkına göre 250 ms ek gecikmeyi eliyor. Sürekli bir değişimde bir saniye sonra tabanı yeniden öğreniyor. İlk örnek tabanı kurar. Bu yaklaşım kesin bir ağ gecikmesi ölçümü değildir.
- **Sensörler.** Başlangıç işaretinin gecikmeli yazılması `onAppear` ve aktif durum geçişinde ikinci başlangıca izin veriyordu. Başlatma, durdurma ve filtre sıfırlaması sıralandı. Önceki akışın geri çağrıları nesil numarasıyla eleniyor. Sensör frekansı CoreMotion zaman damgasından hesaplanıyor. CSV biçimlendirmesi sensör kuyruğunun dışında.
- **Ölçüm.** Eski açılış sayacı profil nesnesinin ilk kullanımında, çoğu kez atlas yüklenirken başlıyordu. FPS yüklemeyi de içeriyordu. `fpsFrameCount > 3` koşulu düşük FPS'de her pencereyi işaretsiz bırakabiliyordu. CPU ve bellek yalnız tanılama sayfası açıkken ölçülüyordu. Önceki CPU kodu `task_threads` dizisini bırakıyor, tek tek Mach portlarını serbest bırakmıyordu. Artık işlem CPU zamanı farkı alınıyor.

## Otomatik doğrulama

- Linux Swift 6.1.2 üzerinde `DuckShotCore` Debug ve Release testlerinde ayrı ayrı 34/34 test geçti. Önceki sürümde 23 test vardı. Ek testler 417,2 ms aralıklarını, 20 saniyelik yapay beklemeyi, arka plan geçişini, 128 seçenek birleşimini, frekansların sıfırlanmasını, gecikmiş onayları ve cihaz saati farkını kapsıyor.
- Geçici bir Linux benzetiminde 167 ms taşıma süresi ve 100 ms saat farkıyla sıralı 500 hareketin tamamı kabul edildi. Sabit 250 ms eşiğini doğrudan nişana uygulayan ara sürüm aynı koşulda hiçbirini kabul etmiyordu. Bu, test verisiyle doğrulanan filtre davranışıdır.
- İki hedefte sürüm ve build, iki Release profil şeması ve 30 görselin katalog kayıtları denetlendi. Atlas dosyaları, `AimProcessor`, `PinchFireDetector` ve `PacketCodec` kaynakları v0.4.1 ile aynı.
- [PR #7 kontrolleri](https://github.com/enginkulakli/duck-shot/pull/7/checks) macOS üzerinde Release birim testlerini, imzasız Xcode derlemesini ve gömülü Watch uygulamasını denetler. Bu denetimler cihazda oynanış, açılış, FPS, güç veya gecikme ölçümü içermez.

## Gerçek cihazda izolasyon

iPhone'da **Tanılama → Performans testi**, saatte kaydırılan kontrollerin en altında **Performans testi** açılır. Açık anahtar bileşeni etkinleştirir. Değişiklik yalnız o cihazda, uygulama tamamen kapatılıp yeniden açılınca geçerlidir. Canlı arayüz kapalıyken telefonda yalnız elle açılan test düğmesi kalır. Tanılama kapalıyken **Test** üzerinden ayarlara dönülebilir. Normal çalışmaya dönmek için iki cihazda da **Tümünü etkinleştir** seçilip uygulamalar yeniden başlatılmalıdır.

Xcode'da iki paylaşılan şemanın **Run → Arguments** listesindeki işaretli seçenekler o koşuda bileşeni kapatır. **Profile** bu seçenekleri devralır. Her iki şemada da profil yapılandırması Release'tir. Seçenekler başlangıçta işaretsizdir.

| Tek değişken | Xcode argümanı | Hangi koşu neyi sınar? |
|---|---|---|
| Watch bağlantısı | `-DSDisableWatch` | Telefonda oturum ve bağlantı zamanlayıcısı başlatılmaz. İki uçta da kapatıldığında saatin de WC trafiği durur. Telefona dokunarak ateş edilir. |
| Sensör işleme | `-DSDisableSensors` | Saatte CoreMotion, nişan filtresi ve jest algılama durur. Bağlantı ve elle ateş korunur. Yalnız telefonda kapatılırsa hareketler sayılır ama nişangâha uygulanmaz. |
| Gelişmiş grafikler | `-DSDisableGraphics` | Telefonda atlas, dekor ve maskot atlanır. Basit hedeflerle aynı oyun fiziği çalışır. |
| Animasyon ve parçacıklar | `-DSDisableEffects` | Telefonda kanat, bulut, maskot, nişangâh ve atış efektleri durur. Oynanış için hedef hareketi sürer. |
| Canlı SwiftUI | `-DSDisableUI` | Seçilen cihazda oyun sırasındaki canlı değer yayınları kesilir. Telefonda tanılama açıksa JSON kaydı sürer. |
| Titreşim | `-DSDisableHaptics` | Seçilen cihazın haptik geri bildirimi durur. |
| Tanılama | `-DSDisableDiagnostics` | Telefonda örnekleme, işaretleme ve rapor kapalıdır. Saatte ping, hız sayaçları ve CSV kaydı durur. Dışarıdan Instruments ile ölçülür. |

1. İki cihazda da 0.4.2 (6) ve tüm bileşenler açıkken başlayın. Aynı güç, ısı, ekran ve bağlantı koşullarını koruyun. Soğuk başlatma ile uygulamaya geri dönmeyi ayrı ölçün.
2. Her koşuda tek değişkeni kapatın. İlk 20 saniyeyi ayrıca kaydedip en az 60 saniye aynı hareket ve atış dizisini deneyin. Her koşuyu üç kez tekrarlayın. Sonraki koşudan önce taban ayarlarını geri yükleyin. Bağlantı ve sensör koşularında kaybolan giriş yükünü ayrıca not edin.
3. Oyun sırasında tanılama ekranını kapalı tutun. Koşunun sonunda **JSON raporu hazırla → Raporu paylaş** ile anlık kopyayı alın. Ölçüm kapalı koşuda uygulama içi rapor beklemeyin.
4. En büyük farkın görüldüğü koşuyu tekrar açık ve kapalı olarak sınayın. Nişan, parmakla ateş, saatte elle ateş, merkezleme ve isabet sonucunu normal yapılandırmada yeniden kontrol edin.

## JSON ve Instruments

- `profiler.startup` içindeki `elapsedMs`, `DuckShotApp.init` başlangıcından itibaren geçen süredir. `durationMs` bulunan girdiler ölçülen işlemlerdir. `SceneInit`, `ReceiverInit`, `WatchActivationRequest`, `WatchActivationCallback`, `HapticsSetup`, `ContentAppear`, `AtlasPreload`, `SceneSetup`, `FirstSceneUpdate` paralel veya iç içe olabilir. Süreler toplanmaz. Uygulama kodundan önceki başlangıç ve fiziksel ekran sunumu ayrıca ölçülmelidir.
- `windows` son 300 tamamlanmış pencereyi tutar. Her pencerenin `frames.frameTimesMs` alanında ilk 128 kare aralığı sırayla kaydedilir. Pencere istatistiklerine tüm aralıklar katılır. İlk hazır güncelleme saati başlatır. En az bir saniye dolunca gerçek aralık sayısı geçen monoton süreye bölünür. Düşük FPS'de pencere bir saniyeden uzundur. `summary.averageFPS` toplam aralık / toplam süre, `minimumFPS` en düşük pencere ortalaması, `longestFrameMs` en uzun tek aralıktır. Arka plana geçişte tamamlanmamış pencere atılır. Tam bir donma, uygulama tekrar ilerlediğinde kaydedilebilir.
- `watchSendHz` saatteki `sendMessageData` çağrılarıdır. `phoneReceiveHz` telefonda çözümlenen veri paketleridir. Her ikisi de son bir saniyeyi kapsar. Saat ölçümü mevcut ping'e eklenir. Üç saniye rapor gelmezse değer bilinmiyor kabul edilir. Pencereler eşzamanlı olmadığı için fark doğrudan paket kaybı sayılmaz. `phoneOptions` telefonun, `summary.watchOptions` varsa saatin etkin seçeneklerini içerir.
- `profiler.resources` en fazla 300 CPU ve fiziksel bellek örneği kaydeder. CPU'da %100 bir çekirdeğe karşılık gelir. İlk örnekte CPU farkı henüz yoktur. Bellek `phys_footprint` üzerinden MiB'dir. `mainQueueDelays` ve `slowSceneUpdates` son 120'şer olayı saklar. Sayaçlar ve kayıt sınırları ayrıdır.
- Xcode'da **Product → Profile** ile **App Launch**, **Time Profiler**, **Hangs** ve **Animation Hitches** kayıtlarını ayrı koşularda alın. **Points of Interest** veya **os_signpost** altında `com.enginkulakli.duckshot` ve `Performance` filtresini kullanın. Ana kuyruk yoklaması tek bekleyen işle her 100 ms'de yeniden planlanır. `MainQueueDelay` hedef zamandan en az 100 ms geç çalışmayı, `SlowSceneUpdate` sahne güncellemesinde en az 50 ms harcanmasını, `FrameDrop` 20 ms üzerindeki kare aralığını gösterir. `FireEvent` ile atışları eşleştirin.

### Cihaz kaydında araştırılacak varsayımlar

| İzde görülen durum | Sonraki kontrol |
|---|---|
| İlk işaretten önce uzun gecikme | App Launch ile süreç başlangıcı, dinamik yükleme ve hata ayıklayıcı etkisi |
| Atlas veya haptik süresi uzun, ana kuyruk akıcı | İlk sahneyi hangi işlemin geciktirdiği, arka plandaki işin gerçekten beklenip beklenmediği |
| Ana kuyruk gecikmesi yüksek | Time Profiler ve Thread State ile çalışmakta olan yığın, kilit sahibi, IPC veya zamanlama beklemesi |
| Kare aralığı uzun, sahne güncellemesi kısa | Metal System Trace ve Animation Hitches ile GPU, sunum ve SpriteKit eylem süreleri |
| Yalnız bağlı koşuda düşük hız | Saat gönderimi, telefon alımı, onay süresi, kuyruklar ve ana iş parçacığı kayıtlarını birlikte karşılaştırma |

Hiçbir satır tek başına bir kök neden veya cihaz performansı sonucu sayılmaz.
