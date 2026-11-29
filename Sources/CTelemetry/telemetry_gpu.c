#include "telemetry_internal.h"
#include <CoreFoundation/CoreFoundation.h>

static int64_t cf_dict_int64(CFDictionaryRef dict, CFStringRef key) {
    if (!dict) return 0;
    CFTypeRef val = CFDictionaryGetValue(dict, key);
    if (!val || CFGetTypeID(val) != CFNumberGetTypeID()) return 0;
    int64_t out = 0;
    CFNumberGetValue((CFNumberRef)val, kCFNumberSInt64Type, &out);
    return out;
}

void machud_gpu_init(MacHUDTelemetryContext *ctx) {
    ctx->gpu_service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOAccelerator"));
    if (!ctx->gpu_service) return;

    CFTypeRef coresRef = IORegistryEntryCreateCFProperty(ctx->gpu_service, CFSTR("gpu-core-count"), kCFAllocatorDefault, 0);
    if (coresRef) {
        if (CFGetTypeID(coresRef) == CFNumberGetTypeID()) {
            int32_t c = 0;
            CFNumberGetValue((CFNumberRef)coresRef, kCFNumberSInt32Type, &c);
            ctx->hw.gpu_cores = c;
        }
        CFRelease(coresRef);
    }
}

void machud_gpu_destroy(MacHUDTelemetryContext *ctx) {
    if (ctx->gpu_service) {
        IOObjectRelease(ctx->gpu_service);
        ctx->gpu_service = 0;
    }
}

void machud_gpu_sample(MacHUDTelemetryContext *ctx, MacHUDSnapshot *snap) {
    if (!ctx->gpu_service) return;
    CFTypeRef perfRef = IORegistryEntryCreateCFProperty(
        ctx->gpu_service,
        CFSTR("PerformanceStatistics"),
        kCFAllocatorDefault,
        0
    );
    if (!perfRef) return;

    if (CFGetTypeID(perfRef) == CFDictionaryGetTypeID()) {
        CFDictionaryRef perf = (CFDictionaryRef)perfRef;
        snap->gpu_util          = (float)cf_dict_int64(perf, CFSTR("Device Utilization %"));
        snap->gpu_renderer_util = (float)cf_dict_int64(perf, CFSTR("Renderer Utilization %"));
        snap->gpu_tiler_util    = (float)cf_dict_int64(perf, CFSTR("Tiler Utilization %"));
        int64_t inUse           = cf_dict_int64(perf, CFSTR("In use system memory"));
        snap->gpu_mem_in_use    = inUse > 0 ? (uint64_t)inUse : 0;
    }
    CFRelease(perfRef);
}
