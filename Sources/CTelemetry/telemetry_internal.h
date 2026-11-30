#ifndef MACHUD_TELEMETRY_INTERNAL_H
#define MACHUD_TELEMETRY_INTERNAL_H

#include "include/telemetry.h"
#include <IOKit/IOKitLib.h>
#include <mach/mach.h>
#include <mach/mach_time.h>

#define MACHUD_MAX_CPUS 64
#define MACHUD_MAX_TEMP_KEYS 6

typedef enum {
    TIER_E = 0,
    TIER_P = 1,
    TIER_S = 2
} CoreTier;

typedef struct {
    char major;
    char minor;
    char build;
    char reserved;
    uint16_t release;
} SMCKeyData_vers_t;

typedef struct {
    uint16_t version;
    uint16_t length;
    uint32_t cpuPLimit;
    uint32_t gpuPLimit;
    uint32_t memPLimit;
} SMCKeyData_pLimitData_t;

typedef struct {
    uint32_t dataSize;
    uint32_t dataType;
    char dataAttributes;
} SMCKeyData_keyInfo_t;

typedef struct {
    uint32_t key;
    SMCKeyData_vers_t vers;
    SMCKeyData_pLimitData_t pLimitData;
    SMCKeyData_keyInfo_t keyInfo;
    char result;
    char status;
    char data8;
    uint32_t data32;
    uint8_t bytes[32];
} SMCKeyData_t;

typedef struct {
    uint32_t key;
    SMCKeyData_keyInfo_t info;
    bool valid;
} CachedSMCKey;

struct MacHUDTelemetryContext {
    MacHUDHardwareInfo hw;

    // CPU
    CoreTier cpu_tier[MACHUD_MAX_CPUS];
    uint32_t prev_cpu_ticks[MACHUD_MAX_CPUS][CPU_STATE_MAX];
    int prev_cpu_count;
    bool has_prev_cpu;

    // GPU
    io_service_t gpu_service;
    void *gpu_ioreport_lib;
    void *gpu_ioreport_sub;
    void *gpu_ioreport_subbed;
    void *gpu_ioreport_prev;
    uint64_t gpu_ioreport_prev_ns;
    bool gpu_ioreport_ready;

    // Memory & Network
    vm_size_t page_size;
    mach_timebase_info_data_t timebase;
    uint8_t *net_buf;
    size_t net_buf_cap;
    uint64_t prev_net_in;
    uint64_t prev_net_out;
    uint64_t prev_net_time;
    bool has_prev_net;

    // SMC
    io_connect_t smc_conn;
    CachedSMCKey cpu_temp_keys[MACHUD_MAX_TEMP_KEYS];
    int cpu_temp_key_count;
    CachedSMCKey gpu_temp_keys[MACHUD_MAX_TEMP_KEYS];
    int gpu_temp_key_count;

    CachedSMCKey fan_act_keys[MACHUD_MAX_FANS];
    float fan_min_rpm[MACHUD_MAX_FANS];
    float fan_max_rpm[MACHUD_MAX_FANS];

    CachedSMCKey power_sys_key;
    CachedSMCKey power_compute_key;
};

void machud_cpu_init(MacHUDTelemetryContext *ctx);
void machud_cpu_reset(MacHUDTelemetryContext *ctx);
void machud_cpu_sample(MacHUDTelemetryContext *ctx, MacHUDSnapshot *snap);

void machud_gpu_init(MacHUDTelemetryContext *ctx);
void machud_gpu_destroy(MacHUDTelemetryContext *ctx);
void machud_gpu_reset(MacHUDTelemetryContext *ctx);
void machud_gpu_sample(MacHUDTelemetryContext *ctx, MacHUDSnapshot *snap);

void machud_mem_net_init(MacHUDTelemetryContext *ctx);
void machud_mem_net_destroy(MacHUDTelemetryContext *ctx);
void machud_net_reset(MacHUDTelemetryContext *ctx);
void machud_mem_sample(MacHUDTelemetryContext *ctx, MacHUDSnapshot *snap);
void machud_net_sample(MacHUDTelemetryContext *ctx, MacHUDSnapshot *snap);

void machud_smc_init(MacHUDTelemetryContext *ctx);
void machud_smc_destroy(MacHUDTelemetryContext *ctx);
void machud_smc_sample_temp(MacHUDTelemetryContext *ctx, MacHUDSnapshot *snap);
void machud_smc_sample_fan(MacHUDTelemetryContext *ctx, MacHUDSnapshot *snap);
void machud_smc_sample_power(MacHUDTelemetryContext *ctx, MacHUDSnapshot *snap);

#endif
