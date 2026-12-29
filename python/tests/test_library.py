"""The library itself (M10a step 1): its versions, the functions it exports,
which must be exactly capi/reflux.h's (D3), and the conventions every call
keeps (D2): a reason cut to fit the caller's buffer, a code even with nowhere
to write it, and an id that isn't a live handle an error."""

import ctypes
import re
import subprocess
import sys

import pytest

import reflux
from reflux import _native
from support import (HEADER, ROOT, header_declarations, header_defines, header_functions,
                     v_mod_version)


def exported(path):
    """The names in a shared library's table of exports."""
    if sys.platform == "win32":
        out = subprocess.run(["objdump", "-p", str(path)], capture_output=True, text=True,
                             check=True).stdout
        table = out.split("[Ordinal/Name Pointer] Table")[1].split("\n\n")[0]
        return {line.split()[-1] for line in table.splitlines() if "+base[" in line}
    out = subprocess.run(["nm", "-D", "--defined-only", str(path)], capture_output=True, text=True,
                         check=True).stdout
    return {line.split()[-1] for line in out.splitlines() if line.strip()}


def test_the_versions_agree():
    assert reflux.abi_version() == reflux.ABI_VERSION == header_defines()["ABI_VERSION"]
    pyproject = (ROOT / "python" / "pyproject.toml").read_text()
    assert reflux.__version__ == v_mod_version() == re.search(r'^version = "([^"]+)"', pyproject,
                                                              re.M)[1]


def test_a_library_of_another_abi_is_refused(monkeypatch):
    # The package asks the library its ABI version before anything else, so a
    # library built from another reflux.h is refused at import, not misread.
    monkeypatch.setattr(_native, "ABI_VERSION", _native.ABI_VERSION + 1)
    want = f"has ABI version {reflux.ABI_VERSION}, and this package needs {reflux.ABI_VERSION + 1}"
    with pytest.raises(ImportError, match=want):
        _native.load(_native.library_path())


def test_the_codes_are_the_headers():
    # Every number the package uses is the header's, and every one of the
    # header's has its place in the package.
    want = {"ABI_VERSION": _native.ABI_VERSION}
    for name in ("OK", "BAD_ARGUMENT", "BAD_HANDLE", "NOT_FOUND", "DATA_ERROR", "TOO_SMALL",
                 "FLOWSHEET_ERROR", "BUSY"):
        want[name] = getattr(_native, name)
    for name, code in _native.EQUATIONS.items():
        # The package's "IAPWS-95", as a file names it, is REFLUX_IAPWS95.
        want[name.replace("-", "")] = code
    for name, code in _native.ALPHAS.items():
        want[f"ALPHA_{name.upper()}"] = code
    # ABI 2's γ–φ liquids, as a file names them, and the ideal-gas vapour.
    for name, code in _native.LIQUIDS.items():
        want[name.replace("-", "_")] = code
    want["IDEAL_GAS"] = _native.IDEAL_GAS
    # M12's equations of state, its EoS/Gᴱ rules and binary diagrams' kinds.
    for name, code in _native.EOS.items():
        want[name.replace("-", "")] = code
    for name, code in _native.RULES.items():
        want[name] = code
    want["PXY"], want["TXY"] = _native.PXY, _native.TXY
    for status in reflux.Status:
        want[f"POINT_{status.name}"] = status.value
    for phase in reflux.Phase:
        want["NO_PHASE" if phase.name == "NONE" else phase.name] = phase.value
    for name, code in _native.ROOTS.items():
        want[f"ROOT_{name.upper()}"] = code
    for k, name in enumerate(_native.PROPS):
        want[f"PROP_{name.upper()}"] = k
    want["PROPS"] = len(_native.PROPS)
    for name, code in _native.FLASHES.items():
        want[f"FLASH_{name.upper()}"] = code
    for k, name in enumerate(_native.FLASH_VALUES):
        want[f"FLASH_{name.upper()}"] = k
    want["FLASH_VALUES"] = len(_native.FLASH_VALUES)
    for k, name in enumerate(_native.PHASE_VALUES):
        want[f"PHASE_{name.upper()}"] = k
    want["PHASE_VALUES"] = len(_native.PHASE_VALUES)
    want["PHASES"] = _native.PHASES
    for k, name in enumerate(_native.TRANSPORT_VALUES):
        want[f"TRANSPORT_{name.upper()}"] = k
    want["TRANSPORT_VALUES"] = len(_native.TRANSPORT_VALUES)
    want["STREAM_VALUES"] = _native.STREAM_VALUES
    want["STREAM_PHASE_VALUES"] = _native.STREAM_PHASE_VALUES
    assert header_defines() == want


def test_the_library_exports_exactly_the_header():
    # Not the collector's internals, which gcc would export on Windows (M1's
    # spike found 1,600 of them), and not a function the header lacks. On
    # Windows V adds one of its own to every library, a table for V programs
    # that load it, and has no way to leave it out.
    ours = exported(_native.library_path())
    if sys.platform == "win32":
        ours.discard("_v_interface_exports")
    assert ours == set(header_functions())
    assert set(_native.FUNCTIONS) == set(header_functions())


