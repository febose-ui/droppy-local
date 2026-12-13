// macOS per-process counters; no root or changes to the sampled process.
#include <libproc.h>
#include <sys/resource.h>
#include <time.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
static double seconds(void) {
    struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec + t.tv_nsec / 1e9;
}
int main(int argc, char **argv) {
    if (argc != 3) { fprintf(stderr, "usage: idle-sample PID SECONDS\n"); return 2; }
    int pid = atoi(argv[1]), duration = atoi(argv[2]);
    struct rusage_info_v4 before, after;
    if (pid <= 0 || duration <= 0 || proc_pid_rusage(pid, RUSAGE_INFO_V4, (rusage_info_t *)&before)) return 1;
    double start = seconds(), last = start;
    puts("elapsed_s,cpu_percent,interrupt_wakeups_s,package_idle_wakeups_s,footprint_mib,resident_mib,billed_energy_counter_delta"); fflush(stdout);
    while (seconds() - start < duration) {
        sleep(5);
        if (proc_pid_rusage(pid, RUSAGE_INFO_V4, (rusage_info_t *)&after)) return 1;
        double now = seconds(), dt = now-last;
        printf("%.3f,%.5f,%.5f,%.5f,%.3f,%.3f,%llu\n", now-start,
            ((after.ri_user_time-before.ri_user_time)+(after.ri_system_time-before.ri_system_time))/1e9/dt*100,
            (after.ri_interrupt_wkups-before.ri_interrupt_wkups)/dt,
            (after.ri_pkg_idle_wkups-before.ri_pkg_idle_wkups)/dt,
            after.ri_phys_footprint/1048576.0, after.ri_resident_size/1048576.0,
            after.ri_billed_energy-before.ri_billed_energy);
        fflush(stdout); before=after; last=now;
    }
    return 0;
}
