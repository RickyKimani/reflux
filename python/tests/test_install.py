"""Installing the package (D10, exit criterion 9). Built and installed into a
fresh environment from a copy away from the source tree, it uses the library
inside itself and finds the data in the source tree the library was built
from: kᵢⱼ and Mathias–Copeman constants included. Installed editable, as the
README says to, it's the source tree's own package. And installed from the wheel
people download (M15 step 12), it uses the data inside itself."""

import importlib.util
import os
import pathlib
import re
import shutil
import subprocess
import sys
import zipfile

import pytest
from support import ROOT

CHECK = """
import reflux
print(reflux.__file__)
print(reflux.data_root())
print(reflux.Database().fluid("PR", ["methane", "n-butane"]).kij[0, 1])
mc = reflux.Database().fluid("PR", ["n-butane"], alpha="mathias_copeman")
# Not "the equation's own: mc-PR.lib has no …", its fallback.
print(mc.setup["components"][0]["alpha"].startswith("Mathias–Copeman, mc-PR.lib line"))
"""


def run(args, **kwargs):
    r = subprocess.run(args, capture_output=True, text=True, **kwargs)
    assert r.returncode == 0, f"{args}: exit {r.returncode}\n{r.stdout}\n{r.stderr}"
    return r.stdout


def fresh(venv):
    """A fresh environment's Python, and the variables to run it with: nothing
    from this test run leaks in, not the import path, the data root, the
    library's path or uv's notion of the environment."""
    env = {k: v for k, v in os.environ.items()
           if k not in ("PYTHONPATH", "REFLUX_DATA", "REFLUX_LIB", "VIRTUAL_ENV")}
    run(["uv", "venv", "--quiet", "--python", sys.executable, str(venv)], env=env)
    return venv / ("Scripts/python.exe" if sys.platform == "win32" else "bin/python"), env


def packer():
    """tools/downloads/pack.py, which makes the wheels."""
    spec = importlib.util.spec_from_file_location("pack", ROOT / "tools" / "downloads" / "pack.py")
    pack = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(pack)
    return pack


def test_the_package_installs(tmp_path):
    src = tmp_path / "src"
    shutil.copytree(ROOT / "python", src, ignore=shutil.ignore_patterns(
        "tests", "__pycache__", ".pytest_cache", "*.egg-info", "build"))
    venv = tmp_path / "venv"
    python, env = fresh(venv)

    run(["uv", "pip", "install", "--quiet", "--python", str(python), str(src)], env=env)
    where, root, kij, mc = run([str(python), "-c", CHECK], cwd=tmp_path, env=env).split()
    assert where.startswith(str(venv)) and where.endswith("__init__.py")
    assert root == str(ROOT / "data") and kij == "0.0244" and mc == "True"

    run(["uv", "pip", "install", "--quiet", "--python", str(python), "-e",
         str(ROOT / "python")], env=env)
    where, root, kij, mc = run([str(python), "-c", CHECK], cwd=tmp_path, env=env).split()
    assert where == str(ROOT / "python" / "reflux" / "__init__.py")
    assert root == str(ROOT / "data") and kij == "0.0244" and mc == "True"


WHEEL_CHECK = CHECK + """
import os, sys
def gas(database=None):
    fs = reflux.Flowsheet(["methane", "n-butane"], "PR", database=database)
    fs.feed("feed", T="300 K", P="20 bar", flow="1 mol/s",
            mole_fractions={"methane": 0.5, "n-butane": 0.5})
    fs.add("flash_drum", "drum", {"in": "feed", "duty": "0 W", "vapour": "gas", "liquid": "oil"})
    return fs.solve().streams["gas"].F
first = gas()
# The library's own choice is the source tree's data. So that the two can be told
# apart, the package's copy gets another kij for the pair, as M10a's D9 is tested.
# The file written is the installed package's by name, never whatever data_root()
# says: were that wrong, it could be the source tree's.
bank = os.path.realpath(os.path.join(os.path.dirname(reflux.__file__), "data", "vendor", "chemsep", "pr.ipd"))
assert bank.startswith(os.path.realpath(sys.prefix) + os.sep), bank
with open(bank, encoding="latin-1", newline="") as f:
    text = f.read()
assert text.count("106-97-8   .244e-1") == 1
# Another file under its name: uv may have linked this one to its cache's.
with open(bank + ".new", "w", encoding="latin-1", newline="") as f:
    f.write(text.replace("106-97-8   .244e-1", "106-97-8   .313e-1"))
os.replace(bank + ".new", bank)
print(gas() != first, gas() == gas(reflux.Database()))
os.environ["REFLUX_DATA"] = sys.argv[1]
print(reflux.data_root())
print(gas() == first, gas(reflux.Database()) == first)
"""


