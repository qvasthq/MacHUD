#include "telemetry_internal.h"
#include <sys/sysctl.h>
#include <string.h>
#include <CoreFoundation/CoreFoundation.h>

static int read_sysctl_int(const char *name, int def_val) {
    int val = def_val;
    size_t sz = sizeof(val);
    if (sysctlbyname(name, &val, &sz, NULL, 0) != 0) return def_val;
    return val;
}

static bool read_sysctl_str(const char *name, char *buf, size_t cap) {
    size_t sz = cap - 1;
    if (sysctlbyname(name, buf, &sz, NULL, 0) != 0) return false;
    buf[sz] = '\0';
    return true;
}

static bool map_cores_from_devicetree(MacHUDTelemetryContext *ctx) {
    io_registry_entry_t cpus = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/cpus");
    if (!cpus) return false;

    io_iterator_t iter = 0;
    if (IORegistryEntryGetChildIterator(cpus, "IODeviceTree", &iter) != KERN_SUCCESS) {
        IOObjectRelease(cpus);
        return false;
    }

    int mapped = 0;
    io_registry_entry_t entry;
    while ((entry = IOIteratorNext(iter)) != 0) {
        CFTypeRef idRef = IORegistryEntryCreateCFProperty(entry, CFSTR("logical-cpu-id"), kCFAllocatorDefault, 0);
        CFTypeRef typeRef = IORegistryEntryCreateCFProperty(entry, CFSTR("cluster-type"), kCFAllocatorDefault, 0);

        int32_t logicalId = -1;
        if (idRef && CFGetTypeID(idRef) == CFDataGetTypeID() && CFDataGetLength((CFDataRef)idRef) >= 4) {
            memcpy(&logicalId, CFDataGetBytePtr((CFDataRef)idRef), 4);
        } else if (idRef && CFGetTypeID(idRef) == CFNumberGetTypeID()) {
            CFNumberGetValue((CFNumberRef)idRef, kCFNumberSInt32Type, &logicalId);
        }

        char ctype = 0;
        if (typeRef && CFGetTypeID(typeRef) == CFDataGetTypeID() && CFDataGetLength((CFDataRef)typeRef) >= 1) {
            ctype = (char)CFDataGetBytePtr((CFDataRef)typeRef)[0];
        } else if (typeRef && CFGetTypeID(typeRef) == CFStringGetTypeID()) {
            char tmp[8] = {0};
            if (CFStringGetCString((CFStringRef)typeRef, tmp, sizeof(tmp), kCFStringEncodingUTF8)) {
                ctype = tmp[0];
            }
        }

        if (logicalId >= 0 && logicalId < MACHUD_MAX_CPUS && ctype != 0) {
            if (ctx->hw.perf_levels >= 3) {
                // Apple M6+ 3-tier: E = Efficiency, M = Performance, P = Super
                if (ctype == 'E')      ctx->cpu_tier[logicalId] = TIER_E;
                else if (ctype == 'M') ctx->cpu_tier[logicalId] = TIER_P;
                else                   ctx->cpu_tier[logicalId] = TIER_S;
            } else {
                // Apple M1-M5 2-tier: E = Efficiency, P = Performance
                ctx->cpu_tier[logicalId] = (ctype == 'E') ? TIER_E : TIER_P;
            }
            mapped++;
        }

        if (idRef) CFRelease(idRef);
        if (typeRef) CFRelease(typeRef);
        IOObjectRelease(entry);
    }

    IOObjectRelease(iter);
    IOObjectRelease(cpus);
    return mapped > 0;
}

void machud_cpu_init(MacHUDTelemetryContext *ctx) {
    if (!read_sysctl_str("machdep.cpu.brand_string", ctx->hw.chip_name, sizeof(ctx->hw.chip_name))) {
        strncpy(ctx->hw.chip_name, "Apple Silicon", sizeof(ctx->hw.chip_name) - 1);
    }

    ctx->hw.total_cores = read_sysctl_int("hw.logicalcpu", 1);
    if (ctx->hw.total_cores > MACHUD_MAX_CPUS) ctx->hw.total_cores = MACHUD_MAX_CPUS;

    int levels = read_sysctl_int("hw.nperflevels", 1);
    ctx->hw.perf_levels = levels;

    if (levels >= 3) {
        // M6+: perflevel0 = Super, perflevel1 = Performance, perflevel2 = Efficiency
        ctx->hw.s_cores = read_sysctl_int("hw.perflevel0.physicalcpu", 0);
        ctx->hw.p_cores = read_sysctl_int("hw.perflevel1.physicalcpu", 0);
        ctx->hw.e_cores = read_sysctl_int("hw.perflevel2.physicalcpu", 0);
    } else if (levels == 2) {
        // M1-M5: perflevel0 = Performance, perflevel1 = Efficiency
        ctx->hw.s_cores = 0;
        ctx->hw.p_cores = read_sysctl_int("hw.perflevel0.physicalcpu", 0);
        ctx->hw.e_cores = read_sysctl_int("hw.perflevel1.physicalcpu", 0);
    } else {
        ctx->hw.s_cores = 0;
        ctx->hw.p_cores = ctx->hw.total_cores;
        ctx->hw.e_cores = 0;
    }

    // Default fallback mapping before reading IODeviceTree:/cpus
    for (int i = 0; i < ctx->hw.total_cores; i++) {
        if (i < ctx->hw.e_cores) {
            ctx->cpu_tier[i] = TIER_E;
        } else if (i < ctx->hw.e_cores + ctx->hw.s_cores) {
            ctx->cpu_tier[i] = TIER_S;
        } else {
            ctx->cpu_tier[i] = TIER_P;
        }
    }
    map_cores_from_devicetree(ctx);

    // Seed baseline CPU ticks so the first poll has real utilization immediately
    MacHUDSnapshot dummy;
    machud_cpu_sample(ctx, &dummy);
}

