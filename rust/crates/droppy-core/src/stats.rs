//! `SystemStatsService` — snapshot value types, the history/apply state
//! machine, and the real reads that need no framework beyond libSystem
//! (sysctl, host_statistics(64), getifaddrs, clock_gettime). The IOPS
//! battery read and the power-source run-loop observation stay shell
//! seams (IOKit), matching `customBatteryReader`'s injection point.

/// `BatterySnapshot` — defaults match Swift's init (level 100, plugged).
#[derive(Clone, Debug, PartialEq)]
pub struct BatterySnapshot {
    pub has_battery: bool,
    pub level: i32,
    pub is_charging: bool,
    pub is_plugged_in: bool,
    pub time_remaining_minutes: Option<i32>,
}

impl Default for BatterySnapshot {
    fn default() -> Self {
        Self {
            has_battery: false,
            level: 100,
            is_charging: false,
            is_plugged_in: true,
            time_remaining_minutes: None,
        }
    }
}

impl BatterySnapshot {
    /// `statusDescription` — the pill's battery line.
    pub fn status_description(&self) -> String {
        if self.is_charging {
            if let Some(mins) = self.time_remaining_minutes {
                if mins > 0 {
                    let h = mins / 60;
                    let m = mins % 60;
                    return if h > 0 {
                        format!("Charging · {h}h {m}m to full")
                    } else {
                        format!("Charging · {m}m to full")
                    };
                }
            }
            return "Charging".to_string();
        }
        if self.is_plugged_in {
            return "Power adapter".to_string();
        }
        if let Some(mins) = self.time_remaining_minutes {
            if mins > 0 {
                let h = mins / 60;
                let m = mins % 60;
                return if h > 0 {
                    format!("{h}h {m}m remaining")
                } else {
                    format!("{m}m remaining")
                };
            }
        }
        "On battery".to_string()
    }

    /// `symbolName` — the glyph matched to charge level.
    pub fn symbol_name(&self) -> &'static str {
        if self.is_charging {
            return "battery.100.bolt";
        }
        match self.level {
            ..=12 => "battery.0",
            13..=37 => "battery.25",
            38..=62 => "battery.50",
            63..=87 => "battery.75",
            _ => "battery.100",
        }
    }
}

/// `MemorySnapshot`.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct MemorySnapshot {
    pub used_bytes: u64,
    pub total_bytes: u64,
}

impl MemorySnapshot {
    /// `fraction`.
    pub fn fraction(&self) -> f64 {
        if self.total_bytes == 0 {
            return 0.0;
        }
        self.used_bytes as f64 / self.total_bytes as f64
    }

    /// `formatted` — "%.1f / %.0f GB" in binary gigabytes.
    pub fn formatted(&self) -> String {
        let used_gb = self.used_bytes as f64 / 1_073_741_824.0;
        let total_gb = self.total_bytes as f64 / 1_073_741_824.0;
        format!("{used_gb:.1} / {total_gb:.0} GB")
    }
}

/// `formatRate(_:)` — KB/s under a megabyte, MB/s above.
pub fn format_rate(kbps: f64) -> String {
    if kbps >= 1024.0 {
        format!("{:.1} MB/s", kbps / 1024.0)
    } else {
        format!("{kbps:.0} KB/s")
    }
}

/// `NetworkCounters` — byte totals over physical interfaces that are up.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct NetworkCounters {
    pub received: u64,
    pub sent: u64,
    /// "Wi-Fi" / "Ethernet" / "Offline".
    pub connection: String,
}

/// `readNetworkCounters` — sums `en*` interfaces that are UP + RUNNING,
/// skipping loopback, VPN tunnels and bridges. en0 active ⇒ "Wi-Fi",
/// any other active ⇒ "Ethernet", none ⇒ "Offline".
#[cfg(target_os = "macos")]
pub fn read_network_counters() -> NetworkCounters {
    let mut result = NetworkCounters {
        connection: "Offline".to_string(),
        ..Default::default()
    };
    unsafe {
        let mut head: *mut libc::ifaddrs = std::ptr::null_mut();
        if libc::getifaddrs(&mut head) != 0 || head.is_null() {
            return result;
        }
        let mut active_names: Vec<String> = Vec::new();
        let mut cursor = head;
        while !cursor.is_null() {
            let entry = &*cursor;
            cursor = entry.ifa_next;
            let addr = entry.ifa_addr;
            if addr.is_null() || (*addr).sa_family != libc::AF_LINK as u8 {
                continue;
            }
            let data = entry.ifa_data as *const libc::if_data64;
            if data.is_null() {
                continue;
            }
            let name = std::ffi::CStr::from_ptr(entry.ifa_name).to_string_lossy();
            let flags = entry.ifa_flags as i32;
            if !name.starts_with("en")
                || flags & libc::IFF_UP == 0
                || flags & libc::IFF_RUNNING == 0
            {
                continue;
            }
            result.received = result.received.wrapping_add((*data).ifi_ibytes);
            result.sent = result.sent.wrapping_add((*data).ifi_obytes);
            if (*data).ifi_ibytes > 0 || (*data).ifi_obytes > 0 {
                active_names.push(name.into_owned());
            }
        }
        libc::freeifaddrs(head);
        // en0 is the built-in Wi-Fi on every Mac laptop and Apple silicon
        // desktop.
        if active_names.iter().any(|n| n == "en0") {
            result.connection = "Wi-Fi".to_string();
        } else if !active_names.is_empty() {
            result.connection = "Ethernet".to_string();
        }
    }
    result
}

