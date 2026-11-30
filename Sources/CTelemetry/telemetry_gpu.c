#include "telemetry_internal.h"
#include <CoreFoundation/CoreFoundation.h>
#include <dlfcn.h>
#include <time.h>

typedef CFDictionaryRef (*fn_IOReportCopyChannelsInGroup)(
    CFStringRef group, CFStringRef subgroup, uint64_t a, uint64_t b, uint64_t c);
typedef void (*fn_IOReportMergeChannels)(
    CFMutableDictionaryRef a, CFDictionaryRef b, CFTypeRef unused);
typedef CFTypeRef (*fn_IOReportCreateSubscription)(
    void *a, CFMutableDictionaryRef desiredChannels,
    CFMutableDictionaryRef *subbedChannels, uint64_t channel_id, CFTypeRef b);
typedef CFDictionaryRef (*fn_IOReportCreateSamples)(
    CFTypeRef sub, CFMutableDictionaryRef subbedChannels, CFTypeRef a);
typedef CFDictionaryRef (*fn_IOReportCreateSamplesDelta)(
    CFDictionaryRef a, CFDictionaryRef b, CFTypeRef c);
typedef uint8_t (*fn_IOReportChannelGetFormat)(CFDictionaryRef channel);
typedef CFStringRef (*fn_IOReportChannelGetSubGroup)(CFDictionaryRef channel);
typedef CFStringRef (*fn_IOReportChannelGetChannelName)(CFDictionaryRef channel);
typedef int32_t (*fn_IOReportStateGetCount)(CFDictionaryRef channel);
typedef CFStringRef (*fn_IOReportStateGetNameForIndex)(CFDictionaryRef channel, int32_t idx);
typedef int64_t (*fn_IOReportStateGetResidency)(CFDictionaryRef channel, int32_t idx);
typedef int64_t (*fn_IOReportSimpleGetIntegerValue)(CFDictionaryRef channel, int32_t idx);

typedef struct {
    fn_IOReportCopyChannelsInGroup   CopyChannelsInGroup;
    fn_IOReportMergeChannels         MergeChannels;
    fn_IOReportCreateSubscription    CreateSubscription;
    fn_IOReportCreateSamples         CreateSamples;
    fn_IOReportCreateSamplesDelta    CreateSamplesDelta;
    fn_IOReportChannelGetFormat      ChannelGetFormat;
    fn_IOReportChannelGetSubGroup    ChannelGetSubGroup;
    fn_IOReportChannelGetChannelName ChannelGetChannelName;
    fn_IOReportStateGetCount         StateGetCount;
    fn_IOReportStateGetNameForIndex  StateGetNameForIndex;
    fn_IOReportStateGetResidency     StateGetResidency;
    fn_IOReportSimpleGetIntegerValue SimpleGetIntegerValue;
} IOReportAPI;

static IOReportAPI g_ior;

#define MACHUD_IOREPORT_FORMAT_SIMPLE 1
#define MACHUD_IOREPORT_FORMAT_STATE  2
#define MACHUD_GPU_STALE_NS           15000000000ULL

static int64_t cf_dict_int64(CFDictionaryRef dict, CFStringRef key) {
    if (!dict) return 0;
    CFTypeRef val = CFDictionaryGetValue(dict, key);
    if (!val || CFGetTypeID(val) != CFNumberGetTypeID()) return 0;
    int64_t out = 0;
    CFNumberGetValue((CFNumberRef)val, kCFNumberSInt64Type, &out);
    return out;
}

static bool cf_str_eq(CFStringRef s, CFStringRef literal) {
    return s != NULL && CFGetTypeID(s) == CFStringGetTypeID() && CFEqual(s, literal);
}

static CFDictionaryRef ioreport_find_gpu_state_channel(const IOReportAPI *api, CFDictionaryRef sample) {
    if (!sample) return NULL;
    CFTypeRef arrRef = CFDictionaryGetValue(sample, CFSTR("IOReportChannels"));
    if (!arrRef || CFGetTypeID(arrRef) != CFArrayGetTypeID()) return NULL;

    CFArrayRef channels = (CFArrayRef)arrRef;
    CFIndex count = CFArrayGetCount(channels);
    CFDictionaryRef best = NULL;

    for (CFIndex i = 0; i < count; i++) {
        CFTypeRef elem = CFArrayGetValueAtIndex(channels, i);
        if (!elem || CFGetTypeID(elem) != CFDictionaryGetTypeID()) continue;
        CFDictionaryRef ch = (CFDictionaryRef)elem;

        if (api->ChannelGetFormat(ch) != MACHUD_IOREPORT_FORMAT_STATE) continue;
        if (api->StateGetCount(ch) <= 0) continue;

        CFStringRef chName = api->ChannelGetChannelName(ch);
        if (cf_str_eq(chName, CFSTR("GPUPH"))) {
            return ch;
        }
        if (!best) {
            CFStringRef subGroup = api->ChannelGetSubGroup(ch);
            if (cf_str_eq(subGroup, CFSTR("GPU Performance States"))) {
                best = ch;
            }
        }
    }

    return best;
}