void machud_cpu_reset(MacHUDTelemetryContext *ctx) {
    ctx->has_prev_cpu = false;
}

void machud_cpu_sample(MacHUDTelemetryContext *ctx, MacHUDSnapshot *snap) {
    natural_t numCPUs = 0;
    processor_info_array_t cpuInfo = NULL;
    mach_msg_type_number_t numCpuInfo = 0;

    kern_return_t kr = host_processor_info(
        mach_host_self(),
        PROCESSOR_CPU_LOAD_INFO,
        &numCPUs,
        &cpuInfo,
        &numCpuInfo
    );
    if (kr != KERN_SUCCESS || !cpuInfo) return;

    int count = (int)numCPUs;
    if (count > MACHUD_MAX_CPUS) count = MACHUD_MAX_CPUS;

    uint64_t total_active = 0, total_all = 0;
    uint64_t tier_active[3] = {0, 0, 0};
    uint64_t tier_all[3] = {0, 0, 0};

    for (int i = 0; i < count; i++) {
        uint32_t user = (uint32_t)cpuInfo[i * CPU_STATE_MAX + CPU_STATE_USER];
        uint32_t sys  = (uint32_t)cpuInfo[i * CPU_STATE_MAX + CPU_STATE_SYSTEM];
        uint32_t idle = (uint32_t)cpuInfo[i * CPU_STATE_MAX + CPU_STATE_IDLE];
        uint32_t nice = (uint32_t)cpuInfo[i * CPU_STATE_MAX + CPU_STATE_NICE];

        if (ctx->has_prev_cpu && i < ctx->prev_cpu_count) {
            uint32_t dUser = user - ctx->prev_cpu_ticks[i][CPU_STATE_USER];
            uint32_t dSys  = sys  - ctx->prev_cpu_ticks[i][CPU_STATE_SYSTEM];
            uint32_t dIdle = idle - ctx->prev_cpu_ticks[i][CPU_STATE_IDLE];
            uint32_t dNice = nice - ctx->prev_cpu_ticks[i][CPU_STATE_NICE];

            uint64_t active = (uint64_t)dUser + dSys + dNice;
            uint64_t all = active + dIdle;

            total_active += active;
            total_all += all;

            int t = (int)ctx->cpu_tier[i];
            if (t >= 0 && t < 3) {
                tier_active[t] += active;
                tier_all[t] += all;
            }
        }

        ctx->prev_cpu_ticks[i][CPU_STATE_USER]   = user;
        ctx->prev_cpu_ticks[i][CPU_STATE_SYSTEM] = sys;
        ctx->prev_cpu_ticks[i][CPU_STATE_IDLE]   = idle;
        ctx->prev_cpu_ticks[i][CPU_STATE_NICE]   = nice;
    }

    vm_deallocate(mach_task_self(), (vm_address_t)cpuInfo, numCpuInfo * sizeof(integer_t));

    if (ctx->has_prev_cpu && total_all > 0) {
        snap->cpu_total     = (float)((double)total_active * 100.0 / (double)total_all);
        snap->cpu_e_cluster = tier_all[TIER_E] > 0 ? (float)((double)tier_active[TIER_E] * 100.0 / (double)tier_all[TIER_E]) : 0.0f;
        snap->cpu_p_cluster = tier_all[TIER_P] > 0 ? (float)((double)tier_active[TIER_P] * 100.0 / (double)tier_all[TIER_P]) : 0.0f;
        snap->cpu_s_cluster = tier_all[TIER_S] > 0 ? (float)((double)tier_active[TIER_S] * 100.0 / (double)tier_all[TIER_S]) : 0.0f;
    }

    ctx->prev_cpu_count = count;
    ctx->has_prev_cpu = true;
}
