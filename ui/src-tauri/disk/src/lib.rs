// What a save needs of the system and Tauri's file plugin doesn't have (D2 as
// amended on 2026-12-24): the disk itself made to take a file, and a new file
// made on Windows what the one it replaces is to everyone else. Which comes
// when, and what a refusal means, is ui/src/lib/save.ts's.
use std::fs::{File, OpenOptions};
use std::io;
use std::path::Path;

/// Has the disk itself take the file and its name, which until then may be in
/// the system's memory alone and lost with the power.
pub fn flush(path: &Path) -> io::Result<()> {
    // Windows flushes only a file open for writing.
    done(OpenOptions::new().write(true).open(path)?.sync_all())?;
    // Elsewhere a name is its folder's, unless that can't be opened. Windows
    // keeps its names in a journal, written up to the file's last change.
    if cfg!(not(windows))
        && let Some(Ok(folder)) = path.parent().map(File::open)
    {
        done(folder.sync_all())?;
    }
    Ok(())
}

/// A flush's result, where one that doesn't exist there, as on some network
/// folders, isn't one that failed.
fn done(r: io::Result<()>) -> io::Result<()> {
    match r {
        Err(e)
            if matches!(
                e.kind(),
                io::ErrorKind::Unsupported | io::ErrorKind::InvalidInput
            ) =>
        {
            Ok(())
        }
        // Windows' ERROR_INVALID_FUNCTION, which Rust has no kind for.
        Err(e) if cfg!(windows) && e.raw_os_error() == Some(1) => Ok(()),
        r => r,
    }
}

/// Gives the file `new` the Windows permissions of `old`, whose place it's to
/// take, and refuses where it still wouldn't be what `old` is: another's own,
/// encrypted or compressed, or under a second name. Elsewhere save.ts compares
/// them by what the plugin tells it.
#[cfg(windows)]
pub fn liken(new: &Path, old: &Path) -> io::Result<()> {
    use windows::*;
    let (n, o) = (info(new)?, info(old)?);
    let kept =
        |i: &Info| i.dwFileAttributes & (FILE_ATTRIBUTE_ENCRYPTED | FILE_ATTRIBUTE_COMPRESSED);
    if o.nNumberOfLinks > 1 || kept(&n) != kept(&o) {
        return Err(io::Error::other("the file is more than its bytes"));
    }
    let rights = security(old)?;
    if security(new)? != rights {
        permit(new, &rights)?;
        // Seen, not taken as done: its owner, for one, isn't ours to give.
        if security(new)? != rights {
            return Err(io::Error::other(
                "the file's permissions can't be given to another",
            ));
        }
    }
    Ok(())
}

#[cfg(not(windows))]
pub fn liken(_new: &Path, _old: &Path) -> io::Result<()> {
    Ok(())
}

#[cfg(windows)]
mod windows {
    use super::*;
    use std::os::windows::{ffi::OsStrExt, io::AsRawHandle};
    use std::ptr::null_mut;
    use windows_sys::Win32::Security::*;
    use windows_sys::Win32::Storage::FileSystem::GetFileInformationByHandle;
    pub use windows_sys::Win32::Storage::FileSystem::{
        BY_HANDLE_FILE_INFORMATION as Info, FILE_ATTRIBUTE_COMPRESSED, FILE_ATTRIBUTE_ENCRYPTED,
    };

    fn wide(p: &Path) -> Vec<u16> {
        p.as_os_str().encode_wide().chain([0]).collect()
    }

    fn check(ok: i32) -> io::Result<()> {
        if ok == 0 {
            Err(io::Error::last_os_error())
        } else {
            Ok(())
        }
    }

    pub fn info(p: &Path) -> io::Result<Info> {
        let file = File::open(p)?;
        let mut i = Info::default();
        // SAFETY: the handle is open until `file` goes, and `i` is what's written.
        check(unsafe { GetFileInformationByHandle(file.as_raw_handle(), &mut i) })?;
        Ok(i)
    }

    /// Its owner, group and access list, as one block of bytes.
    pub fn security(p: &Path) -> io::Result<Vec<u8>> {
        let what =
            OWNER_SECURITY_INFORMATION | GROUP_SECURITY_INFORMATION | DACL_SECURITY_INFORMATION;
        let (p, mut size) = (wide(p), 0);
        // SAFETY: the path ends in a 0. Asked with no room, it says how much it
        // needs; asked again, it writes within the room given.
        unsafe {
            GetFileSecurityW(p.as_ptr(), what, null_mut(), 0, &mut size);
            let mut s = vec![0; size as usize];
            check(GetFileSecurityW(
                p.as_ptr(),
                what,
                s.as_mut_ptr().cast(),
                size,
                &mut size,
            ))?;
            Ok(s)
        }
    }

    /// The access list of `rights` given to the file, as it is.
    pub fn permit(p: &Path, rights: &[u8]) -> io::Result<()> {
        let (p, mut s) = (wide(p), rights.to_vec());
        let (mut control, mut revision) = (0, 0);
        // SAFETY: `s` is a whole descriptor, `security`'s, and the path ends in a 0.
        unsafe {
            check(GetSecurityDescriptorControl(
                s.as_mut_ptr().cast(),
                &mut control,
                &mut revision,
            ))?;
            // That it follows its folder's list is kept only if asked for.
            if control & SE_DACL_AUTO_INHERITED != 0 {
                let ask = SE_DACL_AUTO_INHERIT_REQ | SE_DACL_AUTO_INHERITED;
                check(SetSecurityDescriptorControl(
                    s.as_mut_ptr().cast(),
                    ask,
                    ask,
                ))?;
            }
            check(SetFileSecurityW(
                p.as_ptr(),
                DACL_SECURITY_INFORMATION,
                s.as_mut_ptr().cast(),
            ))
        }
    }
}
