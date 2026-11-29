#include "telemetry_internal.h"
#include <string.h>
#include <stdio.h>
#include <math.h>

#define SMC_CMD_READ_BYTES   5
#define SMC_CMD_READ_INDEX   8
#define SMC_CMD_READ_KEYINFO 9
#define KERNEL_INDEX_SMC     2

static uint32_t fourcc(const char *s) {
    return ((uint32_t)(uint8_t)s[0] << 24)
         | ((uint32_t)(uint8_t)s[1] << 16)
         | ((uint32_t)(uint8_t)s[2] << 8)
         |  (uint32_t)(uint8_t)s[3];
}

static void fourcc_to_str(uint32_t v, char out[5]) {
    out[0] = (char)((v >> 24) & 0xFF);
    out[1] = (char)((v >> 16) & 0xFF);
    out[2] = (char)((v >> 8) & 0xFF);
    out[3] = (char)(v & 0xFF);
    out[4] = '\0';
}

static bool smc_call(io_connect_t conn, const SMCKeyData_t *in, SMCKeyData_t *out) {
    size_t outSize = sizeof(SMCKeyData_t);
    kern_return_t kr = IOConnectCallStructMethod(conn, KERNEL_INDEX_SMC, in, sizeof(SMCKeyData_t), out, &outSize);
    return kr == KERN_SUCCESS && out->result == 0;
}

static bool smc_get_keyinfo(io_connect_t conn, uint32_t key, SMCKeyData_keyInfo_t *outInfo) {
    SMCKeyData_t in, out;
    memset(&in, 0, sizeof(in));
    memset(&out, 0, sizeof(out));
    in.key = key;
    in.data8 = SMC_CMD_READ_KEYINFO;
    if (!smc_call(conn, &in, &out)) return false;
    *outInfo = out.keyInfo;
    return true;
}

static bool smc_read_cached_float(io_connect_t conn, const CachedSMCKey *ck, float *outVal) {
    if (!conn || !ck || !ck->valid) return false;
    SMCKeyData_t in, out;
    memset(&in, 0, sizeof(in));
    memset(&out, 0, sizeof(out));
    in.key = ck->key;
    in.keyInfo.dataSize = ck->info.dataSize;
    in.data8 = SMC_CMD_READ_BYTES;
    if (!smc_call(conn, &in, &out)) return false;

    char ty[5];
    fourcc_to_str(ck->info.dataType, ty);

    if (memcmp(ty, "flt ", 4) == 0 && ck->info.dataSize == 4) {
        float f = 0.0f;
        memcpy(&f, out.bytes, 4);
        if (isnan(f) || isinf(f)) return false;
        *outVal = f;
        return true;
    }
    if (memcmp(ty, "sp78", 4) == 0 && ck->info.dataSize == 2) {
        int16_t raw = (int16_t)(((uint16_t)out.bytes[0] << 8) | out.bytes[1]);
        *outVal = (float)raw / 256.0f;
        return true;
    }
    if (memcmp(ty, "fpe2", 4) == 0 && ck->info.dataSize == 2) {
        uint16_t raw = (uint16_t)(((uint16_t)out.bytes[0] << 8) | out.bytes[1]);
        *outVal = (float)raw / 4.0f;
        return true;
    }
    if (memcmp(ty, "ui8 ", 4) == 0 && ck->info.dataSize == 1) {
        *outVal = (float)out.bytes[0];
        return true;
    }
    if (memcmp(ty, "ui16", 4) == 0 && ck->info.dataSize == 2) {
        uint16_t u = (uint16_t)(((uint16_t)out.bytes[0] << 8) | out.bytes[1]);
        *outVal = (float)u;
        return true;
    }
    if (memcmp(ty, "ui32", 4) == 0 && ck->info.dataSize == 4) {
        uint32_t u = ((uint32_t)out.bytes[0] << 24) | ((uint32_t)out.bytes[1] << 16)
                   | ((uint32_t)out.bytes[2] << 8)  |  (uint32_t)out.bytes[3];
        *outVal = (float)u;
        return true;
    }
    return false;
}

static bool smc_cache_named(io_connect_t conn, const char *name, CachedSMCKey *outKey) {
    uint32_t k = fourcc(name);
    SMCKeyData_keyInfo_t info;
    if (!smc_get_keyinfo(conn, k, &info)) return false;
    outKey->key = k;
    outKey->info = info;
    outKey->valid = true;
    return true;
}

static bool smc_key_by_index(io_connect_t conn, uint32_t idx, uint32_t *outKey) {
    SMCKeyData_t in, out;
    memset(&in, 0, sizeof(in));
    memset(&out, 0, sizeof(out));
    in.data8 = SMC_CMD_READ_INDEX;
    in.data32 = idx;
    if (!smc_call(conn, &in, &out)) return false;
    *outKey = out.key;
    return true;
}

