//! `mo status --json` → `Status` (contracts/v1.md §5.1). Un solo mapeo para los dos SO: lo que
//! solo da uno (`peripherals`, `top_apps`, `restart_reason`, `bluetooth`, `refresh_rate`,
//! frecuencias) queda en `None` si la clave no viene.

use crate::contract::*;
use crate::error::Error;
use serde::Deserialize;

#[derive(Deserialize)]
struct Raw {
    host: String,
    platform: Option<String>,
    collected_at: Option<String>,
    uptime_seconds: u64,
    procs: Option<u64>,
    hardware: Option<RawHardware>,
    health_score: Option<u8>,
    health_score_msg: Option<String>,
    cpu: RawCpu,
    gpu: Option<Vec<RawGpu>>,
    memory: RawMemory,
    disks: Option<Vec<RawDisk>>,
    thermal: Option<RawThermal>,
    batteries: Option<Vec<RawBattery>>,
    top_processes: Option<Vec<RawProcess>>,
    peripherals: Option<Vec<RawPeripheral>>,
    top_apps: Option<Vec<RawTopApp>>,
    restart_reason: Option<String>,
    bluetooth: Option<Vec<RawBluetooth>>,
}

#[derive(Deserialize)]
struct RawHardware {
    model: Option<String>,
    cpu_model: Option<String>,
    total_ram: Option<String>,
    disk_size: Option<String>,
    os_version: Option<String>,
    refresh_rate: Option<String>,
}

#[derive(Deserialize)]
struct RawCpu {
    usage: f64,
    logical_cpu: u32,
    core_count: Option<u32>,
    load1: Option<f64>,
    load5: Option<f64>,
    load15: Option<f64>,
    freq_avg_mhz: Option<f64>,
    freq_max_mhz: Option<f64>,
}

#[derive(Deserialize)]
struct RawGpu {
    name: String,
    usage: Option<f64>,
    core_count: Option<u32>,
    note: Option<String>,
}

#[derive(Deserialize)]
struct RawMemory {
    total: u64,
    used: u64,
    available: Option<u64>,
    swap_total: Option<u64>,
    swap_used: Option<u64>,
    pressure: Option<String>,
}

#[derive(Deserialize)]
struct RawDisk {
    mount: String,
    device: Option<String>,
    total: u64,
    used: u64,
    fstype: Option<String>,
    external: Option<bool>,
}

#[derive(Deserialize)]
struct RawThermal {
    cpu_temp: Option<f64>,
}

#[derive(Deserialize)]
struct RawBattery {
    percent: f64,
    status: Option<String>,
    time_left: Option<String>,
    health: Option<String>,
    cycle_count: Option<u32>,
    capacity: Option<u32>,
}

#[derive(Deserialize)]
struct RawProcess {
    pid: u32,
    name: String,
    cpu: f64,
    memory_bytes: Option<u64>,
}

#[derive(Deserialize)]
struct RawPeripheral {
    name: String,
    percent: Option<f64>,
    level: Option<String>,
    status: Option<String>,
}

#[derive(Deserialize)]
struct RawTopApp {
    name: String,
    id: Option<String>,
    kind: String,
    pid: Option<u32>,
    processes: u32,
    cpu: f64,
    memory_bytes: Option<u64>,
}

#[derive(Deserialize)]
struct RawBluetooth {
    name: String,
    connected: bool,
    battery: Option<String>,
}

/// `""` es «no medido» en Mole (v1.md §0).
fn text(s: Option<String>) -> Option<String> {
    s.filter(|s| !s.is_empty())
}

/// `0` es «no medido» en las frecuencias y la temperatura.
fn measured(v: Option<f64>) -> Option<f64> {
    v.filter(|v| *v != 0.0)
}

fn map_hardware(hw: Option<RawHardware>) -> Hardware {
    match hw {
        Some(h) => Hardware {
            model: text(h.model),
            cpu_model: text(h.cpu_model),
            total_ram: text(h.total_ram),
            disk_size: text(h.disk_size),
            os_version: text(h.os_version),
            refresh_rate: text(h.refresh_rate),
        },
        None => Hardware {
            model: None,
            cpu_model: None,
            total_ram: None,
            disk_size: None,
            os_version: None,
            refresh_rate: None,
        },
    }
}

/// Por debajo de esto la diferencia es ruido entre dos lecturas, no espacio purgable.
const PURGEABLE_MIN: u64 = 100_000_000;

/// Mole da para el disco de arranque el «disponible» de Finder, que suma lo purgable. Se sustituye
/// por lo libre de verdad (`probe`, por punto de montaje) y la diferencia se informa aparte.
pub fn apply_real_free(status: &mut Status, probe: &dyn Fn(&str) -> Option<u64>) {
    for d in &mut status.disks {
        if let Some(real) = probe(&d.mount) {
            d.purgeable_bytes = d
                .free_bytes
                .checked_sub(real)
                .filter(|p| *p >= PURGEABLE_MIN);
            d.free_bytes = real;
        }
    }
}

