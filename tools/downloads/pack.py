"""pack.py makes reflux's downloads from what build.vsh built (M15 steps 11 and
12): the command line with its data, examples and licences, a .zip for Windows
and a .tar.gz for Linux; and the Python package's wheel, the library, the data
and the licences inside.

    python tools/downloads/pack.py                  # both, into dist/
    python tools/downloads/pack.py command-line     # one of them
    python tools/downloads/pack.py wheel

It packs for the OS it runs on, needs Python 3.11 and binutils' objdump, and uv
for the wheel. It refuses a program that would ask for more than the machines
the downloads are for have, a DLL that isn't Windows' own, or on Linux a library
that isn't glibc's, or a glibc newer than 2.28 (D15). The same files make the
same bytes, whatever the day.
"""

import gzip
import hashlib
import io
import os
import pathlib
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
import tomllib
import zipfile

ROOT = pathlib.Path(__file__).resolve().parents[2]
HERE = pathlib.Path(__file__).resolve().parent
DIST = ROOT / "dist"
WINDOWS = sys.platform == "win32"

# The oldest glibc the Linux downloads run on: the wheel's tag says it, and the
# image they're built in has it (ci.yml's `downloads` job).
GLIBC = (2, 28)
LINUX_LIBRARIES = {"libc.so.6", "libm.so.6", "libpthread.so.0", "libdl.so.2", "librt.so.1",
                   "ld-linux-x86-64.so.2"}
# Windows 10's own: the kernel, and the C runtime by its API sets.
WINDOWS_DLLS = re.compile(r"kernel32\.dll|api-ms-win-crt-[a-z]+-l1-1-0\.dll")

# Every file is dated so, for the archives to be the same bytes from the same
# files. A zip can't say a time before 1980.
DATE = (1980, 1, 1, 0, 0, 0)

# Where the examples' lessons are read, PDFs that no download holds: at the tag,
# so a download's are the ones that go with it.
LESSONS = "https://github.com/RickyKimani/reflux/{}/v{}/examples/lessons"


def version():
    """v.mod's version, which the package's must be."""
    found = re.search(r"version:\s*'([^']+)'", (ROOT / "v.mod").read_text("utf-8"))[1]
    package = tomllib.loads((ROOT / "python" / "pyproject.toml").read_text("utf-8"))
    if package["project"]["version"] != found:
        raise SystemExit(f"v.mod is at {found}, and python/pyproject.toml isn't")
    return found


def problems(text, windows):
    """What a program asks for that a plain machine lacks, from what `objdump -p`
    says of it."""
    if windows:
        loads = re.findall(r"DLL Name: (\S+)", text)
        bad = [d for d in loads if not WINDOWS_DLLS.fullmatch(d.lower())]
        return [f"it loads {d}, which isn't Windows' own" for d in bad] or (
            [] if loads else ["objdump names no DLL it loads"])
    loads = re.findall(r"^\s*NEEDED\s+(\S+)", text, re.M)
    out = [f"it loads {lib}, which isn't glibc's" for lib in loads if lib not in LINUX_LIBRARIES]
    asks = {tuple(int(n) for n in v.split(".")) for v in re.findall(r"\bGLIBC_([0-9.]+)", text)}
    out += [f"it asks for glibc {'.'.join(map(str, v))}" for v in sorted(asks) if v > GLIBC]
    return out or ([] if loads and asks else ["objdump names no library it loads"])


def check(program):
    """Refuse a program that wouldn't run on a plain machine."""
    if not program.is_file():
        raise SystemExit(f"{program} isn't built: v run tools/downloads/build.vsh")
    said = subprocess.run(["objdump", "-p", str(program)], capture_output=True, text=True,
                          check=True).stdout
    if bad := problems(said, WINDOWS):
        raise SystemExit(f"{program} can't be shipped: {'; '.join(bad)}")


def data_files():
    """The data root's files, licences and all, each with its path in it."""
    root = ROOT / "data"
    return [(p.relative_to(root).as_posix(), p) for p in sorted(root.rglob("*")) if p.is_file()]


def readme(name):
    """The download's README.txt, in this OS's words."""
    path = ("To run it from any folder, add this one to your PATH.\n" if WINDOWS else
            "To run it from any folder, link it into one on your PATH:\n\n"
            '    ln -s "$PWD/reflux" ~/.local/bin/reflux\n')
    text = (HERE / "README.txt").read_text("utf-8")
    title = text.splitlines()[0].replace("@VERSION@", name)
    for mark, words in {"@VERSION@": name, "@RULE@": "=" * len(title), "@PATH@": path,
                        "@LESSONS@": LESSONS.format("tree", name),
                        "@PROGRAM@": r".\reflux.exe" if WINDOWS else "./reflux",
                        "@SEP@": "\\" if WINDOWS else "/"}.items():
        text = text.replace(mark, words)
    return text.encode()


