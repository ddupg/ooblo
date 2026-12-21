#include <errno.h>
#include <libproc.h>
#include <mach/mach_time.h>

struct sample {
    uint64_t footprint_bytes;
    uint64_t cpu_ns;
    uint64_t interrupt_wakeups;
    uint64_t package_idle_wakeups;
};

int sample_process(int pid, struct sample *sample) {
    struct rusage_info_v0 usage;
    if (proc_pid_rusage(pid, RUSAGE_INFO_V0, (rusage_info_t *)&usage) != 0) {
        return errno;
    }

    mach_timebase_info_data_t timebase;
    if (mach_timebase_info(&timebase) != KERN_SUCCESS) {
        return EIO;
    }
    // The rusage CPU counters are cumulative Mach ticks.
    uint64_t cpu_ticks = usage.ri_user_time + usage.ri_system_time;
    uint64_t cpu_ns = (uint64_t)((__uint128_t)cpu_ticks * timebase.numer / timebase.denom);

    *sample = (struct sample){
        .footprint_bytes = usage.ri_phys_footprint,
        .cpu_ns = cpu_ns,
        .interrupt_wakeups = usage.ri_interrupt_wkups,
        .package_idle_wakeups = usage.ri_pkg_idle_wkups,
    };
    return 0;
}