static void ioreport_extract_gpu_mem(const IOReportAPI *api, CFDictionaryRef sample, MacHUDSnapshot *snap) {
    if (!sample || !api->SimpleGetIntegerValue) return;
    CFTypeRef arrRef = CFDictionaryGetValue(sample, CFSTR("IOReportChannels"));
    if (!arrRef || CFGetTypeID(arrRef) != CFArrayGetTypeID()) return;

    CFArrayRef channels = (CFArrayRef)arrRef;
    CFIndex count = CFArrayGetCount(channels);

    for (CFIndex i = 0; i < count; i++) {
        CFTypeRef elem = CFArrayGetValueAtIndex(channels, i);
        if (!elem || CFGetTypeID(elem) != CFDictionaryGetTypeID()) continue;
        CFDictionaryRef ch = (CFDictionaryRef)elem;

        if (api->ChannelGetFormat(ch) != MACHUD_IOREPORT_FORMAT_SIMPLE) continue;
        CFStringRef chName = api->ChannelGetChannelName(ch);
        if (cf_str_eq(chName, CFSTR("In use system memory"))) {
            int64_t val = api->SimpleGetIntegerValue(ch, 0);
            if (val > 0) {
                snap->gpu_mem_in_use = (uint64_t)val;
            }
            return;
        }
    }
}