/// Bytes libres para un usuario normal según el sistema de ficheros (lo mismo que `df`).
pub fn real_free_bytes(mount: &str) -> Option<u64> {
    let path = std::ffi::CString::new(mount).ok()?;
    #[cfg(target_os = "macos")]
    // SAFETY: `path` es una cadena C válida y `s` un `statfs` propio que la llamada rellena.
    unsafe {
        let mut s: libc::statfs = std::mem::zeroed();
        (libc::statfs(path.as_ptr(), &mut s) == 0).then(|| s.f_bavail * u64::from(s.f_bsize))
    }
    #[cfg(not(target_os = "macos"))]
    // SAFETY: igual que arriba con `statvfs`.
    unsafe {
        let mut s: libc::statvfs = std::mem::zeroed();
        #[allow(clippy::unnecessary_cast)]
        (libc::statvfs(path.as_ptr(), &mut s) == 0).then(|| s.f_bavail as u64 * s.f_frsize as u64)
    }
}

pub fn map(stdout: &[u8]) -> Result<Status, Error> {
    let raw: Raw = serde_json::from_slice(stdout).map_err(|e| {
        Error::BackendFailed(format!(
            "la salida de `mo status --json` no cumple el contrato: {e}"
        ))
    })?;
    Ok(Status {
        host: raw.host,
        platform: text(raw.platform),
        collected_at: text(raw.collected_at),
        uptime_seconds: raw.uptime_seconds,
        procs: raw.procs,
        hardware: map_hardware(raw.hardware),
        health_score: raw.health_score,
        health_score_msg: text(raw.health_score_msg),
        cpu: Cpu {
            usage_percent: raw.cpu.usage,
            logical_cpus: raw.cpu.logical_cpu,
            core_count: raw.cpu.core_count,
            load1: raw.cpu.load1,
            load5: raw.cpu.load5,
            load15: raw.cpu.load15,
            freq_avg_mhz: measured(raw.cpu.freq_avg_mhz),
            freq_max_mhz: measured(raw.cpu.freq_max_mhz),
        },
        gpu: raw
            .gpu
            .unwrap_or_default()
            .into_iter()
            .map(|g| Gpu {
                name: g.name,
                usage_percent: g.usage,
                core_count: g.core_count.filter(|c| *c != 0),
                note: text(g.note),
            })
            .collect(),
        memory: Memory {
            total_bytes: raw.memory.total,
            used_bytes: raw.memory.used,
            available_bytes: raw.memory.available,
            swap_total_bytes: raw.memory.swap_total,
            swap_used_bytes: raw.memory.swap_used,
            pressure: text(raw.memory.pressure),
        },
        disks: raw
            .disks
            .unwrap_or_default()
            .into_iter()
            .map(|d| Disk {
                mount: d.mount,
                device: text(d.device),
                total_bytes: d.total,
                free_bytes: d.total.saturating_sub(d.used),
                purgeable_bytes: None,
                fstype: text(d.fstype),
                external: d.external,
            })
            .collect(),
        temperature_c: measured(raw.thermal.and_then(|t| t.cpu_temp)),
        batteries: raw.batteries.map(|bs| {
            bs.into_iter()
                .map(|b| Battery {
                    percent: b.percent,
                    status: text(b.status),
                    time_left: text(b.time_left),
                    health: text(b.health),
                    cycle_count: b.cycle_count,
                    capacity_percent: b.capacity,
                })
                .collect()
        }),
        top_processes: raw
            .top_processes
            .unwrap_or_default()
            .into_iter()
            .map(|p| Process {
                pid: p.pid,
                name: p.name,
                cpu_percent: p.cpu,
                memory_bytes: p.memory_bytes,
            })
            .collect(),
        peripherals: raw.peripherals.map(|ps| {
            ps.into_iter()
                .map(|p| Peripheral {
                    name: p.name,
                    // Mole da -1 cuando el dispositivo solo informa un nivel.
                    percent: p.percent.filter(|v| *v >= 0.0),
                    level: text(p.level),
                    status: text(p.status),
                })
                .collect()
        }),
        top_apps: raw.top_apps.map(|apps| {
            apps.into_iter()
                .map(|a| TopApp {
                    name: a.name,
                    id: text(a.id),
                    kind: a.kind,
                    pid: a.pid,
                    processes: a.processes,
                    cpu_percent: a.cpu,
                    memory_bytes: a.memory_bytes,
                })
                .collect()
        }),
        restart_reason: text(raw.restart_reason),
        bluetooth: raw.bluetooth.map(|bs| {
            bs.into_iter()
                .map(|b| Bluetooth {
                    name: b.name,
                    connected: b.connected,
                    battery: text(b.battery),
                })
                .collect()
        }),
    })
}