# The C types a ctypes declaration may stand for, by identity: ctypes.c_int32 is
# c_long on Windows and c_int on Linux, so a declaration of c_int, which V's
# 64-bit int would need to be c_int64, fails on one of them.
C_TYPES = [(ctypes.c_int32, "int32_t"), (ctypes.c_int64, "int64_t"), (ctypes.c_double, "double"),
           (ctypes.c_char_p, "char*"), (ctypes.POINTER(ctypes.c_char_p), "char**"),
           (ctypes.POINTER(ctypes.c_int32), "int32_t*"), (ctypes.POINTER(ctypes.c_int64), "int64_t*"),
           (ctypes.POINTER(ctypes.c_double), "double*"), (_native.UNIT_FN, "reflux_unit_fn"),
           (_native.JACOBIAN_FN, "reflux_jacobian_fn")]


def c_type(t):
    return next((name for k, name in C_TYPES if t is k), repr(t))


def test_the_header_takes_fixed_widths_and_ctypes_declares_them_so():
    # Exit criterion 1: every call returns an int32_t, and takes integers of
    # fixed width, doubles, text and pointers to them, nothing else. The C
    # compiler checks the header against the code only on Windows (D3), so
    # this checks the header itself, on both. And ctypes must declare each
    # function as the header does, type for type: a c_int32 where the header
    # has int64_t would pass a handle's low half, and nothing else would
    # notice until a handle passed 2³¹.
    decls = header_declarations()
    assert set(decls) == set(header_functions()) == set(_native.FUNCTIONS)
    allowed = {name for _, name in C_TYPES}
    for name, (result, params) in decls.items():
        assert result == "int32_t", name
        assert set(params) <= allowed, (name, params)
        restype, argtypes = _native.FUNCTIONS[name]
        assert (c_type(restype), [c_type(t) for t in argtypes]) == (result, params), name


@pytest.mark.parametrize("name, declared", [("reflux_unit_fn", _native.UNIT_FN),
                                            ("reflux_jacobian_fn", _native.JACOBIAN_FN)])
def test_the_unit_callbacks_are_the_headers(name, declared):
    # reflux_unit_fn as ctypes declares it, type for type (M10b step 8), and
    # M13's reflux_jacobian_fn: its text, a buffer the callback writes, a void
    # pointer to ctypes (a c_char_p would be read as bytes) and char* to C.
    m = re.search(rf"typedef int32_t \(\*{name}\)\(([^)]*)\);", HEADER)
    params = [re.match(r"^(.*?)\w+$", " ".join(p.split()))[1].replace(" ", "")
              for p in m[1].split(",")]
    got = [c_type(t) for t in declared._argtypes_]
    assert got.count(repr(ctypes.c_void_p)) == 1 and params[got.index(repr(ctypes.c_void_p))] == "char*"
    got[got.index(repr(ctypes.c_void_p))] = "char*"
    assert (c_type(declared._restype_), got) == ("int32_t", params)


def test_a_reason_is_cut_to_fit():
    lib = _native.lib
    full = _native.message_buffer()
    assert lib.reflux_free(10**15, full, len(full)) == _native.BAD_HANDLE
    reason = full.value
    assert reason == b"1000000000000000 is not a handle"
    for n in range(1, len(reason) + 3):
        buf = ctypes.create_string_buffer(b"\xff" * (n + 1), n + 1)
        assert lib.reflux_free(10**15, buf, n) == _native.BAD_HANDLE
        kept = min(n - 1, len(reason))
        assert buf.raw[:kept] == reason[:kept] and buf.raw[kept] == 0
        assert buf.raw[n] == 0xFF, f"wrote past a buffer of {n}"
    # Nowhere to write it: the code all the same.
    assert lib.reflux_free(10**15, None, 0) == _native.BAD_HANDLE
    assert lib.reflux_free(10**15, None, 100) == _native.BAD_HANDLE


def test_an_id_that_isnt_a_handle_is_an_error():
    for handle in (0, -1, 2**63 - 1, -(2**63)):
        try:
            _native.free(handle)
        except reflux.BadHandle as e:
            assert str(e) == f"{handle} is not a handle" and e.code == _native.BAD_HANDLE
        else:
            raise AssertionError(f"freeing {handle} raised nothing")


def test_the_version_needs_room():
    lib = _native.lib
    v = reflux.__version__.encode()
    for n in (0, 1, len(v)):
        buf = ctypes.create_string_buffer(b"\xff" * 16, 16)
        assert lib.reflux_version(buf, n) == _native.BAD_ARGUMENT
        assert buf.raw == b"\xff" * 16
    assert lib.reflux_version(None, 64) == _native.BAD_ARGUMENT
    buf = ctypes.create_string_buffer(len(v) + 1)
    assert lib.reflux_version(buf, len(v) + 1) == _native.OK and buf.value == v


def test_collect_gives_the_live_bytes():
    assert reflux.collect() > 0
    assert _native.lib.reflux_collect(None) == _native.OK