def example_files(name):
    """The examples, and the page that lists them, its lessons' links made whole."""
    # index.json is the application's start page's.
    files = {f"examples/{p.name}": p.read_bytes() for p in sorted((ROOT / "examples").iterdir())
             if p.suffix in (".toml", ".md")}
    page = files["examples/README.md"]
    files["examples/README.md"] = page.replace(b"](lessons/", f"]({LESSONS.format('blob', name)}/".encode())
    return files


def command_line(name):
    """The command line's archive: one folder, which works where it's unpacked."""
    program = DIST / "build" / ("reflux.exe" if WINDOWS else "reflux")
    check(program)
    files = {program.name: program.read_bytes(), "README.txt": readme(name),
             "LICENSE": (ROOT / "LICENSE").read_bytes(),
             "NOTICES.txt": (HERE / "NOTICES.txt").read_bytes()}
    files |= {f"data/{at}": p.read_bytes() for at, p in data_files()}
    files |= example_files(name)
    folder = f"reflux-{name}-{'windows' if WINDOWS else 'linux'}-x64"
    modes = {f: 0o755 if f == program.name else 0o644 for f in files}
    if WINDOWS:
        out = DIST / f"{folder}.zip"
        with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as z:
            for f in sorted(files):
                info = zipfile.ZipInfo(f"{folder}/{f}", DATE)
                info.compress_type = zipfile.ZIP_DEFLATED
                info.external_attr = modes[f] << 16
                z.writestr(info, files[f])
        return out
    out = DIST / f"{folder}.tar.gz"
    with out.open("wb") as raw, gzip.GzipFile("", "wb", 9, raw, mtime=0) as packed, \
            tarfile.open(fileobj=packed, mode="w", format=tarfile.PAX_FORMAT) as t:
        for f in sorted(files):
            info = tarfile.TarInfo(f"{folder}/{f}")
            info.size, info.mode = len(files[f]), modes[f]
            t.addfile(info, io.BytesIO(files[f]))
    return out


def wheel():
    """The package's wheel: the library, a data root and the licences in a copy
    of python/, which stays as it is, so that a source tree's package goes on
    using the source tree's data."""
    library = ROOT / "python" / "reflux" / "_lib" / ("reflux.dll" if WINDOWS else "reflux.so")
    check(library)
    tag = "win_amd64" if WINDOWS else f"manylinux_{GLIBC[0]}_{GLIBC[1]}_x86_64"
    with tempfile.TemporaryDirectory() as t:
        src = pathlib.Path(t) / "python"
        shutil.copytree(ROOT / "python", src, ignore=shutil.ignore_patterns(
            "_lib", "__pycache__", ".pytest_cache", "*.egg-info", "build"))
        (src / "reflux" / "_lib").mkdir()
        shutil.copy(library, src / "reflux" / "_lib")
        for at, p in data_files():
            to = src / "reflux" / "data" / at
            to.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(p, to)
        # setuptools puts both in the wheel's licenses/.
        shutil.copyfile(ROOT / "LICENSE", src / "LICENSE")
        shutil.copyfile(HERE / "NOTICES.txt", src / "NOTICES.txt")
        built = pathlib.Path(t) / "out"
        # 1980's first day, as DATE.
        subprocess.run(["uv", "build", "--wheel", "--quiet", "--python", sys.executable,
                        "--out-dir", str(built), f"--config-setting=--build-option=--plat-name={tag}",
                        str(src)], check=True, env={**os.environ, "SOURCE_DATE_EPOCH": "315532800"})
        made, = built.glob("*.whl")
        return pathlib.Path(shutil.copy(made, DIST / made.name))


def main(asked):
    if bad := [a for a in asked if a not in ("command-line", "wheel")]:
        raise SystemExit(f"no download called {bad[0]}: command-line, wheel, or both with none named")
    DIST.mkdir(exist_ok=True)
    name = version()
    makers = {"command-line": lambda: command_line(name), "wheel": wheel}
    for what in asked or makers:
        out = makers[what]()
        print(f"{out.relative_to(ROOT).as_posix()}: {out.stat().st_size / 2**20:.1f} MiB, "
              f"SHA-256 {hashlib.sha256(out.read_bytes()).hexdigest()}")


if __name__ == "__main__":
    main(sys.argv[1:])
