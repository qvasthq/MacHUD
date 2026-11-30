#include "telemetry_internal.h"
#include <stdlib.h>
#include <string.h>
#include <math.h>

MacHUDTelemetryContext *machud_telemetry_create(void) {
    MacHUDTelemetryContext *ctx = (MacHUDTelemetryContext *)calloc(1, sizeof(MacHUDTelemetryContext));
    if (!ctx) return NULL;

    mach_timebase_info(&ctx->timebase);
    machud_cpu_init(ctx);
    machud_gpu_init(ctx);
    machud_mem_net_init(ctx);
    machud_smc_init(ctx);
    return ctx;
}

void machud_telemetry_destroy(MacHUDTelemetryContext *ctx) {
    if (!ctx) return;
    machud_gpu_destroy(ctx);
    machud_mem_net_destroy(ctx);
    machud_smc_destroy(ctx);
    free(ctx);
}

void machud_telemetry_get_hw_info(const MacHUDTelemetryContext *ctx, MacHUDHardwareInfo *out_info) {
    if (!ctx || !out_info) return;
    *out_info = ctx->hw;
}

void machud_telemetry_reset_deltas(MacHUDTelemetryContext *ctx) {
    if (!ctx) return;
    machud_cpu_reset(ctx);
    machud_gpu_reset(ctx);
    machud_net_reset(ctx);
}

void machud_telemetry_sample(MacHUDTelemetryContext *ctx, uint32_t mask, MacHUDSnapshot *out_snap) {
    if (!ctx || !out_snap) return;
    memset(out_snap, 0, sizeof(*out_snap));
    out_snap->cpu_temp_c = NAN;
    out_snap->gpu_temp_c = NAN;
    out_snap->system_power_w = NAN;
    out_snap->compute_power_w = NAN;
    out_snap->mem_total = ctx->hw.total_ram_bytes;
    out_snap->fan_count = ctx->hw.fan_count;

    if (mask & MACHUD_POLL_CPU)     machud_cpu_sample(ctx, out_snap);
    if (mask & MACHUD_POLL_GPU)     machud_gpu_sample(ctx, out_snap);
    if (mask & MACHUD_POLL_MEMORY)  machud_mem_sample(ctx, out_snap);
    if (mask & MACHUD_POLL_NETWORK) machud_net_sample(ctx, out_snap);
    if (mask & MACHUD_POLL_TEMP)    machud_smc_sample_temp(ctx, out_snap);
    if (mask & MACHUD_POLL_FAN)     machud_smc_sample_fan(ctx, out_snap);
    if (mask & MACHUD_POLL_POWER)   machud_smc_sample_power(ctx, out_snap);
}
