#ifndef MACHUD_TELEMETRY_H
#define MACHUD_TELEMETRY_H

#include <stdint.h>
#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

#define MACHUD_MAX_FANS 4

typedef struct {
    char chip_name[128];
    int total_cores;
    int e_cores;
    int p_cores;
    int s_cores;
    int perf_levels;
    int gpu_cores;
    uint64_t total_ram_bytes;
    int fan_count;
    bool has_cpu_temp;
    bool has_gpu_temp;
    bool has_power;
} MacHUDHardwareInfo;

typedef enum {
    MACHUD_POLL_CPU     = 1 << 0,
    MACHUD_POLL_GPU     = 1 << 1,
    MACHUD_POLL_MEMORY  = 1 << 2,
    MACHUD_POLL_TEMP    = 1 << 3,
    MACHUD_POLL_FAN     = 1 << 4,
    MACHUD_POLL_NETWORK = 1 << 5,
    MACHUD_POLL_POWER   = 1 << 6,
    MACHUD_POLL_ALL     = 0x7F
} MacHUDPollMask;

typedef struct {
    float cpu_total;
    float cpu_e_cluster;
    float cpu_p_cluster;
    float cpu_s_cluster;

    float gpu_util;
    float gpu_renderer_util;
    float gpu_tiler_util;
    uint64_t gpu_mem_in_use;

    uint64_t mem_used;
    uint64_t mem_total;
    uint64_t mem_app;
    uint64_t mem_wired;
    uint64_t mem_compressed;
    uint64_t mem_cached;
    uint64_t swap_used;
    uint64_t swap_total;
    int mem_pressure_level;

    float cpu_temp_c;
    float gpu_temp_c;

    int fan_count;
    float fan_rpm[MACHUD_MAX_FANS];
    float fan_min_rpm[MACHUD_MAX_FANS];
    float fan_max_rpm[MACHUD_MAX_FANS];

    double net_in_bps;
    double net_out_bps;

    float system_power_w;
    float compute_power_w;
} MacHUDSnapshot;

typedef struct MacHUDTelemetryContext MacHUDTelemetryContext;

MacHUDTelemetryContext *machud_telemetry_create(void);
void machud_telemetry_destroy(MacHUDTelemetryContext *ctx);
void machud_telemetry_get_hw_info(const MacHUDTelemetryContext *ctx, MacHUDHardwareInfo *out_info);
void machud_telemetry_reset_deltas(MacHUDTelemetryContext *ctx);
void machud_telemetry_sample(MacHUDTelemetryContext *ctx, uint32_t mask, MacHUDSnapshot *out_snap);

#ifdef __cplusplus
}
#endif

#endif
