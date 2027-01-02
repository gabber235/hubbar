//! How busy the machine's graphics processors are, as far as their drivers tell without special
//! rights: every Mac with Apple silicon, and AMD cards on Linux.

use serde::{Deserialize, Serialize};

/// One graphics processor at one moment.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct GpuUsage {
    /// What it is called, such as "Apple M1 Max" or, when only its slot is known, "card1".
    pub name: String,
    pub percent: f32,
    /// Its own memory. None when it shares that of the machine.
    #[serde(default)]
    pub memory_used_bytes: Option<u64>,
    #[serde(default)]
    pub memory_total_bytes: Option<u64>,
}

/// The busiest one says whether work waits for graphics. None when no driver told anything.
pub fn busiest(gpus: &[GpuUsage]) -> Option<f32> {
    gpus.iter().map(|gpu| gpu.percent).reduce(f32::max)
}

/// Every graphics processor whose driver tells how busy it is.
pub fn read_gpus() -> Vec<GpuUsage> {
    #[cfg(target_os = "macos")]
    return macos::read();
    #[cfg(target_os = "linux")]
    return linux::read(std::path::Path::new("/sys/class/drm"));
    #[cfg(not(any(target_os = "macos", target_os = "linux")))]
    return Vec::new();
}

#[cfg(target_os = "macos")]
mod macos {
    use super::GpuUsage;
    use objc2_core_foundation::{CFDictionary, CFNumber, CFRetained, CFString, CFType};
    use objc2_io_kit::{
        kIOMainPortDefault, IOIteratorNext, IOObjectRelease, IORegistryEntryCreateCFProperty,
        IOServiceGetMatchingServices, IOServiceMatching,
    };

    /// A handle of IOKit, given back when it is dropped.
    struct Handle(u32);

    impl Handle {
        fn new(handle: u32) -> Option<Self> {
            (handle != 0).then_some(Self(handle))
        }

        fn property(&self, key: &'static str) -> Option<CFRetained<CFType>> {
            let key = CFString::from_static_str(key);
            // SAFETY: the handle is live until it is dropped, and no allocator means the usual one.
            unsafe { IORegistryEntryCreateCFProperty(self.0, Some(&key), None, 0) }
        }
    }

    impl Drop for Handle {
        fn drop(&mut self) {
            IOObjectRelease(self.0);
        }
    }

    pub fn read() -> Vec<GpuUsage> {
        let mut found = 0;
        // SAFETY: the name ends in a zero, and `found` outlives the call that fills it.
        let result = unsafe {
            let wanted = IOServiceMatching(c"IOAccelerator".as_ptr())
                .map(|wanted| CFRetained::cast_unchecked::<CFDictionary>(wanted));
            IOServiceGetMatchingServices(kIOMainPortDefault, wanted, &mut found)
        };
        let Some(found) = (result == 0).then(|| Handle::new(found)).flatten() else {
            return Vec::new();
        };
        std::iter::from_fn(|| Handle::new(IOIteratorNext(found.0)))
            .filter_map(|gpu| usage(&gpu))
            .collect()
    }

    fn usage(gpu: &Handle) -> Option<GpuUsage> {
        let told = gpu
            .property("PerformanceStatistics")?
            .downcast::<CFDictionary>()
            .ok()?;
        // SAFETY: the registry only has text as keys, and every value is some kind of CFType.
        let told = unsafe { CFRetained::cast_unchecked::<CFDictionary<CFString, CFType>>(told) };
        let percent = told
            .get(&CFString::from_static_str("Device Utilization %"))?
            .downcast::<CFNumber>()
            .ok()?
            .as_f32()?;
        let name = gpu
            .property("model")
            .and_then(|name| name.downcast::<CFString>().ok());
        Some(GpuUsage {
            name: name.map_or_else(|| "GPU".to_string(), |name| name.to_string()),
            percent: percent.clamp(0.0, 100.0),
            memory_used_bytes: None,
            memory_total_bytes: None,
        })
    }
}

/// Also built for tests elsewhere, since it only reads files.
#[cfg(any(target_os = "linux", test))]
mod linux {
    use super::GpuUsage;
    use std::fs;
    use std::path::Path;
    use std::str::FromStr;

    fn told<T: FromStr>(file: &Path) -> Option<T> {
        fs::read_to_string(file).ok()?.trim().parse().ok()
    }

    /// `cards` has one folder for each card, and one for each of its outputs, such as `card1-DP-1`.
    pub fn read(cards: &Path) -> Vec<GpuUsage> {
        let Ok(entries) = fs::read_dir(cards) else {
            return Vec::new();
        };
        let mut found: Vec<GpuUsage> = entries
            .flatten()
            .filter_map(|entry| {
                let slot = entry.file_name().into_string().ok()?;
                slot.strip_prefix("card")?.parse::<u32>().ok()?;
                let device = entry.path().join("device");
                let percent: f32 = told(&device.join("gpu_busy_percent"))?;
                Some(GpuUsage {
                    name: told::<String>(&device.join("product_name"))
                        .filter(|name| !name.is_empty())
                        .unwrap_or(slot),
                    percent: percent.clamp(0.0, 100.0),
                    memory_used_bytes: told(&device.join("mem_info_vram_used")),
                    memory_total_bytes: told(&device.join("mem_info_vram_total")),
                })
            })
            .collect();
        found.sort_by(|a, b| a.name.cmp(&b.name));
        found
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;
    use std::path::Path;

    fn gpu(name: &str, percent: f32, memory: Option<(u64, u64)>) -> GpuUsage {
        GpuUsage {
            name: name.to_string(),
            percent,
            memory_used_bytes: memory.map(|(used, _)| used),
            memory_total_bytes: memory.map(|(_, total)| total),
        }
    }

    #[test]
    fn reads_the_cards_of_linux_that_tell_how_busy_they_are() {
        let cards = std::env::temp_dir().join(format!("hubbar-node-gpus-{}", std::process::id()));
        let write = |file: &str, text: &str| {
            let file = cards.join(file);
            fs::create_dir_all(file.parent().unwrap()).unwrap();
            fs::write(file, text).unwrap();
        };
        write("card1/device/gpu_busy_percent", "37\n");
        write("card1/device/mem_info_vram_used", "1073741824\n");
        write("card1/device/mem_info_vram_total", "8573157376\n");
        // One whose driver tells nothing is left out, which is not the same as idle.
        write("card0/device/vendor", "0x8086\n");
        // The outputs of a card are not cards.
        write("card1-DP-1/device/gpu_busy_percent", "99\n");
        let found = linux::read(&cards);
        fs::remove_dir_all(&cards).unwrap();
        assert_eq!(found, [gpu("card1", 37.0, Some((1 << 30, 8_573_157_376)))]);
        assert_eq!(linux::read(Path::new("/nowhere")), []);
    }

    #[test]
    fn the_busiest_counts_and_silence_is_not_idle() {
        assert_eq!(busiest(&[]), None);
        assert_eq!(
            busiest(&[gpu("a", 12.0, None), gpu("b", 80.0, None)]),
            Some(80.0)
        );
    }

    /// Virtual machines, such as those of a build server, have no graphics processor that tells.
    #[cfg(target_os = "macos")]
    #[test]
    fn what_this_mac_tells_makes_sense() {
        for gpu in read_gpus() {
            assert!(!gpu.name.is_empty());
            assert!((0.0..=100.0).contains(&gpu.percent));
        }
    }
}
