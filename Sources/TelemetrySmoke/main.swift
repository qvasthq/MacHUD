import Foundation
import CTelemetry
import Metal
import IOKit

let verifyMode = CommandLine.arguments.contains("--verify")
let verifyGpuLoad = CommandLine.arguments.contains("--verify-gpu-load")

func check(_ cond: Bool, _ msg: String) {
    if !cond {
        fputs("FAIL: \(msg)\n", stderr)
        exit(1)
    }
    if verifyMode || verifyGpuLoad {
        print("PASS: \(msg)")
    }
}

final class AtomicFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    func get() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func set(_ newValue: Bool) {
        lock.lock()
        value = newValue
        lock.unlock()
    }
}

func startIOAccelContention(stop: AtomicFlag, group: DispatchGroup) {
    let svc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOAccelerator"))
    if svc == 0 { return }
    group.enter()
    DispatchQueue.global(qos: .userInitiated).async {
        defer {
            IOObjectRelease(svc)
            group.leave()
        }
        while !stop.get() {
            if let prop = IORegistryEntryCreateCFProperty(
                svc,
                "PerformanceStatistics" as CFString,
                kCFAllocatorDefault,
                0
            ) {
                _ = prop.takeRetainedValue()
            }
            usleep(16_000) // ~60 Hz contention
        }
    }
}

