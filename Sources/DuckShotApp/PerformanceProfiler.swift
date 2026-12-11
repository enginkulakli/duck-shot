import Foundation
import Darwin
import os

/// Xcode Instruments (Points of Interest / Time Profiler / Allocations) için
/// `OSSignposter` işaretleri ve canlı iOS CPU / bellek ölçümü sağlayan hafif tanılama aracı.
final class PerformanceProfiler {
    static let shared = PerformanceProfiler()

    let appLaunchTimestamp: CFTimeInterval
    private let signposter = OSSignposter(subsystem: "com.enginkulakli.duckshot", category: "Performance")

    static var buildConfigurationName: String {
        #if DEBUG
        return "Debug (-Onone)"
        #else
        return "Release (-O)"
        #endif
    }

    private init() {
        appLaunchTimestamp = CFAbsoluteTimeGetCurrent()
    }

    func elapsedSinceLaunchMs() -> Double {
        max(0.0, (CFAbsoluteTimeGetCurrent() - appLaunchTimestamp) * 1000.0)
    }

    // MARK: - Xcode Instruments Signpost İşaretleri

    func beginAtlasPreload() -> OSSignpostIntervalState {
        signposter.beginInterval("AtlasPreload")
    }

    func endAtlasPreload(_ state: OSSignpostIntervalState, fromAtlas: Bool) {
        signposter.endInterval("AtlasPreload", state, "fromAtlas=\(fromAtlas)")
    }

    func beginSceneSetup() -> OSSignpostIntervalState {
        signposter.beginInterval("SceneSetup")
    }

    func endSceneSetup(_ state: OSSignpostIntervalState) {
        signposter.endInterval("SceneSetup", state)
    }

    func emitFireEvent(isHit: Bool) {
        signposter.emitEvent("FireEvent", "hit=\(isHit)")
    }

    func emitFrameDrop(frameTimeMs: Double) {
        signposter.emitEvent("FrameDrop", "frameMs=\(String(format: "%.1f", frameTimeMs))")
    }

    // MARK: - Canlı Bellek (phys_footprint MB) ve CPU (%) Ölçümü

    /// Uygulamanın gerçek fiziksel bellek ayak izini (MB) döndürür (Xcode Instruments ile uyumlu).
    func currentMemoryUsageMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.stride / MemoryLayout<natural_t>.stride)
        let result: kern_return_t = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), intPtr, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }
        return Double(info.phys_footprint) / (1024.0 * 1024.0)
    }

    /// Uygulama iş parçacıklarının toplam anlık CPU kullanım yüzdesini döndürür.
    func currentCPUUsagePercent() -> Double {
        var threadsList: thread_act_array_t?
        var threadsCount: mach_msg_type_number_t = 0
        guard task_threads(mach_task_self_, &threadsList, &threadsCount) == KERN_SUCCESS,
              let threads = threadsList else {
            return 0
        }
        defer {
            let size = vm_size_t(Int(threadsCount) * MemoryLayout<thread_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: threads), size)
        }

        var totalPercent: Double = 0
        for index in 0..<Int(threadsCount) {
            var threadInfo = thread_basic_info()
            var infoCount = mach_msg_type_number_t(THREAD_INFO_MAX)
            let kr = withUnsafeMutablePointer(to: &threadInfo) { ptr in
                ptr.withMemoryRebound(to: integer_t.self, capacity: Int(infoCount)) { intPtr in
                    thread_info(threads[index], thread_flavor_t(THREAD_BASIC_INFO), intPtr, &infoCount)
                }
            }
            if kr == KERN_SUCCESS && (threadInfo.flags & TH_FLAGS_IDLE) == 0 {
                totalPercent += (Double(threadInfo.cpu_usage) / Double(TH_USAGE_SCALE)) * 100.0
            }
        }
        return totalPercent
    }
}
