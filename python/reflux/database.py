"""Component data (M10a step 2): a database opened on a data root, its
compounds, and fluids built from them (docs/m10a-plan.md, D8 and D9)."""

import ctypes
import os
import pathlib
import threading
import tomllib
import weakref

from . import _native
from .fluid import Fluid

__all__ = ["Database", "data_root"]


# The data root a wheel carries (M15's D14). A source tree's package has none,
# and uses the tree's.
_PACKAGED = pathlib.Path(__file__).parent / "data"
_packaged = None  # the Database on it, once a flowsheet has needed it
_opening = threading.Lock()


def _own_data():
    """Whether the package's own data root is the one to use. $REFLUX_DATA goes
    before it, and is the library's to read."""
    return "REFLUX_DATA" not in os.environ and _PACKAGED.is_dir()


def data_root():
    """The data root a Database opens when given none: $REFLUX_DATA if that's
    set; else the package's own, which a wheel has; else the data/ directory of
    the source tree the library was built from. A data root holds components/, a
    file per compound; vendor/chemsep/, ChemSep's kᵢⱼ banks and Mathias–Copeman
    constants; and parameters/, the equations of state's."""
    if _own_data():
        return str(_PACKAGED)
    return _native.text_out(_native.lib.reflux_data_root, reason=False)


def handle_of(database):
    """The library's handle of a Database, or of the one a flowsheet uses when
    given none. That's 0, by which the library opens its own data root, unless
    the data are the package's: the library doesn't know where that is."""
    global _packaged
    if database is not None:
        return database.handle
    if not _own_data():
        return 0
    with _opening:
        if _packaged is None:
            _packaged = Database(_PACKAGED)
    return _packaged.handle