func runVerifyGpuLoad(ctx: OpaquePointer) {
    print("==> Running --verify-gpu-load (Metal compute, raytracing, 60 FPS render + 60 Hz IOAccelerator contention)...")
    guard let dev = MTLCreateSystemDefaultDevice() else {
        print("SKIP: No Metal device available")
        return
    }
    print("Metal device: \(dev.name) (supportsRaytracing=\(dev.supportsRaytracing))")

    guard let queue = dev.makeCommandQueue() else {
        fputs("FAIL: Failed to create Metal command queue\n", stderr)
        exit(1)
    }

    // ---- Test A: Metal Compute + 60 Hz IOAccelerator PerformanceStatistics contention ----
    do {
        let computeSource = """
        #include <metal_stdlib>
        using namespace metal;
        kernel void burn_compute(device float *out [[buffer(0)]],
                                 constant uint &iters [[buffer(1)]],
                                 uint tid [[thread_position_in_grid]]) {
            float x = float(tid & 1023u) * 0.001f + 0.5f;
            for (uint i = 0; i < iters; i++) {
                x = fma(sin(x), 0.5f, 0.5f);
                x = fma(cos(x), 0.5f, 0.5f);
            }
            out[tid] = x;
        }
        """
        let lib = try dev.makeLibrary(source: computeSource, options: nil)
        guard let fn = lib.makeFunction(name: "burn_compute") else {
            fputs("FAIL: Missing burn_compute function\n", stderr)
            exit(1)
        }
        let pso = try dev.makeComputePipelineState(function: fn)
        let threadCount = 1 << 18 // 262,144 threads
        guard let outBuf = dev.makeBuffer(length: threadCount * MemoryLayout<Float>.stride, options: .storageModePrivate) else {
            fputs("FAIL: Failed to allocate compute buffer\n", stderr)
            exit(1)
        }
        var iters: UInt32 = 256
        let tgSize = MTLSize(width: min(pso.maxTotalThreadsPerThreadgroup, 256), height: 1, depth: 1)
        let gridSize = MTLSize(width: threadCount, height: 1, depth: 1)

        let stop = AtomicFlag()
        let group = DispatchGroup()
        let inflight = DispatchSemaphore(value: 3)

        startIOAccelContention(stop: stop, group: group)

        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            defer { group.leave() }
            while !stop.get() {
                inflight.wait()
                if stop.get() {
                    inflight.signal()
                    break
                }
                guard let cmd = queue.makeCommandBuffer(),
                      let enc = cmd.makeComputeCommandEncoder() else {
                    inflight.signal()
                    break
                }
                enc.setComputePipelineState(pso)
                enc.setBuffer(outBuf, offset: 0, index: 0)
                enc.setBytes(&iters, length: MemoryLayout<UInt32>.stride, index: 1)
                enc.dispatchThreads(gridSize, threadsPerThreadgroup: tgSize)
                enc.endEncoding()
                cmd.addCompletedHandler { _ in inflight.signal() }
                cmd.commit()
            }
            // Wait for all in-flight command buffers to finish
            for _ in 0..<3 { inflight.wait() }
            for _ in 0..<3 { inflight.signal() }
        }

        // Warmup ~0.3s, baseline sample, measure over ~0.6s (total ~0.9s)
        Thread.sleep(forTimeInterval: 0.3)
        var baseline = MacHUDSnapshot()
        machud_telemetry_sample(ctx, UInt32(MACHUD_POLL_GPU.rawValue), &baseline)
        Thread.sleep(forTimeInterval: 0.6)
        var snap = MacHUDSnapshot()
        machud_telemetry_sample(ctx, UInt32(MACHUD_POLL_GPU.rawValue), &snap)

        stop.set(true)
        group.wait()

        print(String(format: "Test A (Metal Compute + 60 Hz IOAccelerator contention): GPU=%.1f%% Mem=%.0f MB",
                     snap.gpu_util, Double(snap.gpu_mem_in_use) / 1_048_576.0))
        check(snap.gpu_util >= 60.0,
              String(format: "Test A GPU utilization >= 60%% (measured %.1f%%)", snap.gpu_util))
    } catch {
        fputs("FAIL: Test A Metal setup failed: \(error)\n", stderr)
        exit(1)
    }

    // ---- Test B: Metal Ray Tracing (if supported) ----
    if dev.supportsRaytracing {
        do {
            let triVerts: [Float] = [
                -1.0, -1.0, 0.0,
                 1.0, -1.0, 0.0,
                 0.0,  1.0, 0.0
            ]
            guard let vertBuf = dev.makeBuffer(
                bytes: triVerts,
                length: triVerts.count * MemoryLayout<Float>.stride,
                options: .storageModeShared
            ) else {
                fputs("FAIL: Failed to allocate RT vertex buffer\n", stderr)
                exit(1)
            }

            let geom = MTLAccelerationStructureTriangleGeometryDescriptor()
            geom.vertexBuffer = vertBuf
            geom.vertexStride = 3 * MemoryLayout<Float>.stride
            geom.triangleCount = 1
            geom.opaque = true

            let accelDesc = MTLPrimitiveAccelerationStructureDescriptor()
            accelDesc.geometryDescriptors = [geom]

            let sizes = dev.accelerationStructureSizes(descriptor: accelDesc)
            guard let accel = dev.makeAccelerationStructure(size: sizes.accelerationStructureSize),
                  let scratch = dev.makeBuffer(length: max(sizes.buildScratchBufferSize, 256), options: .storageModePrivate),
                  let buildCmd = queue.makeCommandBuffer(),
                  let accelEnc = buildCmd.makeAccelerationStructureCommandEncoder() else {
                fputs("FAIL: Failed to create RT acceleration structure\n", stderr)
                exit(1)
            }
            accelEnc.build(accelerationStructure: accel, descriptor: accelDesc, scratchBuffer: scratch, scratchBufferOffset: 0)
            accelEnc.endEncoding()
            buildCmd.commit()
            buildCmd.waitUntilCompleted()

            let rtSource = """
            #include <metal_stdlib>
            using namespace metal;
            using namespace metal::raytracing;

            kernel void burn_raytrace(primitive_acceleration_structure accel [[buffer(0)]],
                                      device float *out [[buffer(1)]],
                                      constant uint &iters [[buffer(2)]],
                                      uint tid [[thread_position_in_grid]]) {
                intersector<triangle_data> inter;
                inter.assume_geometry_type(geometry_type::triangle);
                ray r;
                float fx = (float(tid & 255u) / 255.0f) - 0.5f;
                float fy = (float((tid >> 8) & 255u) / 255.0f) - 0.5f;
                r.origin = float3(fx, fy, -1.0f);
                r.direction = float3(0.0f, 0.0f, 1.0f);
                r.min_distance = 0.001f;
                r.max_distance = 10.0f;

                float acc = 0.0f;
                for (uint i = 0; i < iters; i++) {
                    r.origin.x = fx + float(i & 15u) * 0.001f;
                    auto res = inter.intersect(r, accel);
                    if (res.type == intersection_type::triangle) {
                        acc += res.distance;
                    }
                }
                out[tid] = acc;
            }
            """
            let lib = try dev.makeLibrary(source: rtSource, options: nil)
            guard let fn = lib.makeFunction(name: "burn_raytrace") else {
                fputs("FAIL: Missing burn_raytrace function\n", stderr)
                exit(1)
            }
            let pso = try dev.makeComputePipelineState(function: fn)
            let threadCount = 1 << 16 // 65,536 threads
            guard let outBuf = dev.makeBuffer(length: threadCount * MemoryLayout<Float>.stride, options: .storageModePrivate) else {
                fputs("FAIL: Failed to allocate RT output buffer\n", stderr)
                exit(1)
            }
            var iters: UInt32 = 512
            let tgSize = MTLSize(width: min(pso.maxTotalThreadsPerThreadgroup, 256), height: 1, depth: 1)
            let gridSize = MTLSize(width: threadCount, height: 1, depth: 1)

            let stop = AtomicFlag()
            let group = DispatchGroup()
            let inflight = DispatchSemaphore(value: 3)

            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                defer { group.leave() }
                while !stop.get() {
                    inflight.wait()
                    if stop.get() {
                        inflight.signal()
                        break
                    }
                    guard let cmd = queue.makeCommandBuffer(),
                          let enc = cmd.makeComputeCommandEncoder() else {
                        inflight.signal()
                        break
                    }
                    enc.setComputePipelineState(pso)
                    enc.setAccelerationStructure(accel, bufferIndex: 0)
                    enc.setBuffer(outBuf, offset: 0, index: 1)
                    enc.setBytes(&iters, length: MemoryLayout<UInt32>.stride, index: 2)
                    enc.dispatchThreads(gridSize, threadsPerThreadgroup: tgSize)
                    enc.endEncoding()
                    cmd.addCompletedHandler { _ in inflight.signal() }
                    cmd.commit()
                }
                for _ in 0..<3 { inflight.wait() }
                for _ in 0..<3 { inflight.signal() }
            }

            // Warmup ~0.3s, baseline sample, measure over ~0.6s (total ~0.9s)
            Thread.sleep(forTimeInterval: 0.3)
            var baseline = MacHUDSnapshot()
            machud_telemetry_sample(ctx, UInt32(MACHUD_POLL_GPU.rawValue), &baseline)
            Thread.sleep(forTimeInterval: 0.6)
            var snap = MacHUDSnapshot()
            machud_telemetry_sample(ctx, UInt32(MACHUD_POLL_GPU.rawValue), &snap)

            stop.set(true)
            group.wait()

            print(String(format: "Test B (Metal Ray Tracing): GPU=%.1f%%", snap.gpu_util))
            check(snap.gpu_util >= 60.0,
                  String(format: "Test B RT GPU utilization >= 60%% (measured %.1f%%)", snap.gpu_util))
        } catch {
            fputs("FAIL: Test B Metal RT setup failed: \(error)\n", stderr)
            exit(1)
        }
    } else {
        print("SKIP: Test B (Metal raytracing unsupported on \(dev.name))")
    }

    // ---- Test C: 60 FPS paced Metal render (~30% duty cycle) + 60 Hz PerformanceStatistics contention ----
    do {
        let renderSource = """
        #include <metal_stdlib>
        using namespace metal;

        struct VSOut {
            float4 pos [[position]];
            float2 uv;
        };

        vertex VSOut fs_tri_vs(uint vid [[vertex_id]]) {
            float2 pos = float2((vid == 1) ? 3.0f : -1.0f, (vid == 2) ? 3.0f : -1.0f);
            VSOut o;
            o.pos = float4(pos, 0.0f, 1.0f);
            o.uv = pos * 0.5f + 0.5f;
            return o;
        }

        fragment float4 burn_frag(VSOut in [[stage_in]], constant uint &iters [[buffer(0)]]) {
            float4 c = float4(in.uv.x, in.uv.y, 0.25f, 1.0f);
            for (uint i = 0; i < iters; i++) {
                c.x = fma(sin(c.x + c.y), 0.5f, 0.5f);
                c.y = fma(cos(c.y + c.z), 0.5f, 0.5f);
                c.z = fma(sin(c.z + c.x), 0.5f, 0.5f);
            }
            return c;
        }
        """
        let lib = try dev.makeLibrary(source: renderSource, options: nil)
        guard let vs = lib.makeFunction(name: "fs_tri_vs"),
              let fs = lib.makeFunction(name: "burn_frag") else {
            fputs("FAIL: Missing render shader functions\n", stderr)
            exit(1)
        }

        let pipeDesc = MTLRenderPipelineDescriptor()
        pipeDesc.vertexFunction = vs
        pipeDesc.fragmentFunction = fs
        pipeDesc.colorAttachments[0].pixelFormat = .bgra8Unorm
        let rpso = try dev.makeRenderPipelineState(descriptor: pipeDesc)

        let texDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: 1024,
            height: 1024,
            mipmapped: false
        )
        texDesc.usage = .renderTarget
        texDesc.storageMode = .private
        guard let targetTex = dev.makeTexture(descriptor: texDesc) else {
            fputs("FAIL: Failed to create render target texture\n", stderr)
            exit(1)
        }

        func submitRenderPass(iters: UInt32, wait: Bool) -> Double {
            var localIters = iters
            let rp = MTLRenderPassDescriptor()
            rp.colorAttachments[0].texture = targetTex
            rp.colorAttachments[0].loadAction = .dontCare
            rp.colorAttachments[0].storeAction = .store
            let t0 = DispatchTime.now().uptimeNanoseconds
            guard let cmd = queue.makeCommandBuffer(),
                  let enc = cmd.makeRenderCommandEncoder(descriptor: rp) else {
                return 0
            }
            enc.setRenderPipelineState(rpso)
            enc.setFragmentBytes(&localIters, length: MemoryLayout<UInt32>.stride, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            enc.endEncoding()
            cmd.commit()
            if wait {
                cmd.waitUntilCompleted()
            }
            let t1 = DispatchTime.now().uptimeNanoseconds
            return Double(t1 - t0) / 1_000_000.0
        }

        // Auto-calibrate fragment iterations to ~5.0 ms (~30% of a 16.67 ms 60 FPS frame)
        _ = submitRenderPass(iters: 32, wait: true) // shader/GPU warmup
        var fragIters: UInt32 = 128
        for _ in 0..<3 {
            let ms = submitRenderPass(iters: fragIters, wait: true)
            if ms > 0.05 {
                let scaled = Double(fragIters) * (5.0 / ms)
                fragIters = UInt32(max(16.0, min(8192.0, scaled)))
            } else {
                fragIters = min(fragIters * 4, 8192)
            }
        }
        let calibratedMs = submitRenderPass(iters: fragIters, wait: true)

        let stop = AtomicFlag()
        let group = DispatchGroup()
        startIOAccelContention(stop: stop, group: group)

        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            defer { group.leave() }
            let framePeriodNs: UInt64 = 16_666_667 // 60 FPS
            var nextFrameNs = DispatchTime.now().uptimeNanoseconds
            while !stop.get() {
                _ = submitRenderPass(iters: fragIters, wait: true)
                nextFrameNs += framePeriodNs
                let nowNs = DispatchTime.now().uptimeNanoseconds
                if nextFrameNs > nowNs {
                    let sleepUs = UInt32(min((nextFrameNs - nowNs) / 1000, 20_000))
                    usleep(sleepUs)
                } else {
                    nextFrameNs = nowNs
                }
            }
        }

        // Warmup ~0.2s, baseline, then 2 sequential 0.5s samples (total ~1.2s)
        Thread.sleep(forTimeInterval: 0.2)
        var baseline = MacHUDSnapshot()
        machud_telemetry_sample(ctx, UInt32(MACHUD_POLL_GPU.rawValue), &baseline)

        Thread.sleep(forTimeInterval: 0.5)
        var sample1 = MacHUDSnapshot()
        machud_telemetry_sample(ctx, UInt32(MACHUD_POLL_GPU.rawValue), &sample1)

        Thread.sleep(forTimeInterval: 0.5)
        var sample2 = MacHUDSnapshot()
        machud_telemetry_sample(ctx, UInt32(MACHUD_POLL_GPU.rawValue), &sample2)

        stop.set(true)
        group.wait()

        print(String(format: "Test C (60 FPS ~%.1f ms pass, iters=%u + 60 Hz contention): sample1=%.1f%% sample2=%.1f%%",
                     calibratedMs, fragIters, sample1.gpu_util, sample2.gpu_util))
        check(sample1.gpu_util >= 15.0,
              String(format: "Test C sample 1 GPU utilization >= 15%% (measured %.1f%%)", sample1.gpu_util))
        check(sample2.gpu_util >= 15.0,
              String(format: "Test C sample 2 GPU utilization >= 15%% (measured %.1f%%)", sample2.gpu_util))
    } catch {
        fputs("FAIL: Test C Metal render setup failed: \(error)\n", stderr)
        exit(1)
    }

    print("All --verify-gpu-load checks PASSED.")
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

if !verifyGpuLoad || verifyMode {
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
        machud_telemetry_sample(
            ctx,
            UInt32(MACHUD_POLL_CPU.rawValue | MACHUD_POLL_GPU.rawValue | MACHUD_POLL_NETWORK.rawValue),
            &afterReset
        )
        check(afterReset.net_in_bps == 0 && afterReset.net_out_bps == 0, "Delta reset clears wake spikes")
        check(!afterReset.gpu_util.isNaN && afterReset.gpu_util >= 0 && afterReset.gpu_util <= 100.5,
              "Post-reset GPU utilization in 0..100% (\(String(format: "%.1f", afterReset.gpu_util))%)")
        print("All CTelemetry smoke checks PASSED.")
    }
}

if verifyGpuLoad {
    runVerifyGpuLoad(ctx: ctx)
}
