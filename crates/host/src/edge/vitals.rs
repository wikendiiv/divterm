//! Mac の CPU とメモリを、数秒おきに測る。
#![allow(clippy::disallowed_types, unsafe_code)]

use std::mem;
use std::thread;
use std::time::Duration;

use serde_json::json;

use crate::prim::Json;

const PAUSE: Duration = Duration::from_secs(3);
/// 0.1 GiB。
const TENTH: u64 = (1 << 30) / 10;

/// 使った刻みと、全部の刻み。
fn ticks() -> Option<(u64, u64)> {
    // SAFETY: 数だけの構造体で、0 で埋めてよい。
    let mut load: libc::host_cpu_load_info = unsafe { mem::zeroed() };
    let mut count = libc::HOST_CPU_LOAD_INFO_COUNT;
    // SAFETY: load は書き込める大きさで、count がその大きさを言う。
    #[allow(deprecated)]
    let done = unsafe {
        libc::host_statistics(
            libc::mach_host_self(),
            libc::HOST_CPU_LOAD_INFO,
            (&raw mut load).cast(),
            &raw mut count,
        )
    };
    let [user, system, idle, nice] = load.cpu_ticks.map(u64::from);
    (done == libc::KERN_SUCCESS).then_some((user + system + nice, user + system + nice + idle))
}

fn total_memory() -> Option<u64> {
    let mut bytes = 0u64;
    let mut size = mem::size_of::<u64>();
    // SAFETY: bytes は size の大きさで、名前は NUL で終わる。
    let done = unsafe {
        libc::sysctlbyname(
            c"hw.memsize".as_ptr(),
            (&raw mut bytes).cast(),
            &raw mut size,
            std::ptr::null_mut(),
            0,
        )
    };
    (done == 0).then_some(bytes)
}

fn used_memory() -> Option<u64> {
    // SAFETY: 数だけの構造体で、0 で埋めてよい。
    let mut seen: libc::vm_statistics64 = unsafe { mem::zeroed() };
    let mut count = libc::HOST_VM_INFO64_COUNT;
    // SAFETY: seen は書き込める大きさで、count がその大きさを言う。
    #[allow(deprecated)]
    let done = unsafe {
        libc::host_statistics64(
            libc::mach_host_self(),
            libc::HOST_VM_INFO64,
            (&raw mut seen).cast(),
            &raw mut count,
        )
    };
    // SAFETY: 引数がない。
    let page = u64::try_from(unsafe { libc::sysconf(libc::_SC_PAGESIZE) }).ok()?;
    let pages = u64::from(seen.active_count)
        + u64::from(seen.wire_count)
        + u64::from(seen.compressor_page_count);
    (done == libc::KERN_SUCCESS).then_some(pages * page)
}

/// 受け手がいなくなるまで、測って渡す。メモリは 0.1 GiB の数で言う。
pub fn watch(tell: impl Fn(Json) -> bool) {
    let mut before = ticks();
    loop {
        thread::sleep(PAUSE);
        let now = ticks();
        let cpu = before
            .zip(now)
            .and_then(|((busy, all), (busy_now, all_now))| {
                let span = all_now.checked_sub(all).filter(|span| *span > 0)?;
                Some((busy_now.saturating_sub(busy) * 100 / span).min(100))
            });
        before = now;
        let tenths = |bytes: u64| bytes / TENTH;
        let felt = json!({"cpu": cpu, "memUsed": used_memory().map(tenths), "memTotal": total_memory().map(tenths)});
        if !tell(Json::of(&felt)) {
            return;
        }
    }
}
