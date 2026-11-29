import Foundation
import CTelemetry

let verifyMode = CommandLine.arguments.contains("--verify")

func check(_ cond: Bool, _ msg: String) {
    if !cond {
        fputs("FAIL: \(msg)\n", stderr)
        exit(1)
    }
    if verifyMode {
        print("PASS: \(msg)")
    }
}

guard let ctx = machud_telemetry_create() else {
    fputs("FAIL: Failed to create telemetry context\n", stderr)
    exit(1)
}
defer { machud_telemetry_destroy(ctx) }

var hw = MacHUDHardwareInfo()
machud_telemetry_get_hw_info(ctx, &hw)
let chipName = withUnsafePointer(to: &hw.chip_name) { ptr in
    ptr.withMemoryRebound(to: CChar.self, capacity: 128) { String(cString: $0) }
}

print("Hardware: \(chipName)")
print("Cores: \(hw.total_cores) (\(hw.e_cores)E / \(hw.p_cores)P / \(hw.s_cores)S) | GPU: \(hw.gpu_cores) cores | RAM: \(String(format: "%.0f", Double(hw.total_ram_bytes) / 1073741824.0)) GB | Fans: \(hw.fan_count)")
print("Capabilities: cpuTemp=\(hw.has_cpu_temp) gpuTemp=\(hw.has_gpu_temp) power=\(hw.has_power)")

if verifyMode {
    check(!chipName.isEmpty, "Chip name populated (\(chipName))")
    check(hw.total_cores > 0, "Total cores > 0 (\(hw.total_cores))")
    check(hw.e_cores + hw.p_cores + hw.s_cores == hw.total_cores, "Cluster core sum matches total cores")
    check(hw.total_ram_bytes > 0, "Total RAM > 0")
    check(hw.fan_count >= 0 && hw.fan_count <= MACHUD_MAX_FANS, "Fan count in valid range (\(hw.fan_count))")

    // Selective polling check: CPU-only mask must not read SMC temperature or power
    var cpuOnly = MacHUDSnapshot()
    machud_telemetry_sample(ctx, UInt32(MACHUD_POLL_CPU.rawValue), &cpuOnly)
    check(cpuOnly.cpu_temp_c.isNaN && cpuOnly.gpu_temp_c.isNaN && cpuOnly.system_power_w.isNaN,
          "Selective poll mask skips unrequested SMC sensors")
}

Thread.sleep(forTimeInterval: 0.6)
var snap = MacHUDSnapshot()
let t0 = DispatchTime.now().uptimeNanoseconds
machud_telemetry_sample(ctx, UInt32(MACHUD_POLL_ALL.rawValue), &snap)
let dtUs = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1000.0

let usedGB = Double(snap.mem_used) / 1_073_741_824.0
let totalGB = Double(snap.mem_total) / 1_073_741_824.0
let swapUsedGB = Double(snap.swap_used) / 1_073_741_824.0
let swapTotalGB = Double(snap.swap_total) / 1_073_741_824.0

print(String(format: "Poll time: %.1f us (%.4f ms)", dtUs, dtUs / 1000.0))
print(String(format: "CPU: %.1f%% (E:%.1f%% P:%.1f%% S:%.1f%%)", snap.cpu_total, snap.cpu_e_cluster, snap.cpu_p_cluster, snap.cpu_s_cluster))
print(String(format: "GPU: %.1f%% (Renderer:%.1f%% Tiler:%.1f%% Mem:%.0f MB)", snap.gpu_util, snap.gpu_renderer_util, snap.gpu_tiler_util, Double(snap.gpu_mem_in_use) / 1_048_576.0))
print(String(format: "RAM: %.2f / %.0f GB (App:%.2f Wired:%.2f Comp:%.2f) | Swap: %.2f/%.2f GB | Pressure:%d",
             usedGB, totalGB,
             Double(snap.mem_app) / 1_073_741_824.0,
             Double(snap.mem_wired) / 1_073_741_824.0,
             Double(snap.mem_compressed) / 1_073_741_824.0,
             swapUsedGB, swapTotalGB, snap.mem_pressure_level))
print(String(format: "Temp: CPU %.1f C | GPU %.1f C", snap.cpu_temp_c, snap.gpu_temp_c))
print(String(format: "Fan: count=%d rpm=%.0f (%.0f-%.0f)", snap.fan_count, snap.fan_rpm.0, snap.fan_min_rpm.0, snap.fan_max_rpm.0))
print(String(format: "Net: in=%.1f B/s out=%.1f B/s", snap.net_in_bps, snap.net_out_bps))
print(String(format: "Power: sys=%.2f W compute=%.2f W", snap.system_power_w, snap.compute_power_w))

if verifyMode {
    check(snap.cpu_total >= 0 && snap.cpu_total <= 100.5, "CPU utilization in 0..100%")
    check(snap.gpu_util >= 0 && snap.gpu_util <= 100.5, "GPU utilization in 0..100%")
    check(snap.mem_used > 0 && snap.mem_used <= snap.mem_total, "Memory used within 0..total")
    check(snap.net_in_bps >= 0 && snap.net_out_bps >= 0, "Network rates non-negative")
    if !snap.cpu_temp_c.isNaN {
        check(snap.cpu_temp_c > 10 && snap.cpu_temp_c < 130, "CPU temp plausible (\(String(format: "%.1f", snap.cpu_temp_c)) C)")
    }
    if !snap.gpu_temp_c.isNaN {
        check(snap.gpu_temp_c > 10 && snap.gpu_temp_c < 130, "GPU temp plausible (\(String(format: "%.1f", snap.gpu_temp_c)) C)")
    }
    check(dtUs < 25_000, "Full poll latency < 25 ms (\(String(format: "%.2f", dtUs / 1000.0)) ms)")

    machud_telemetry_reset_deltas(ctx)
    var afterReset = MacHUDSnapshot()
    machud_telemetry_sample(ctx, UInt32(MACHUD_POLL_CPU.rawValue | MACHUD_POLL_NETWORK.rawValue), &afterReset)
    check(afterReset.net_in_bps == 0 && afterReset.net_out_bps == 0, "Delta reset clears wake spikes")
    print("All CTelemetry smoke checks PASSED.")
}