class Database:
    """A data root's compounds, with any directories of your own read after
    them (a compound of yours replaces the root's of the same CAS number), and
    the root's kᵢⱼ banks and Mathias–Copeman constants.

        db = reflux.Database()
        fl = db.fluid("PR", ["methane", "n-butane"])

    Close it with close(), or use it in a `with` block; otherwise it's freed
    when it's garbage. Fluids built from it are independent of it.
    """

    def __init__(self, root=None, extra=()):
        self.root = os.fspath(root) if root is not None else data_root()
        self.extra = [os.fspath(d) for d in extra]
        dirs, n = _native.texts_in(self.extra, "extra")
        handle = ctypes.c_int64()
        buf = _native.message_buffer()
        _native.check(_native.lib.reflux_database_open(
            _native.text_in(self.root, "root"), dirs, n, ctypes.byref(handle), buf,
            _native.MESSAGE_SIZE), buf)
        self._handle = handle.value
        self._finalizer = weakref.finalize(self, _native.free_quietly, self._handle)

    @property
    def handle(self):
        """The library's handle, while the database is open."""
        if not self._finalizer.alive:
            raise ValueError("the database is closed")
        return self._handle

    def close(self):
        """Free the database in the library. Closing it again does nothing."""
        self._finalizer()

    def __enter__(self):
        return self

    def __exit__(self, *exc):
        self.close()

    def __repr__(self):
        state = "" if self._finalizer.alive else ", closed"
        return f"Database({self.root!r}{state})"

    def compound(self, query):
        """A compound's component file, as a dict (docs/data-format.md), found by
        its CAS number, name, alias or InChIKey, ignoring case. NotFound if
        there's none, or more than one; its message names the closest."""
        return tomllib.loads(_native.text_out(_native.lib.reflux_compound, self.handle,
                                              _native.text_in(query, "query")))

    def compounds(self):
        """Every compound the database holds, sorted by CAS number: a dict each,
        with its cas, name, and inchikey and aliases where it has them."""
        index = tomllib.loads(_native.text_out(_native.lib.reflux_database_index, self.handle))
        return [{"cas": cas, **entry} for cas, entry in index.get("compounds", {}).items()]

    def fluid(self, equation, names, *, alpha="equation", kij=None, overrides=None,
              vapour=None, poynting=True, henry=(), missing="refuse", pairs=None,
              mixing=None, liquid=None):
        """A fluid of the named compounds: an equation of state, or a liquid's
        activity model with a vapour (γ–φ), as a flowsheet file's [model] has
        them.

        equation: "PR", "SRK", "RK" or "vdW", in any case, a cubic;
            "IAPWS-95" or "IF97", water alone by IAPWS's formulations (IF97's
            phases have no F(T, V, n), so no TV or UV flash); M12's "LKP"
            (Lee–Kesler–Plöcker, no F(T, V, n) either), "CPA", "PC-SAFT" or
            "PSRK", each compound's parameters and each pair's from
            data/parameters/, as a flowsheet file's `equation`; or a liquid's
            activity model, "NRTL", "UNIQUAC", "Wilson", "UNIFAC",
            "UNIFAC-LLE" or "UNIFAC-Dortmund", with ChemSep's banks and tables.
        names: the compounds, each by CAS number, name, alias or InChIKey.
        alpha: "equation", the equation's own α (Soave's for SRK and PR), or
            "mathias_copeman", ChemSep's constants, for PR. A compound mc-PR.lib
            lacks keeps the equation's own, and Fluid.setup says so.
        kij: True takes ChemSep's kᵢⱼ for PR or SRK (a pair's first listing),
            False none; by default True for a cubic or a γ–φ fluid's cubic
            vapour, and IAPWS-95, IF97 and an ideal gas have none.
        overrides: kᵢⱼ set by hand, {("methane", "n-butane"): 0.02, ...}: a
            cubic's, an M12 equation's pair's k (a file's [[model.eos_pairs]]),
            or with mixing "WS" Wong–Sandler's. PSRK's pairs are its groups'.

        A cubic's EoS/Gᴱ mixing rule (M12):
        mixing: "HV", "MHV1", "MHV2" or "WS", a mixed by a liquid model's Gᴱ
            (MHV2 on SRK alone, Dahl and Michelsen's q₁ and q₂).
        liquid: that model, "NRTL" by default, any of the γ–φ liquids below;
            pairs and missing are its, as a γ–φ fluid's.

        A γ–φ fluid's own:
        vapour: None for the ideal gas, or a cubic's name, "PR" say.
        poynting: whether a solvent's fugacity has the Poynting factor.
        henry: compounds dissolved by Henry's law (water's gases by IAPWS's
            constants); one above every solvent's range is, named or not.
        missing: "refuse" a pair the bank lacks, or take it as "ideal".
        pairs: a binary model's pairs in place of the bank's, each solvent pair
            its parameters as expressions in T, as a file's [[model.pairs]]:
            {("water", "ethanol"): {"tau_ab": "3.46 - 586 K / T",
            "tau_ba": "-0.80 + 246 K / T", "alpha": "0.3"}}. NRTL's are tau_ab,
            tau_ba and alpha; UNIQUAC's tau_ab and tau_ba; Wilson's lambda_ab
            and lambda_ba. UNIFAC's parameters are its groups'.
        """
        if isinstance(names, str):
            raise TypeError("names should be a list of compounds, not one str")
        if mixing is not None:
            return self._ge_cubic(equation, names, mixing, liquid or "NRTL", alpha, kij,
                                  overrides, vapour, poynting, henry, missing, pairs)
        if liquid is not None:
            raise ValueError("liquid is a mixing rule's Gᴱ model: give mixing too, or name a "
                             "γ–φ fluid's liquid as the equation")
        eos = _native.EOS.get(str(equation).upper())
        if eos is not None:
            for key, given in (("vapour", vapour), ("henry", henry or None), ("pairs", pairs)):
                if given is not None:
                    raise ValueError(f"{key} is a γ–φ fluid's, and {equation!r} is an equation "
                                     "of state")
            if missing != "refuse" or poynting is not True:
                raise ValueError(f"missing and poynting are a γ–φ fluid's, and {equation!r} is "
                                 "an equation of state")
            if alpha != "equation":
                raise ValueError(f"{equation} has no α to choose")
            if kij is False:
                raise ValueError(f"{equation}'s pairs are its parameter file's: kij can't be "
                                 "False (give overrides to change one)")
            return self._new(eos, names, 0, True, overrides)
        liquid = _native.LIQUIDS.get(str(equation).upper())
        if liquid is not None:
            if overrides:
                raise ValueError("overrides are a cubic's kij: a γ–φ fluid's vapour takes the "
                                 "bank's, or none")
            if alpha != "equation":
                raise ValueError(f"alpha is a cubic's: {equation} is a liquid's model")
            return self._gamma_phi(liquid, names, vapour, kij, poynting, henry, missing, pairs)
        for key, given in (("vapour", vapour), ("henry", henry or None), ("pairs", pairs)):
            if given is not None:
                raise ValueError(f"{key} is a γ–φ fluid's, and {equation!r} is an equation of state")
        if missing != "refuse" or poynting is not True:
            raise ValueError(f"missing and poynting are a γ–φ fluid's, and {equation!r} is an "
                             "equation of state")
        code = _native.EQUATIONS.get(str(equation).upper())
        if code is None:
            raise ValueError(f"no equation {equation!r}: PR, SRK, RK, vdW, IAPWS-95, IF97, "
                             "LKP, CPA, PC-SAFT or PSRK, or a liquid's NRTL, UNIQUAC, Wilson, "
                             "UNIFAC, UNIFAC-LLE or UNIFAC-Dortmund")
        if kij is None:
            kij = code not in (_native.EQUATIONS["IAPWS-95"], _native.EQUATIONS["IF97"])
        if alpha not in _native.ALPHAS:
            raise ValueError(f"no alpha {alpha!r}: {' or '.join(map(repr, _native.ALPHAS))}")
        return self._new(code, names, _native.ALPHAS[alpha], kij, overrides)

    def _new(self, code, names, alpha, kij, overrides):
        """reflux_fluid_new: an equation of state, a cubic, water or M12's."""
        pairs = list((overrides or {}).items())
        firsts, n = _native.texts_in([a for (a, _), _ in pairs], "an override's first")
        seconds, _ = _native.texts_in([b for (_, b), _ in pairs], "an override's second")
        ks = (ctypes.c_double * n)(*[float(k) for _, k in pairs])
        comps, nc = _native.texts_in(list(names), "names")
        handle = ctypes.c_int64()
        buf = _native.message_buffer()
        _native.check(_native.lib.reflux_fluid_new(
            self.handle, code, comps, nc, alpha, 1 if kij else 0, firsts,
            seconds, ks, n, ctypes.byref(handle), buf, _native.MESSAGE_SIZE), buf)
        return Fluid._own(handle.value)

    def _ge_cubic(self, equation, names, mixing, liquid, alpha, kij, overrides, vapour,
                  poynting, henry, missing, pairs):
        """Database.fluid's cubic with an EoS/Gᴱ mixing rule (M12)."""
        code = _native.EQUATIONS.get(str(equation).upper())
        # IAPWS-95's and IF97's codes the C API refuses, with the same words.
        if code is None:
            raise ValueError(f"a mixing rule is a cubic's: PR, SRK, RK or vdW, not {equation!r}"
                             " (PSRK is its own equation)")
        rule = _native.RULES.get(str(mixing).upper())
        if rule is None:
            raise ValueError(f"no mixing rule {mixing!r}: HV, MHV1, MHV2 or WS")
        model = _native.LIQUIDS.get(str(liquid).upper())
        if model is None:
            raise ValueError(f"no liquid {liquid!r}: NRTL, UNIQUAC, Wilson, UNIFAC, UNIFAC-LLE "
                             "or UNIFAC-Dortmund")
        for key, given in (("vapour", vapour), ("henry", henry or None), ("kij", kij)):
            if given is not None:
                raise ValueError(f"{key} isn't a mixing rule's: its a is mixed by the liquid's "
                                 "Gᴱ (overrides are Wong–Sandler's kᵢⱼ)")
        if poynting is not True:
            raise ValueError("poynting is a γ–φ fluid's")
        if missing not in ("refuse", "ideal"):
            raise ValueError(f"missing is 'refuse' or 'ideal', not {missing!r}")
        if alpha not in _native.ALPHAS:
            raise ValueError(f"no alpha {alpha!r}: {' or '.join(map(repr, _native.ALPHAS))}")
        firsts, seconds, texts = _pair_texts(model, pairs)
        ws = list((overrides or {}).items())
        comps, nc = _native.texts_in(list(names), "names")
        a_in, n_pairs = _native.texts_in(firsts, "a pair's first")
        b_in, _ = _native.texts_in(seconds, "a pair's second")
        values, _ = _native.texts_in(texts, "a pair's parameter")
        wa, n_ws = _native.texts_in([a for (a, _), _ in ws], "an override's first")
        wb, _ = _native.texts_in([b for (_, b), _ in ws], "an override's second")
        wk = (ctypes.c_double * n_ws)(*[float(k) for _, k in ws])
        handle = ctypes.c_int64()
        buf = _native.message_buffer()
        _native.check(_native.lib.reflux_fluid_ge_cubic(
            self.handle, code, rule, model, comps, nc, _native.ALPHAS[alpha],
            1 if missing == "ideal" else 0, a_in, b_in, values, n_pairs, wa, wb, wk, n_ws,
            ctypes.byref(handle), buf, _native.MESSAGE_SIZE), buf)
        return Fluid._own(handle.value)

    def _gamma_phi(self, liquid, names, vapour, kij, poynting, henry, missing, pairs):
        """Database.fluid's γ–φ fluid (ABI 2)."""
        if vapour is None or str(vapour).lower() == "ideal gas":
            vap = _native.IDEAL_GAS
        else:
            vap = _native.EQUATIONS.get(str(vapour).upper())
            if vap is None or vap > _native.EQUATIONS["PR"]:
                raise ValueError(f"no vapour {vapour!r}: None for the ideal gas, or PR, SRK, RK "
                                 "or vdW")
        if kij is None:
            kij = vap != _native.IDEAL_GAS
        if missing not in ("refuse", "ideal"):
            raise ValueError(f"missing is 'refuse' or 'ideal', not {missing!r}")
        if isinstance(henry, str):
            raise TypeError("henry should be a list of compounds, not one str")
        firsts, seconds, texts = _pair_texts(liquid, pairs)
        comps, nc = _native.texts_in(list(names), "names")
        solutes, n_henry = _native.texts_in(list(henry), "henry")
        a_in, n_pairs = _native.texts_in(firsts, "a pair's first")
        b_in, _ = _native.texts_in(seconds, "a pair's second")
        values, _ = _native.texts_in(texts, "a pair's parameter")
        handle = ctypes.c_int64()
        buf = _native.message_buffer()
        _native.check(_native.lib.reflux_fluid_gamma_phi(
            self.handle, liquid, comps, nc, vap, 1 if kij else 0, 1 if poynting else 0, solutes,
            n_henry, 1 if missing == "ideal" else 0, a_in, b_in, values, n_pairs,
            ctypes.byref(handle), buf, _native.MESSAGE_SIZE), buf)
        return Fluid._own(handle.value)


def _pair_texts(liquid, pairs):
    """A liquid model's pairs, {(a, b): {key: text}}, as the C API's lists:
    the firsts, the seconds and every pair's texts in the model's order."""
    keys = {0: ("tau_ab", "tau_ba", "alpha"), 1: ("tau_ab", "tau_ba"),
            2: ("lambda_ab", "lambda_ba")}.get(liquid, ())
    firsts, seconds, texts = [], [], []
    for (a, b), given in (pairs or {}).items():
        if not keys:
            raise ValueError("UNIFAC's parameters are its groups', from its table: pairs "
                             "are NRTL's, UNIQUAC's and Wilson's")
        if set(given) != set(keys):
            raise ValueError(f"the pair {a!r}, {b!r} has {', '.join(sorted(given))}, and needs "
                             f"{', '.join(keys)}")
        firsts.append(a)
        seconds.append(b)
        texts.extend(given[k] for k in keys)
    return firsts, seconds, texts
