import Darwin
import DuckShotCore
import Foundation
import UIKit
import os

/// Zamanlar DuckShotApp.init'ten itibaren monoton saatle ölçülür.
/// Sistem örneklemesi ve ana kuyruk yoklaması SwiftUI'dan bağımsızdır.
final class PerformanceProfiler {
    static let shared = PerformanceProfiler()

    struct StartupMeasurement: Codable {
        let name: String
        let elapsedMs: Double
        let durationMs: Double?
        let fromAtlas: Bool?
    }

    struct ResourceSample: Codable {
        let elapsedMs: Double
        let cpuPercent: Double?
        let memoryMB: Double?
    }

    struct MainQueueDelay: Codable {
        let elapsedMs: Double
        let delayMs: Double
    }

    struct SlowSceneUpdate: Codable {
        let elapsedMs: Double
        let durationMs: Double
    }

    struct Snapshot: Codable {
        var startup: [StartupMeasurement] = []
        var resources: [ResourceSample] = []
        var mainQueueDelays: [MainQueueDelay] = []
        var mainQueueDelayCount = 0
        var worstMainQueueDelayMs = 0.0
        var slowSceneUpdates: [SlowSceneUpdate] = []
        var slowSceneUpdateCount = 0
    }

    struct Interval {
        fileprivate let startMs: Double
        fileprivate let state: OSSignpostIntervalState
    }

    static var buildConfigurationName: String {
        #if DEBUG
        return "Debug (-Onone)"
        #else
        return "Release (-O)"
        #endif
    }

    private let launch = DispatchTime.now()
    private let enabled = PerformanceOptions.current.diagnostics
    private let signposter = OSSignposter(subsystem: "com.enginkulakli.duckshot", category: "Performance")
    private let lock = NSLock()
    private var data = Snapshot()

    // Zamanlayıcının yaşam döngüsü ve yoklama numarası yalnızca ana kuyrukta değişir.
    private var observers: [NSObjectProtocol] = []
    private var timer: DispatchSourceTimer?
    private var generation = 0
    private let samplingQueue = DispatchQueue(label: "com.duckshot.ios.resources", qos: .utility)
    // Yalnızca samplingQueue'dan erişilir.
    private var previousCPU: (timeMs: Double, cpuSeconds: Double)?

    private init() {}