static void ioaccel_sample_fallback(MacHUDTelemetryContext *ctx, MacHUDSnapshot *snap) {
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

static void ioreport_init(MacHUDTelemetryContext *ctx) {
    void *lib = dlopen("/usr/lib/libIOReport.dylib", RTLD_LAZY);
    if (!lib) return;

    IOReportAPI api;
    api.CopyChannelsInGroup   = (fn_IOReportCopyChannelsInGroup)dlsym(lib, "IOReportCopyChannelsInGroup");
    api.MergeChannels         = (fn_IOReportMergeChannels)dlsym(lib, "IOReportMergeChannels");
    api.CreateSubscription    = (fn_IOReportCreateSubscription)dlsym(lib, "IOReportCreateSubscription");
    api.CreateSamples         = (fn_IOReportCreateSamples)dlsym(lib, "IOReportCreateSamples");
    api.CreateSamplesDelta    = (fn_IOReportCreateSamplesDelta)dlsym(lib, "IOReportCreateSamplesDelta");
    api.ChannelGetFormat      = (fn_IOReportChannelGetFormat)dlsym(lib, "IOReportChannelGetFormat");
    api.ChannelGetSubGroup    = (fn_IOReportChannelGetSubGroup)dlsym(lib, "IOReportChannelGetSubGroup");
    api.ChannelGetChannelName = (fn_IOReportChannelGetChannelName)dlsym(lib, "IOReportChannelGetChannelName");
    api.StateGetCount         = (fn_IOReportStateGetCount)dlsym(lib, "IOReportStateGetCount");
    api.StateGetNameForIndex  = (fn_IOReportStateGetNameForIndex)dlsym(lib, "IOReportStateGetNameForIndex");
    api.StateGetResidency     = (fn_IOReportStateGetResidency)dlsym(lib, "IOReportStateGetResidency");
    api.SimpleGetIntegerValue = (fn_IOReportSimpleGetIntegerValue)dlsym(lib, "IOReportSimpleGetIntegerValue");

    if (!api.CopyChannelsInGroup || !api.CreateSubscription || !api.CreateSamples ||
        !api.CreateSamplesDelta || !api.ChannelGetFormat || !api.ChannelGetSubGroup ||
        !api.ChannelGetChannelName || !api.StateGetCount || !api.StateGetNameForIndex ||
        !api.StateGetResidency) {
        dlclose(lib);
        return;
    }

    CFTypeRef sub = NULL;
    CFMutableDictionaryRef subbed = NULL;
    CFDictionaryRef seed = NULL;

    CFDictionaryRef ch = api.CopyChannelsInGroup(
        CFSTR("GPU Stats"), CFSTR("GPU Performance States"), 0, 0, 0);
    if (!ch) goto fail;

    CFMutableDictionaryRef mch = CFDictionaryCreateMutableCopy(kCFAllocatorDefault, 0, ch);
    CFRelease(ch);
    if (!mch) goto fail;

    if (api.MergeChannels && api.SimpleGetIntegerValue) {
        CFDictionaryRef memCh = api.CopyChannelsInGroup(
            CFSTR("Internal Statistics"), NULL, 0, 0, 0);
        if (memCh) {
            api.MergeChannels(mch, memCh, NULL);
            CFRelease(memCh);
        }
    }

    sub = api.CreateSubscription(NULL, mch, &subbed, 0, NULL);
    CFRelease(mch);
    if (!sub || !subbed) goto fail;

    seed = api.CreateSamples(sub, subbed, NULL);
    if (!seed || !ioreport_find_gpu_state_channel(&api, seed)) goto fail;

    g_ior = api;
    ctx->gpu_ioreport_lib = lib;
    ctx->gpu_ioreport_sub = (void *)sub;
    ctx->gpu_ioreport_subbed = (void *)subbed;
    ctx->gpu_ioreport_prev = (void *)seed;
    ctx->gpu_ioreport_prev_ns = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    ctx->gpu_ioreport_ready = true;
    return;

fail:
    if (seed) CFRelease(seed);
    if (subbed) CFRelease(subbed);
    if (sub) CFRelease(sub);
    dlclose(lib);
}

void machud_gpu_init(MacHUDTelemetryContext *ctx) {
    ctx->gpu_service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOAccelerator"));
    if (ctx->gpu_service) {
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

    ioreport_init(ctx);
}

void machud_gpu_destroy(MacHUDTelemetryContext *ctx) {
    if (ctx->gpu_ioreport_prev) {
        CFRelease((CFTypeRef)ctx->gpu_ioreport_prev);
        ctx->gpu_ioreport_prev = NULL;
    }
    if (ctx->gpu_ioreport_subbed) {
        CFRelease((CFTypeRef)ctx->gpu_ioreport_subbed);
        ctx->gpu_ioreport_subbed = NULL;
    }
    if (ctx->gpu_ioreport_sub) {
        CFRelease((CFTypeRef)ctx->gpu_ioreport_sub);
        ctx->gpu_ioreport_sub = NULL;
    }
    if (ctx->gpu_ioreport_lib) {
        dlclose(ctx->gpu_ioreport_lib);
        ctx->gpu_ioreport_lib = NULL;
    }
    ctx->gpu_ioreport_prev_ns = 0;
    ctx->gpu_ioreport_ready = false;

    if (ctx->gpu_service) {
        IOObjectRelease(ctx->gpu_service);
        ctx->gpu_service = 0;
    }
}

void machud_gpu_reset(MacHUDTelemetryContext *ctx) {
    if (!ctx->gpu_ioreport_ready) return;

    if (ctx->gpu_ioreport_prev) {
        CFRelease((CFTypeRef)ctx->gpu_ioreport_prev);
        ctx->gpu_ioreport_prev = NULL;
    }

    CFDictionaryRef fresh = g_ior.CreateSamples(
        (CFTypeRef)ctx->gpu_ioreport_sub,
        (CFMutableDictionaryRef)ctx->gpu_ioreport_subbed,
        NULL
    );
    ctx->gpu_ioreport_prev = (void *)fresh;
    ctx->gpu_ioreport_prev_ns = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
}

void machud_gpu_sample(MacHUDTelemetryContext *ctx, MacHUDSnapshot *snap) {
    if (ctx->gpu_ioreport_ready) {
        CFDictionaryRef cur = g_ior.CreateSamples(
            (CFTypeRef)ctx->gpu_ioreport_sub,
            (CFMutableDictionaryRef)ctx->gpu_ioreport_subbed,
            NULL
        );
        uint64_t now_ns = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);

        if (!cur) {
            ioaccel_sample_fallback(ctx, snap);
            return;
        }

        ioreport_extract_gpu_mem(&g_ior, cur, snap);

        if (!ctx->gpu_ioreport_prev ||
            now_ns < ctx->gpu_ioreport_prev_ns ||
            (now_ns - ctx->gpu_ioreport_prev_ns) > MACHUD_GPU_STALE_NS) {
            if (ctx->gpu_ioreport_prev) {
                CFRelease((CFTypeRef)ctx->gpu_ioreport_prev);
            }
            ctx->gpu_ioreport_prev = (void *)cur;
            ctx->gpu_ioreport_prev_ns = now_ns;
            snap->gpu_util = 0.0f;
            return;
        }

        CFDictionaryRef delta = g_ior.CreateSamplesDelta(
            (CFDictionaryRef)ctx->gpu_ioreport_prev,
            cur,
            NULL
        );
        CFRelease((CFTypeRef)ctx->gpu_ioreport_prev);
        ctx->gpu_ioreport_prev = (void *)cur;
        ctx->gpu_ioreport_prev_ns = now_ns;

        if (delta) {
            CFDictionaryRef best = ioreport_find_gpu_state_channel(&g_ior, delta);
            uint64_t total = 0;
            uint64_t idle = 0;

            if (best) {
                int32_t stateCount = g_ior.StateGetCount(best);
                for (int32_t k = 0; k < stateCount; k++) {
                    int64_t r = g_ior.StateGetResidency(best, k);
                    if (r <= 0) continue;
                    total += (uint64_t)r;
                    CFStringRef stateName = g_ior.StateGetNameForIndex(best, k);
                    if (cf_str_eq(stateName, CFSTR("OFF")) ||
                        cf_str_eq(stateName, CFSTR("IDLE")) ||
                        cf_str_eq(stateName, CFSTR("DOWN"))) {
                        idle += (uint64_t)r;
                    }
                }
            }

            if (total > 0) {
                if (idle > total) idle = total;
                double active = (double)(total - idle) * 100.0 / (double)total;
                if (active < 0.0) active = 0.0;
                if (active > 100.0) active = 100.0;
                snap->gpu_util = (float)active;
            } else {
                snap->gpu_util = 0.0f;
            }

            CFRelease(delta);
        }

        return;
    }

    ioaccel_sample_fallback(ctx, snap);
}
