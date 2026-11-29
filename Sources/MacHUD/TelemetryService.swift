import Foundation
import CTelemetry

struct HardwareSummary {
    let chipName: String
    let topologyLine: String
    let totalCores: Int
    let eCores: Int
    let pCores: Int
    let sCores: Int
    let gpuCores: Int
    let totalRAMBytes: UInt64
    let fanCount: Int
}

struct TelemetrySample {
    let raw: MacHUDSnapshot
    let thermalState: ProcessInfo.ThermalState
    let cpuHistory: [Float]
    let gpuHistory: [Float]
}

final class TelemetryService {
    private let ctx: OpaquePointer
    private let queue = DispatchQueue(label: "dev.machud.telemetry", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var isPaused = false

    private let historyCapacity = 60
    private var cpuRing: [Float]
    private var gpuRing: [Float]
    private var ringCursor = 0
    private var ringCount = 0

    private var currentIntervalSeconds: Int = 2
    private var currentPollMask: UInt32 = UInt32(MACHUD_POLL_ALL.rawValue)

    let hardware: HardwareSummary
    var onSample: ((TelemetrySample) -> Void)?

    init() {
        guard let c = machud_telemetry_create() else {
            fatalError("Failed to initialize CTelemetry context")
        }
        self.ctx = c
        self.cpuRing = Array(repeating: 0, count: historyCapacity)
        self.gpuRing = Array(repeating: 0, count: historyCapacity)

        var hw = MacHUDHardwareInfo()
        machud_telemetry_get_hw_info(c, &hw)
        let chip = withUnsafePointer(to: &hw.chip_name) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: 128) { String(cString: $0) }
        }

        let corePart: String
        if hw.s_cores > 0 {
            corePart = "\(hw.e_cores)E / \(hw.p_cores)P / \(hw.s_cores)S"
        } else if hw.e_cores > 0 {
            corePart = "\(hw.e_cores)E / \(hw.p_cores)P"
        } else {
            corePart = "\(hw.total_cores) Cores"
        }

        let topo = hw.gpu_cores > 0 ? "\(corePart) · \(hw.gpu_cores) GPU Cores" : corePart
        self.hardware = HardwareSummary(
            chipName: chip,
            topologyLine: topo,
            totalCores: Int(hw.total_cores),
            eCores: Int(hw.e_cores),
            pCores: Int(hw.p_cores),
            sCores: Int(hw.s_cores),
            gpuCores: Int(hw.gpu_cores),
            totalRAMBytes: hw.total_ram_bytes,
            fanCount: Int(hw.fan_count)
        )
    }

    deinit {
        stop()
        machud_telemetry_destroy(ctx)
    }

    func start(intervalSeconds: Int, pollMask: UInt32) {
        queue.async { [weak self] in
            guard let self else { return }
            self.currentIntervalSeconds = max(1, intervalSeconds)
            self.currentPollMask = pollMask
            self.createAndScheduleTimer()
        }
    }

    func updateConfig(intervalSeconds: Int, pollMask: UInt32) {
        queue.async { [weak self] in
            guard let self else { return }
            let changedInterval = self.currentIntervalSeconds != max(1, intervalSeconds)
            self.currentIntervalSeconds = max(1, intervalSeconds)
            self.currentPollMask = pollMask
            if changedInterval, let t = self.timer {
                t.schedule(
                    deadline: .now() + .milliseconds(150),
                    repeating: .seconds(self.currentIntervalSeconds),
                    leeway: .milliseconds(250)
                )
            } else if !self.isPaused {
                self.sampleOnce()
            }
        }
    }

    func pause() {
        queue.async { [weak self] in
            guard let self, !self.isPaused else { return }
            self.isPaused = true
            self.timer?.suspend()
        }
    }

    func resume() {
        queue.async { [weak self] in
            guard let self, self.isPaused else { return }
            self.isPaused = false
            machud_telemetry_reset_deltas(self.ctx)
            self.timer?.resume()
            // Take a quick fresh sample after 150ms so deltas populate cleanly
            self.queue.asyncAfter(deadline: .now() + .milliseconds(150)) { [weak self] in
                guard let self, !self.isPaused else { return }
                self.sampleOnce()
            }
        }
    }

    func stop() {
        queue.sync {
            if let t = timer {
                if isPaused {
                    t.resume()
                    isPaused = false
                }
                t.cancel()
                timer = nil
            }
        }
    }

    private func createAndScheduleTimer() {
        if let existing = timer {
            if isPaused { existing.resume(); isPaused = false }
            existing.cancel()
            timer = nil
        }

        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(
            deadline: .now() + .milliseconds(200),
            repeating: .seconds(currentIntervalSeconds),
            leeway: .milliseconds(250)
        )
        t.setEventHandler { [weak self] in
            self?.sampleOnce()
        }
        timer = t
        isPaused = false
        t.resume()
    }

    private func sampleOnce() {
        var raw = MacHUDSnapshot()
        machud_telemetry_sample(ctx, currentPollMask, &raw)

        cpuRing[ringCursor] = min(max(raw.cpu_total, 0), 100)
        gpuRing[ringCursor] = min(max(raw.gpu_util, 0), 100)
        ringCursor = (ringCursor + 1) % historyCapacity
        if ringCount < historyCapacity { ringCount += 1 }

        let cpuHist = orderedHistory(from: cpuRing)
        let gpuHist = orderedHistory(from: gpuRing)
        let sample = TelemetrySample(
            raw: raw,
            thermalState: ProcessInfo.processInfo.thermalState,
            cpuHistory: cpuHist,
            gpuHistory: gpuHist
        )

        DispatchQueue.main.async { [weak self] in
            self?.onSample?(sample)
        }
    }

    private func orderedHistory(from ring: [Float]) -> [Float] {
        guard ringCount > 0 else { return [] }
        var out = [Float]()
        out.reserveCapacity(ringCount)
        let start = ringCount < historyCapacity ? 0 : ringCursor
        for i in 0..<ringCount {
            out.append(ring[(start + i) % historyCapacity])
        }
        return out
    }
}