/// One `host_cpu_load_info` snapshot, reduced to the four tick counters.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct HostCpuLoad {
    pub user: u32,
    pub system: u32,
    pub idle: u32,
    pub nice: u32,
}

/// `readRealCPU`'s delta math — the tick counters are 32-bit and wrap
/// after a few weeks of uptime; wrapping subtraction keeps the delta
/// right instead of trapping. First call (no previous) returns 0.
pub fn cpu_usage(previous: &mut Option<HostCpuLoad>, current: HostCpuLoad) -> f64 {
    let Some(prev) = previous.take() else {
        *previous = Some(current);
        return 0.0;
    };
    *previous = Some(current);
    let user = current.user.wrapping_sub(prev.user) as f64;
    let system = current.system.wrapping_sub(prev.system) as f64;
    let idle = current.idle.wrapping_sub(prev.idle) as f64;
    let nice = current.nice.wrapping_sub(prev.nice) as f64;
    let total = user + system + idle + nice;
    if total <= 0.0 {
        return 0.0;
    }
    (user + system + nice) / total
}

// `mach_host_self` is declared directly because libc's binding is
// deprecated in favor of a crate we don't otherwise need. The symbol is
// a stable libSystem export returning this task's host port.
#[cfg(target_os = "macos")]
unsafe extern "C" {
    fn mach_host_self() -> libc::mach_port_t;
}

/// `readRealCPU`'s host_statistics call, reduced to `HostCpuLoad`.
/// Returns None on a Mach error (the caller keeps its previous baseline).
#[cfg(target_os = "macos")]
pub fn read_cpu_load() -> Option<HostCpuLoad> {
    unsafe {
        let mut info: libc::host_cpu_load_info = std::mem::zeroed();
        let mut count = (std::mem::size_of::<libc::host_cpu_load_info>()
            / std::mem::size_of::<libc::integer_t>())
            as libc::mach_msg_type_number_t;
        let kr = libc::host_statistics(
            mach_host_self(),
            libc::HOST_CPU_LOAD_INFO,
            (&mut info as *mut libc::host_cpu_load_info).cast::<libc::integer_t>(),
            &mut count,
        );
        if kr != libc::KERN_SUCCESS as libc::kern_return_t {
            return None;
        }
        Some(HostCpuLoad {
            user: info.cpu_ticks[0] as u32,
            system: info.cpu_ticks[1] as u32,
            idle: info.cpu_ticks[2] as u32,
            nice: info.cpu_ticks[3] as u32,
        })
    }
}

/// `readRealMemory` — active + wired + compressed pages over physical
/// memory. Returns None on a Mach error (Swift falls back to a zero-used
/// snapshot; the service layer picks which).
#[cfg(target_os = "macos")]
pub fn read_memory() -> Option<MemorySnapshot> {
    unsafe {
        let host = mach_host_self();
        let page_size = libc::sysconf(libc::_SC_PAGESIZE) as u64;
        let mut stats: libc::vm_statistics64 = std::mem::zeroed();
        let mut count = (std::mem::size_of::<libc::vm_statistics64_data_t>()
            / std::mem::size_of::<libc::integer_t>())
            as libc::mach_msg_type_number_t;
        let kr = libc::host_statistics64(
            host,
            libc::HOST_VM_INFO64,
            (&mut stats as *mut libc::vm_statistics64).cast::<libc::integer_t>(),
            &mut count,
        );
        let total = physical_memory();
        if kr != libc::KERN_SUCCESS as libc::kern_return_t {
            return Some(MemorySnapshot {
                used_bytes: 0,
                total_bytes: total,
            });
        }
        let used = (u64::from(stats.active_count)
            + u64::from(stats.wire_count)
            + u64::from(stats.compressor_page_count))
            * page_size;
        Some(MemorySnapshot {
            used_bytes: used,
            total_bytes: total,
        })
    }
}