    func start() {
        guard enabled, observers.isEmpty else { return }
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: UIApplication.willResignActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.pause()
        })
        observers.append(center.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.resume()
        })
        markStartup("AppInit")
        resume()
    }

    private func resume() {
        guard timer == nil else { return }
        probeMainQueue(generation: generation)
        samplingQueue.async { [weak self] in self?.previousCPU = nil }
        let timer = DispatchSource.makeTimerSource(queue: samplingQueue)
        timer.setEventHandler { [weak self] in self?.sampleResources() }
        timer.schedule(deadline: .now(), repeating: .seconds(1), leeway: .milliseconds(50))
        self.timer = timer
        timer.resume()
    }

    private func pause() {
        generation += 1
        timer?.cancel()
        timer = nil
    }

    /// Bir seferde tek yoklama. Gecikme, belirli bir fonksiyonun süresini değil,
    /// ana kuyruğun hedef zamandan ne kadar sonra çalışabildiğini gösterir.
    private func probeMainQueue(generation: Int) {
        let deadline = DispatchTime.now() + .milliseconds(100)
        DispatchQueue.main.asyncAfter(deadline: deadline) { [weak self] in
            guard let self, self.generation == generation else { return }
            let now = DispatchTime.now()
            if now >= deadline + .milliseconds(100) {
                let delayMs = Double(now.uptimeNanoseconds - deadline.uptimeNanoseconds) / 1e6
                let event = MainQueueDelay(elapsedMs: self.elapsedSinceLaunchMs(), delayMs: delayMs)
                self.signposter.emitEvent("MainQueueDelay", "delayMs=\(delayMs)")
                self.lock.withLock {
                    self.data.mainQueueDelayCount += 1
                    self.data.worstMainQueueDelayMs = max(self.data.worstMainQueueDelayMs, delayMs)
                    if self.data.mainQueueDelays.count == 120 { self.data.mainQueueDelays.removeFirst() }
                    self.data.mainQueueDelays.append(event)
                }
            }
            self.probeMainQueue(generation: generation)
        }
    }

    func snapshot() -> Snapshot {
        lock.withLock { data }
    }

    var latestSample: ResourceSample? {
        lock.withLock { data.resources.last }
    }

    func elapsedSinceLaunchMs() -> Double {
        Double(DispatchTime.now().uptimeNanoseconds - launch.uptimeNanoseconds) / 1e6
    }

    // MARK: - Açılış ve Instruments

    func markStartup(_ name: StaticString) {
        guard enabled else { return }
        signposter.emitEvent(name)
        recordStartup(name)
    }

    func measureStartup<T>(_ name: StaticString, _ work: () throws -> T) rethrows -> T {
        guard let interval = begin(name) else { return try work() }
        defer {
            signposter.endInterval(name, interval.state)
            recordStartup(name, interval: interval)
        }
        return try work()
    }

    func beginAtlasPreload() -> Interval? { begin("AtlasPreload") }

    func endAtlasPreload(_ interval: Interval?, fromAtlas: Bool) {
        guard let interval else { return }
        signposter.endInterval("AtlasPreload", interval.state, "fromAtlas=\(fromAtlas)")
        recordStartup("AtlasPreload", interval: interval, fromAtlas: fromAtlas)
    }

    func beginSceneSetup() -> Interval? { begin("SceneSetup") }

    func endSceneSetup(_ interval: Interval?) {
        guard let interval else { return }
        signposter.endInterval("SceneSetup", interval.state)
        recordStartup("SceneSetup", interval: interval)
    }

    private func begin(_ name: StaticString) -> Interval? {
        guard enabled else { return nil }
        return Interval(
            startMs: elapsedSinceLaunchMs(),
            state: signposter.beginInterval(name, id: signposter.makeSignpostID())
        )
    }

    private func recordStartup(_ name: StaticString, interval: Interval? = nil, fromAtlas: Bool? = nil) {
        let elapsed = elapsedSinceLaunchMs()
        let measurement = StartupMeasurement(
            name: String(describing: name), elapsedMs: elapsed,
            durationMs: interval.map { elapsed - $0.startMs }, fromAtlas: fromAtlas
        )
        lock.withLock {
            if data.startup.count < 32 { data.startup.append(measurement) }
        }
    }

    func emitFireEvent(isHit: Bool) {
        guard enabled else { return }
        signposter.emitEvent("FireEvent", "hit=\(isHit)")
    }

    func emitFrameDrop(frameTimeMs: Double) {
        guard enabled else { return }
        signposter.emitEvent("FrameDrop", "frameMs=\(frameTimeMs)")
    }

    /// Kareler arasındaki aralıktan bağımsız olarak update(_:) içinde geçen süre.
    func recordSceneUpdate(durationMs: Double) {
        guard enabled, durationMs >= 50 else { return }
        let update = SlowSceneUpdate(elapsedMs: elapsedSinceLaunchMs(), durationMs: durationMs)
        signposter.emitEvent("SlowSceneUpdate", "durationMs=\(durationMs)")
        lock.withLock {
            data.slowSceneUpdateCount += 1
            if data.slowSceneUpdates.count == 120 { data.slowSceneUpdates.removeFirst() }
            data.slowSceneUpdates.append(update)
        }
    }

    // MARK: - Süreç CPU zamanı ve fiziksel bellek

    private func sampleResources() {
        let elapsed = elapsedSinceLaunchMs()
        let sample = ResourceSample(
            elapsedMs: elapsed, cpuPercent: cpuUsage(at: elapsed), memoryMB: memoryFootprintMB()
        )
        lock.withLock {
            if data.resources.count == 300 { data.resources.removeFirst() }
            data.resources.append(sample)
        }
    }

    /// Çekirdek başına %100. İlk örnekte veya ölçüm hatasında yüzde bilinmiyor.
    private func cpuUsage(at elapsedMs: Double) -> Double? {
        var usage = rusage()
        guard getrusage(RUSAGE_SELF, &usage) == 0 else { return nil }
        let user = usage.ru_utime
        let system = usage.ru_stime
        let total = Double(user.tv_sec + system.tv_sec) + Double(user.tv_usec + system.tv_usec) / 1e6
        defer { previousCPU = (elapsedMs, total) }
        guard let previousCPU, elapsedMs > previousCPU.timeMs, total >= previousCPU.cpuSeconds else {
            return nil
        }
        return 100 * (total - previousCPU.cpuSeconds) / ((elapsedMs - previousCPU.timeMs) / 1000)
    }

    private func memoryFootprintMB() -> Double? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), intPtr, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        return Double(info.phys_footprint) / (1024 * 1024)
    }
}
