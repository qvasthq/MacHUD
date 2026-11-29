#include "telemetry_internal.h"
#include <stdlib.h>
#include <string.h>
#include <sys/sysctl.h>
#include <sys/socket.h>
#include <net/if.h>
#include <net/if_dl.h>
#include <net/route.h>

static bool read_net_totals_64(MacHUDTelemetryContext *ctx, uint64_t *out_in, uint64_t *out_out) {
    int mib[6] = { CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0 };
    size_t needed = 0;
    if (sysctl(mib, 6, NULL, &needed, NULL, 0) != 0 || needed == 0) return false;

    if (needed > ctx->net_buf_cap) {
        size_t newCap = needed + 4096;
        uint8_t *nb = (uint8_t *)realloc(ctx->net_buf, newCap);
        if (!nb) return false;
        ctx->net_buf = nb;
        ctx->net_buf_cap = newCap;
    }

    size_t len = ctx->net_buf_cap;
    if (sysctl(mib, 6, ctx->net_buf, &len, NULL, 0) != 0) return false;

    uint64_t sumIn = 0, sumOut = 0;
    uint8_t *ptr = ctx->net_buf;
    uint8_t *end = ctx->net_buf + len;

    while (ptr < end) {
        struct if_msghdr *ifm = (struct if_msghdr *)ptr;
        if (ifm->ifm_msglen == 0) break;

        if (ifm->ifm_type == RTM_IFINFO2) {
            struct if_msghdr2 *ifm2 = (struct if_msghdr2 *)ptr;
            int flags = ifm2->ifm_flags;
            if ((flags & IFF_UP) && (flags & IFF_RUNNING) && !(flags & IFF_LOOPBACK)) {
                struct sockaddr_dl *sdl = (struct sockaddr_dl *)(ifm2 + 1);
                if (sdl->sdl_family == AF_LINK && sdl->sdl_nlen > 0) {
                    // Count primary physical interfaces (en*, pdp_ip*) to avoid double-counting VPN/bridge tunnels
                    const char *name = sdl->sdl_data;
                    size_t nlen = sdl->sdl_nlen;
                    bool isPhysical = (nlen >= 3 && name[0] == 'e' && name[1] == 'n' && name[2] >= '0' && name[2] <= '9')
                                   || (nlen >= 6 && memcmp(name, "pdp_ip", 6) == 0);
                    if (isPhysical) {
                        sumIn  += (uint64_t)ifm2->ifm_data.ifi_ibytes;
                        sumOut += (uint64_t)ifm2->ifm_data.ifi_obytes;
                    }
                }
            }
        }
        ptr += ifm->ifm_msglen;
    }

    *out_in = sumIn;
    *out_out = sumOut;
    return true;
}

void machud_mem_net_init(MacHUDTelemetryContext *ctx) {
    host_page_size(mach_host_self(), &ctx->page_size);
    if (ctx->page_size == 0) ctx->page_size = 16384;

    uint64_t memsize = 0;
    size_t sz = sizeof(memsize);
    if (sysctlbyname("hw.memsize", &memsize, &sz, NULL, 0) == 0) {
        ctx->hw.total_ram_bytes = memsize;
    }

    // Seed baseline network counters
    uint64_t inB = 0, outB = 0;
    if (read_net_totals_64(ctx, &inB, &outB)) {
        ctx->prev_net_in = inB;
        ctx->prev_net_out = outB;
        ctx->prev_net_time = mach_continuous_time();
        ctx->has_prev_net = true;
    }
}

void machud_mem_net_destroy(MacHUDTelemetryContext *ctx) {
    free(ctx->net_buf);
    ctx->net_buf = NULL;
    ctx->net_buf_cap = 0;
}

void machud_net_reset(MacHUDTelemetryContext *ctx) {
    ctx->has_prev_net = false;
}

void machud_mem_sample(MacHUDTelemetryContext *ctx, MacHUDSnapshot *snap) {
    vm_statistics64_data_t vm;
    mach_msg_type_number_t count = HOST_VM_INFO64_COUNT;
    if (host_statistics64(mach_host_self(), HOST_VM_INFO64, (host_info64_t)&vm, &count) == KERN_SUCCESS) {
        uint64_t ps = (uint64_t)ctx->page_size;
        uint64_t internal = (uint64_t)vm.internal_page_count;
        uint64_t purgeable = (uint64_t)vm.purgeable_count;
        uint64_t appPages = internal > purgeable ? (internal - purgeable) : 0;

        snap->mem_app        = appPages * ps;
        snap->mem_wired      = (uint64_t)vm.wire_count * ps;
        snap->mem_compressed = (uint64_t)vm.compressor_page_count * ps;
        snap->mem_cached     = ((uint64_t)vm.external_page_count + purgeable) * ps;
        snap->mem_used       = snap->mem_app + snap->mem_wired + snap->mem_compressed;
        snap->mem_total      = ctx->hw.total_ram_bytes;
    }

    struct xsw_usage swap;
    size_t ssz = sizeof(swap);
    if (sysctlbyname("vm.swapusage", &swap, &ssz, NULL, 0) == 0) {
        snap->swap_used  = swap.xsu_used;
        snap->swap_total = swap.xsu_total;
    }

    int pressure = 1;
    size_t psz = sizeof(pressure);
    if (sysctlbyname("kern.memorystatus_vm_pressure_level", &pressure, &psz, NULL, 0) == 0) {
        snap->mem_pressure_level = pressure;
    }
}

void machud_net_sample(MacHUDTelemetryContext *ctx, MacHUDSnapshot *snap) {
    uint64_t curIn = 0, curOut = 0;
    if (!read_net_totals_64(ctx, &curIn, &curOut)) return;
    uint64_t now = mach_continuous_time();

    if (ctx->has_prev_net && now > ctx->prev_net_time) {
        double dt = (double)(now - ctx->prev_net_time) * (double)ctx->timebase.numer / (double)ctx->timebase.denom / 1e9;
        if (dt > 0.05 && dt < 60.0) {
            uint64_t dIn  = curIn  >= ctx->prev_net_in  ? (curIn  - ctx->prev_net_in)  : 0;
            uint64_t dOut = curOut >= ctx->prev_net_out ? (curOut - ctx->prev_net_out) : 0;
            snap->net_in_bps  = (double)dIn  / dt;
            snap->net_out_bps = (double)dOut / dt;
        }
    }

    ctx->prev_net_in = curIn;
    ctx->prev_net_out = curOut;
    ctx->prev_net_time = now;
    ctx->has_prev_net = true;
}