static void pick_spread_keys(const CachedSMCKey *src, int srcCount, CachedSMCKey *dst, int *dstCount, int maxPick) {
    if (srcCount <= 0 || maxPick <= 0) return;
    int take = srcCount < maxPick ? srcCount : maxPick;
    for (int i = 0; i < take && *dstCount < MACHUD_MAX_TEMP_KEYS; i++) {
        int idx = (take == 1) ? 0 : (i * (srcCount - 1)) / (take - 1);
        // Avoid duplicates
        bool dup = false;
        for (int j = 0; j < *dstCount; j++) {
            if (dst[j].key == src[idx].key) { dup = true; break; }
        }
        if (!dup) dst[(*dstCount)++] = src[idx];
    }
}

void machud_smc_init(MacHUDTelemetryContext *ctx) {
    io_service_t svc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
    if (!svc) return;
    kern_return_t kr = IOServiceOpen(svc, mach_task_self(), 0, &ctx->smc_conn);
    IOObjectRelease(svc);
    if (kr != KERN_SUCCESS || !ctx->smc_conn) {
        ctx->smc_conn = 0;
        return;
    }

    // 1. Fans (universal M1-M6: 0 for fanless Air, 1 for Mini, 2 for Pro/Studio)
    CachedSMCKey fnumKey = {0};
    float fnumVal = 0.0f;
    if (smc_cache_named(ctx->smc_conn, "FNum", &fnumKey) && smc_read_cached_float(ctx->smc_conn, &fnumKey, &fnumVal)) {
        int n = (int)(fnumVal + 0.5f);
        if (n < 0) n = 0;
        if (n > MACHUD_MAX_FANS) n = MACHUD_MAX_FANS;
        ctx->hw.fan_count = n;

        for (int i = 0; i < n; i++) {
            char kAc[5], kMn[5], kMx[5];
            snprintf(kAc, sizeof(kAc), "F%dAc", i);
            snprintf(kMn, sizeof(kMn), "F%dMn", i);
            snprintf(kMx, sizeof(kMx), "F%dMx", i);
            smc_cache_named(ctx->smc_conn, kAc, &ctx->fan_act_keys[i]);
            CachedSMCKey mn = {0}, mx = {0};
            if (smc_cache_named(ctx->smc_conn, kMn, &mn)) smc_read_cached_float(ctx->smc_conn, &mn, &ctx->fan_min_rpm[i]);
            if (smc_cache_named(ctx->smc_conn, kMx, &mx)) smc_read_cached_float(ctx->smc_conn, &mx, &ctx->fan_max_rpm[i]);
        }
    }

    // 2. Power (PSTR = System Total Power, PHPC = High-Power Compute Rail)
    float pval = 0.0f;
    if (smc_cache_named(ctx->smc_conn, "PSTR", &ctx->power_sys_key) && smc_read_cached_float(ctx->smc_conn, &ctx->power_sys_key, &pval)) {
        ctx->hw.has_power = true;
    } else {
        ctx->power_sys_key.valid = false;
    }
    if (smc_cache_named(ctx->smc_conn, "PHPC", &ctx->power_compute_key) && smc_read_cached_float(ctx->smc_conn, &ctx->power_compute_key, &pval)) {
        ctx->hw.has_power = true;
    } else {
        ctx->power_compute_key.valid = false;
    }

    // 3. One-time universal temperature key discovery (bounded spatial sample: 6 CPU + 2 GPU = 8 reads/tick)
    CachedSMCKey numKeysKey = {0};
    float totalKeysF = 0.0f;
    if (smc_cache_named(ctx->smc_conn, "#KEY", &numKeysKey) && smc_read_cached_float(ctx->smc_conn, &numKeysKey, &totalKeysF)) {
        uint32_t totalKeys = (uint32_t)totalKeysF;
        if (totalKeys > 4096) totalKeys = 4096;

        CachedSMCKey pCpuCands[64];
        int pCpuCandCount = 0;
        CachedSMCKey eCpuCands[32];
        int eCpuCandCount = 0;
        CachedSMCKey gpuCands[64];
        int gpuCandCount = 0;

        for (uint32_t i = 0; i < totalKeys; i++) {
            uint32_t k = 0;
            if (!smc_key_by_index(ctx->smc_conn, i, &k)) continue;
            char name[5];
            fourcc_to_str(k, name);
            if (name[0] != 'T') continue;
            // Exclude known static calibration keys (e.g. TR0Z = 51.82 C)
            if (memcmp(name, "TR0Z", 4) == 0) continue;

            bool isPCpu = (name[1] == 'p' || name[1] == 'c');
            bool isECpu = (name[1] == 'e');
            bool isGpu  = (name[1] == 'g');
            if (!isPCpu && !isECpu && !isGpu) continue;

            CachedSMCKey ck = {0};
            if (!smc_get_keyinfo(ctx->smc_conn, k, &ck.info)) continue;
            ck.key = k;
            ck.valid = true;

            char ty[5];
            fourcc_to_str(ck.info.dataType, ty);
            if (memcmp(ty, "flt ", 4) != 0 && memcmp(ty, "sp78", 4) != 0) continue;

            float v = 0.0f;
            if (!smc_read_cached_float(ctx->smc_conn, &ck, &v)) continue;
            if (v <= 10.0f || v >= 130.0f) continue;

            if (isPCpu && pCpuCandCount < 64) pCpuCands[pCpuCandCount++] = ck;
            if (isECpu && eCpuCandCount < 32) eCpuCands[eCpuCandCount++] = ck;
            if (isGpu  && gpuCandCount  < 64) gpuCands[gpuCandCount++]   = ck;
        }

        // Spatial sample: 4 spread P/Super keys + 2 spread E-core keys (or up to 6 P/Tc if no E-cores), and 2 spread GPU keys
        int pQuota = eCpuCandCount > 0 ? 4 : 6;
        pick_spread_keys(pCpuCands, pCpuCandCount, ctx->cpu_temp_keys, &ctx->cpu_temp_key_count, pQuota);
        pick_spread_keys(eCpuCands, eCpuCandCount, ctx->cpu_temp_keys, &ctx->cpu_temp_key_count, 2);
        pick_spread_keys(gpuCands,  gpuCandCount,  ctx->gpu_temp_keys, &ctx->gpu_temp_key_count, 2);
    }

    ctx->hw.has_cpu_temp = ctx->cpu_temp_key_count > 0;
    ctx->hw.has_gpu_temp = ctx->gpu_temp_key_count > 0;
}

