//! Windows exports share one process per player profile, including during loading.
//! A kernel object disappears on exit, even if the game crashes.

use std::collections::hash_map::DefaultHasher;
use std::hash::{Hash, Hasher};
use std::os::windows::io::{FromRawHandle, OwnedHandle, RawHandle};
use std::path::Path;
use std::sync::OnceLock;

#[link(name = "kernel32")]
unsafe extern "system" {
    fn CreateMutexW(attributes: *const std::ffi::c_void, owner: i32, name: *const u16) -> RawHandle;
    fn GetLastError() -> u32;
}

fn reserve(profile: &Path) -> std::io::Result<Option<OwnedHandle>> {
    const ERROR_ALREADY_EXISTS: u32 = 183;
    let path = profile.canonicalize()?;
    let mut hash = DefaultHasher::new();
    path.to_string_lossy().to_lowercase().hash(&mut hash);
    let name: Vec<u16> = format!("Local\\ReticulatingSplines-{:016x}\0", hash.finish())
        .encode_utf16()
        .collect();
    // SAFETY: name is terminated and valid for the call. Default security
    // attributes prevent inheritance. Check last error before any other API.
    let (raw, status) = unsafe {
        let handle = CreateMutexW(std::ptr::null(), 0, name.as_ptr());
        (handle, GetLastError())
    };
    if raw.is_null() {
        return Err(std::io::Error::from_raw_os_error(status as i32));
    }
    // SAFETY: each successful call returns a new handle that we own.
    let handle = unsafe { OwnedHandle::from_raw_handle(raw) };
    Ok((status != ERROR_ALREADY_EXISTS).then_some(handle))
}

/// Hold the handle until process exit, including while switching scenes.
pub fn claim(profile: &str) -> std::io::Result<bool> {
    static INSTANCE: OnceLock<OwnedHandle> = OnceLock::new();
    if INSTANCE.get().is_some() {
        return Ok(true);
    }
    match reserve(Path::new(profile))? {
        Some(handle) => Ok(INSTANCE.set(handle).is_ok()),
        None => Ok(false),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn exclusive_until_last_handle_closes() {
        let folder = std::env::temp_dir().join(format!("rs-instance-test-{}", std::process::id()));
        let other = folder.join("second");
        std::fs::create_dir_all(&other).unwrap();
        let held = reserve(&folder).unwrap().unwrap();
        assert!(reserve(&other.join("..")).unwrap().is_none());
        assert!(reserve(&other).unwrap().is_some());
        drop(held);
        assert!(reserve(&folder).unwrap().is_some());
        std::fs::remove_dir(&other).unwrap();
        std::fs::remove_dir(&folder).unwrap();
    }
}