/// `ProcessInfo.physicalMemory` — `hw.memsize` via sysctl.
#[cfg(target_os = "macos")]
pub fn physical_memory() -> u64 {
    unsafe {
        let name = b"hw.memsize\0";
        let mut value: u64 = 0;
        let mut size = std::mem::size_of::<u64>();
        if libc::sysctlbyname(
            name.as_ptr().cast(),
            (&mut value as *mut u64).cast(),
            &mut size,
            std::ptr::null_mut(),
            0,
        ) != 0
        {
            return 0;
        }
        value
    }
}

/// `readChipName` — `machdep.cpu.brand_string`, "(R)"/"(TM)" stripped,
/// cut at " CPU". Empty/unreadable ⇒ "Mac".
#[cfg(target_os = "macos")]
pub fn read_chip_name() -> String {
    unsafe {
        let name = b"machdep.cpu.brand_string\0";
        let mut size = 0usize;
        if libc::sysctlbyname(
            name.as_ptr().cast(),
            std::ptr::null_mut(),
            &mut size,
            std::ptr::null_mut(),
            0,
        ) != 0
            || size == 0
        {
            return "Mac".to_string();
        }
        let mut buffer = vec![0i8; size];
        if libc::sysctlbyname(
            name.as_ptr().cast(),
            buffer.as_mut_ptr().cast(),
            &mut size,
            std::ptr::null_mut(),
            0,
        ) != 0
        {
            return "Mac".to_string();
        }
        let raw = std::ffi::CStr::from_ptr(buffer.as_ptr()).to_string_lossy();
        let cleaned = raw
            .replace("(R)", "")
            .replace("(TM)", "")
            .split(" CPU")
            .next()
            .unwrap_or("")
            .to_string();
        if cleaned.is_empty() {
            "Mac".to_string()
        } else {
            cleaned
        }
    }
}

/// `monotonicTime` — `ContinuousClock` includes time asleep, which
/// Darwin's `CLOCK_MONOTONIC_RAW` matches (a plain `Instant` pauses).
#[cfg(target_os = "macos")]
pub fn monotonic_time() -> f64 {
    unsafe {
        let mut ts: libc::timespec = std::mem::zeroed();
        if libc::clock_gettime(libc::CLOCK_MONOTONIC_RAW, &mut ts) != 0 {
            return 0.0;
        }
        ts.tv_sec as f64 + ts.tv_nsec as f64 / 1e9
    }
}

/// `historyLength` / `pollInterval` / `idlePollInterval`.
pub const HISTORY_LENGTH: usize = 30;
pub const POLL_INTERVAL: f64 = 2.0;
pub const IDLE_POLL_INTERVAL: f64 = 60.0;

/// `DiskSampler` — the disk-capacity read's 30-second cache inside
/// `SamplerState`. `reader` returns (free GB, total GB).
pub struct DiskSampler {
    last_read: f64,
    cached: Option<(Option<f64>, Option<f64>)>,
}

impl Default for DiskSampler {
    fn default() -> Self {
        Self {
            last_read: f64::NEG_INFINITY,
            cached: None,
        }
    }
}

impl DiskSampler {
    pub fn new() -> Self {
        Self::default()
    }

    /// `SamplerState.sample`'s disk branch — re-reads only when more than
    /// 30 s passed; a stale cache persists otherwise.
    pub fn sample(
        &mut self,
        now: f64,
        read: impl FnOnce() -> Option<(Option<f64>, Option<f64>)>,
    ) -> Option<(Option<f64>, Option<f64>)> {
        if now - self.last_read > 30.0 {
            self.last_read = now;
            self.cached = read();
        }
        self.cached
    }
}

/// `SystemStatsService.Sample` — one reading of the machine.
#[derive(Clone, Debug, Default)]
pub struct Sample {
    pub battery: BatterySnapshot,
    pub memory: MemorySnapshot,
    pub cpu: f64,
    pub counters: NetworkCounters,
    pub disk: Option<(Option<f64>, Option<f64>)>,
    pub sequence: u64,
    pub monotonic_time: f64,
}

/// `applyBattery`'s outcome.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum BatteryApply {
    /// The plugged edge fired (was unplugged, now plugged): the charging
    /// HUD is wanted — subject to the `batteryStatus` settings gate.
    PluggedInEdge,
    Unchanged,
}