def test_a_downloads_pages_lead_somewhere():
    """The command line's download holds the examples and no lesson: its page's links
    are to its own files, or to a lesson of this version's on the web."""
    pack = packer()
    files = pack.example_files("1.2.3")
    page = files["examples/README.md"].decode()
    web = "https://github.com/RickyKimani/reflux/blob/v1.2.3/examples/lessons/"
    links = re.findall(r"\]\(([^)]+)\)", page)
    lessons = [at.removeprefix(web) for at in links if at.startswith(web)]
    assert [n for n in lessons if n.endswith(".pdf")] and all(
        (ROOT / "examples" / "lessons" / n).is_file() for n in lessons)
    own = [at for at in links if not at.startswith(web)]
    assert len(own) == len(files) - 1 and all(f"examples/{at}" in files for at in own)
    said = pack.readme("1.2.3").decode()
    assert "\nhttps://github.com/RickyKimani/reflux/tree/v1.2.3/examples/lessons\n" in \
        said.replace("\r\n", "\n")
    assert not re.search(r"@[A-Z]+@", said)


def test_a_wheel_carries_its_data(tmp_path, monkeypatch):
    pack = packer()
    # This library was built for this machine, on a glibc of its own; the wheels
    # people download hold one built for older ones, which pack.py checks.
    monkeypatch.setattr(pack, "check", lambda program: None)
    monkeypatch.setattr(pack, "DIST", tmp_path)
    wheel = pack.wheel()
    tag = "win_amd64" if sys.platform == "win32" else "manylinux_2_28_x86_64"
    assert wheel.name == f"reflux_sim-{pack.version()}-py3-none-{tag}.whl"
    with zipfile.ZipFile(wheel) as z:
        names = z.namelist()
        said = z.read(next(n for n in names if n.endswith(".dist-info/WHEEL"))).decode()
        metadata = z.read(next(n for n in names if n.endswith(".dist-info/METADATA"))).decode()
    # `pip install reflux-sim`, as the docs say: `reflux` on PyPI is another project's.
    assert "Name: reflux-sim" in metadata.splitlines()
    for page in ("docs/python.md", "docs/install.md", "python/README.md"):
        text = (ROOT / page).read_text(encoding="utf-8")
        assert "pip install reflux-sim" in text
        assert text.count("pip install reflux") == text.count("pip install reflux-sim"), page
    # It holds a library, so it goes where a system's own packages do.
    assert "Root-Is-Purelib: false" in said and f"Tag: py3-none-{tag}" in said
    # The data root whole, its licences with it, and the package's own.
    assert {n for n in names if n.startswith("reflux/data/")} == \
        {f"reflux/data/{at}" for at, _ in pack.data_files()}
    licences = {n.rsplit("/", 1)[1] for n in names if "/licenses/" in n and "dist-info" in n}
    assert licences == {"LICENSE", "NOTICES.txt"}
    assert not [n for n in names if "tests" in n or "examples" in n or "setup" in n]
    assert not (ROOT / "python" / "reflux" / "data").exists()

    venv = tmp_path / "venv"
    python, env = fresh(venv)
    run(["uv", "pip", "install", "--quiet", "--python", str(python), str(wheel)], env=env)
    where, root, kij, mc, packaged, moved, given = run(
        [str(python), "-c", WHEEL_CHECK, str(ROOT / "data")], cwd=tmp_path, env=env).splitlines()
    package = pathlib.Path(where).parent
    assert package.is_relative_to(venv) and root == str(package / "data")
    assert kij == "0.0244" and mc == "True"
    assert packaged == "True True", "a flowsheet given no database should use the package's data"
    assert moved == str(ROOT / "data") and given == "True True", "REFLUX_DATA goes before it"


@pytest.mark.parametrize("windows, said, bad", [
    (True, "DLL Name: KERNEL32.dll\nDLL Name: api-ms-win-crt-math-l1-1-0.dll\n", []),
    (True, "DLL Name: KERNEL32.dll\nDLL Name: libgcc_s_seh-1.dll\n", ["libgcc_s_seh-1.dll"]),
    (True, "", ["no DLL"]),
    (False, "  NEEDED               libc.so.6\n    0x06969197 0x00 06 GLIBC_2.17\n", []),
    (False, "  NEEDED               libm.so.6\n    0x069691b8 0x00 05 GLIBC_2.28\n", []),
    (False, "  NEEDED               libm.so.6\n    0x069691b8 0x00 05 GLIBC_2.38\n", ["glibc 2.38"]),
    (False, "  NEEDED               libatomic.so.1\n    0x06 0x00 06 GLIBC_2.17\n", ["libatomic.so.1"]),
    (False, "", ["no library"]),
])
def test_a_program_that_asks_for_more_isnt_packed(windows, said, bad):
    found = packer().problems(said, windows)
    assert len(found) == len(bad) and all(b in f for b, f in zip(bad, found)), found