void machud_smc_destroy(MacHUDTelemetryContext *ctx) {
    if (ctx->smc_conn) {
        IOServiceClose(ctx->smc_conn);
        ctx->smc_conn = 0;
    }
}

void machud_smc_sample_temp(MacHUDTelemetryContext *ctx, MacHUDSnapshot *snap) {
    if (!ctx->smc_conn) return;

    float cpuSum = 0.0f;
    int cpuCount = 0;
    for (int i = 0; i < ctx->cpu_temp_key_count; i++) {
        float v = 0.0f;
        if (smc_read_cached_float(ctx->smc_conn, &ctx->cpu_temp_keys[i], &v) && v > 10.0f && v < 130.0f) {
            cpuSum += v;
            cpuCount++;
        }
    }
    if (cpuCount > 0) snap->cpu_temp_c = cpuSum / (float)cpuCount;

    float gpuSum = 0.0f;
    int gpuCount = 0;
    for (int i = 0; i < ctx->gpu_temp_key_count; i++) {
        float v = 0.0f;
        if (smc_read_cached_float(ctx->smc_conn, &ctx->gpu_temp_keys[i], &v) && v > 10.0f && v < 130.0f) {
            gpuSum += v;
            gpuCount++;
        }
    }
    if (gpuCount > 0) snap->gpu_temp_c = gpuSum / (float)gpuCount;
}

void machud_smc_sample_fan(MacHUDTelemetryContext *ctx, MacHUDSnapshot *snap) {
    if (!ctx->smc_conn) return;
    snap->fan_count = ctx->hw.fan_count;
    for (int i = 0; i < ctx->hw.fan_count && i < MACHUD_MAX_FANS; i++) {
        float rpm = 0.0f;
        if (smc_read_cached_float(ctx->smc_conn, &ctx->fan_act_keys[i], &rpm)) {
            snap->fan_rpm[i] = rpm;
        }
        snap->fan_min_rpm[i] = ctx->fan_min_rpm[i];
        snap->fan_max_rpm[i] = ctx->fan_max_rpm[i];
    }
}

void machud_smc_sample_power(MacHUDTelemetryContext *ctx, MacHUDSnapshot *snap) {
    if (!ctx->smc_conn) return;
    float v = 0.0f;
    if (ctx->power_sys_key.valid && smc_read_cached_float(ctx->smc_conn, &ctx->power_sys_key, &v) && v >= 0.0f && v < 500.0f) {
        snap->system_power_w = v;
    }
    if (ctx->power_compute_key.valid && smc_read_cached_float(ctx->smc_conn, &ctx->power_compute_key, &v) && v >= 0.0f && v < 500.0f) {
        snap->compute_power_w = v;
    }
}