/// `SystemStatsService`'s published state and `apply`/`applyBattery`
/// sequencing. Generation equality is the caller's check; `lastApplied`
/// enforces the sequence guard.
#[derive(Default)]
pub struct StatsCore {
    pub battery: BatterySnapshot,
    pub cpu_usage_fraction: f64,
    pub memory: MemorySnapshot,
    pub cpu_history: Vec<f64>,
    pub memory_history: Vec<f64>,
    pub network_download_history: Vec<f64>,
    pub network_upload_history: Vec<f64>,
    pub current_download_kbps: f64,
    pub current_upload_kbps: f64,
    pub disk_free_gb: f64,
    pub disk_total_gb: f64,
    pub network_name: String,
    last_was_plugged_in: Option<bool>,
    previous_network: Option<(u64, u64, f64)>,
    last_applied_sequence: u64,
}

impl StatsCore {
    pub fn new() -> Self {
        Self {
            network_name: "Offline".to_string(),
            ..Self::default()
        }
    }

    /// `applyBattery(_:)` — updates the snapshot and reports a
    /// plugged-in edge once (first read only seeds `lastWasPluggedIn`,
    /// it never fires the HUD).
    pub fn apply_battery(&mut self, next: BatterySnapshot) -> BatteryApply {
        let prev_plugged = self.last_was_plugged_in;
        self.last_was_plugged_in = Some(next.is_plugged_in);
        let edge = prev_plugged == Some(false) && next.is_plugged_in;
        if self.battery != next {
            self.battery = next;
        }
        if edge {
            BatteryApply::PluggedInEdge
        } else {
            BatteryApply::Unchanged
        }
    }

    /// `triggerChargingHUD` — gated on `settings.interface.batteryStatus`
    /// (the shell reads the pref and owns the 3 s work item).
    pub fn charging_hud_allowed(battery_status_pref: bool) -> bool {
        battery_status_pref
    }

    /// `islandOpenChanged` — interval switch; opening also refreshes when
    /// a ticker is live. Returns (interval, should_refresh).
    pub fn island_open_changed(open: bool, ticker_active: bool) -> (f64, bool) {
        let interval = if open {
            POLL_INTERVAL
        } else {
            IDLE_POLL_INTERVAL
        };
        (interval, open && ticker_active)
    }

    /// `start`'s interval pick — closed island idles at 60 s.
    pub fn start_interval(island_closed: bool) -> f64 {
        if island_closed {
            IDLE_POLL_INTERVAL
        } else {
            POLL_INTERVAL
        }
    }

    /// `append(_:to:)` — the 30-sample cap.
    fn append(history: &mut Vec<f64>, value: f64) {
        history.push(value);
        if history.len() > HISTORY_LENGTH {
            let excess = history.len() - HISTORY_LENGTH;
            history.drain(..excess);
        }
    }

    /// `apply(_:generation:)` — the sequence guard plus the field
    /// update. `sample.sequence` must exceed the last applied one;
    /// generation is checked by the caller (it never reaches here stale
    /// in the test seam either — this keeps the same drop semantics).
    /// Returns false when the sample was stale.
    pub fn apply(&mut self, sample: &Sample) -> bool {
        if sample.sequence <= self.last_applied_sequence {
            return false;
        }
        self.last_applied_sequence = sample.sequence;
        self.apply_battery(sample.battery.clone());
        if self.memory != sample.memory {
            self.memory = sample.memory.clone();
        }
        self.cpu_usage_fraction = sample.cpu.clamp(0.0, 1.0);
        Self::append(&mut self.cpu_history, self.cpu_usage_fraction);
        Self::append(&mut self.memory_history, self.memory.fraction());

        let counters = &sample.counters;
        if let Some((prev_rx, prev_tx, prev_at)) = self.previous_network {
            let elapsed = (sample.monotonic_time - prev_at).max(0.001);
            // Counters reset when an interface goes down; treat that as
            // no traffic.
            let down = counters.received.saturating_sub(prev_rx) as f64;
            let up = counters.sent.saturating_sub(prev_tx) as f64;
            self.current_download_kbps = down / 1024.0 / elapsed;
            self.current_upload_kbps = up / 1024.0 / elapsed;
            Self::append(
                &mut self.network_download_history,
                self.current_download_kbps,
            );
            Self::append(&mut self.network_upload_history, self.current_upload_kbps);
        }
        self.previous_network = Some((counters.received, counters.sent, sample.monotonic_time));
        if self.network_name != counters.connection {
            self.network_name = counters.connection.clone();
        }
        if let Some((free, total)) = sample.disk {
            if let Some(free) = free {
                self.disk_free_gb = free;
            }
            if let Some(total) = total {
                self.disk_total_gb = total;
            }
        }
        true
    }
}
