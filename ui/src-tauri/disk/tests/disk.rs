// On real files: `cargo test -p reflux-disk`, from ui/src-tauri.
use reflux_disk::flush;
use std::fs;
use std::path::{Path, PathBuf};

/// A folder of the test's own, with an old file `a` and the new one `b`.
fn folder(name: &str) -> (PathBuf, PathBuf, PathBuf) {
    let d = std::env::temp_dir().join(format!("reflux-disk-{name}-{}", std::process::id()));
    fs::create_dir(&d).unwrap();
    let (a, b) = (d.join("a"), d.join("b"));
    fs::write(&a, "old").unwrap();
    fs::write(&b, "new").unwrap();
    (d, a, b)
}

#[test]
fn flushes_a_file_and_says_when_it_could_not() {
    let (d, a, _) = folder("flush");
    flush(&a).unwrap();
    assert!(flush(&d.join("none")).is_err());
    // A place with no such thing as a flush isn't one where it failed.
    flush(Path::new(if cfg!(windows) { "NUL" } else { "/dev/null" })).unwrap();
    fs::remove_dir_all(&d).unwrap();
}

#[cfg(windows)]
mod windows {
    use super::*;
    use reflux_disk::liken;
    use std::process::Command;

    fn run(program: &str, args: &[&str]) {
        // PowerShell 7's modules, which a shell of its leaves here as CI's
        // does, are ones Windows' own PowerShell can't load.
        let o = Command::new(program)
            .args(args)
            .env_remove("PSModulePath")
            .output()
            .unwrap();
        assert!(
            o.status.success(),
            "{program} {args:?}: {}{}",
            String::from_utf8_lossy(&o.stdout),
            String::from_utf8_lossy(&o.stderr)
        );
    }

    /// The file's access list as Windows writes one, its flags too.
    fn list(p: &Path) -> String {
        let out = p.with_extension("acl");
        run(
            "icacls",
            &[p.to_str().unwrap(), "/save", out.to_str().unwrap()],
        );
        let b = fs::read(&out).unwrap();
        fs::remove_file(&out).unwrap();
        let wide: Vec<u16> = b
            .chunks_exact(2)
            .map(|c| u16::from_le_bytes([c[0], c[1]]))
            .collect();
        String::from_utf16(&wide)
            .unwrap()
            .lines()
            .nth(1)
            .unwrap()
            .to_string()
    }

    /// `b` made like `a` and given its name: the list that was `a`'s must stay.
    fn kept(a: &Path, b: &Path) {
        let was = list(a);
        assert_ne!(list(b), was, "nothing to keep");
        liken(b, a).unwrap();
        fs::rename(b, a).unwrap();
        assert_eq!(list(a), was);
        assert_eq!(fs::read_to_string(a).unwrap(), "new");
    }

    #[test]
    fn keeps_a_right_given_to_the_file() {
        let (d, a, b) = folder("granted");
        run("icacls", &[a.to_str().unwrap(), "/grant", "*S-1-1-0:(R)"]);
        kept(&a, &b);
        fs::remove_dir_all(&d).unwrap();
    }

    #[test]
    fn keeps_a_list_cut_off_from_its_folder() {
        let (d, a, b) = folder("cut-off");
        run("icacls", &[a.to_str().unwrap(), "/inheritance:d"]);
        kept(&a, &b);
        fs::remove_dir_all(&d).unwrap();
    }

    #[test]
    fn keeps_a_list_brought_from_another_folder() {
        let (d, a, b) = folder("moved");
        let from = d.join("from");
        fs::create_dir(&from).unwrap();
        run(
            "icacls",
            &[from.to_str().unwrap(), "/grant", "*S-1-1-0:(OI)(CI)(R)"],
        );
        fs::write(from.join("a"), "old").unwrap();
        fs::remove_file(&a).unwrap();
        fs::rename(from.join("a"), &a).unwrap();
        kept(&a, &b);
        fs::remove_dir_all(&d).unwrap();
    }

    #[test]
    fn refuses_what_a_new_file_cannot_be() {
        let (d, a, b) = folder("more");
        liken(&b, &a).unwrap();
        let file = a.to_str().unwrap();
        run("compact", &["/c", file]);
        assert!(liken(&b, &a).is_err(), "compressed");
        run("compact", &["/u", file]);
        liken(&b, &a).unwrap();
        fs::hard_link(&a, d.join("c")).unwrap();
        assert!(liken(&b, &a).is_err(), "a second name");
        fs::remove_file(d.join("c")).unwrap();
        liken(&b, &a).unwrap();
        // Another's: the group stands for the owner, which only an
        // administrator can give away.
        let set = format!(
            "$a = Get-Acl -LiteralPath '{file}'; \
             $a.SetGroup([Security.Principal.SecurityIdentifier]'S-1-5-32-545'); \
             Set-Acl -LiteralPath '{file}' $a; \
             if ((Get-Acl -LiteralPath '{file}').Sddl -notmatch 'G:BU') {{ exit 1 }}"
        );
        run("powershell", &["-NoProfile", "-Command", &set]);
        assert!(liken(&b, &a).is_err(), "another's");
        fs::remove_dir_all(&d).unwrap();
    }
}
