"""Fluids (M10a step 2): an equation of state over compounds from a
Database, or since ABI 2 a liquid's activity model with a vapour (γ–φ),
flashed and evaluated on NumPy arrays."""

import tomllib
import weakref

import numpy as np

from . import _native

__all__ = ["Fluid"]


def _frozen(values):
    a = np.array(values, dtype=np.float64)
    a.flags.writeable = False
    return a


class Fluid:
    """An equation of state over compounds from a Database, a cubic, or water
    by IAPWS-95 or IF97; or a γ–φ fluid, a liquid's activity model with a
    vapour: make one with Database.fluid. Its compounds' constants and kᵢⱼ
    (a γ–φ fluid's vapour's) are read-only arrays, in SI, and setup says how
    it was built: a γ–φ fluid's has its vapour, its Henry's-law solutes and
    each solvent pair's parameters, with where they came from.

    Close it with close(), or use it in a `with` block; otherwise it's freed
    when it's garbage.
    """

    def __init__(self):
        raise TypeError("make a Fluid with Database.fluid")

    @classmethod
    def _own(cls, handle):
        """A Fluid that owns a handle reflux_fluid_new gave."""
        self = cls.__new__(cls)
        self._handle = handle
        self._finalizer = weakref.finalize(self, _native.free_quietly, handle)
        setup = tomllib.loads(_native.text_out(_native.lib.reflux_fluid_setup, handle))
        comps = setup["components"]
        self.setup = setup
        self.equation = setup["equation"]
        # A γ–φ fluid's vapour, "ideal gas" or a cubic's name; None for an
        # equation of state.
        self.vapour = setup.get("vapour")
        self.solutes = [c["name"] for c in comps if c.get("solute")]
        self.names = [c["name"] for c in comps]
        self.cas = [c["cas"] for c in comps]
        self.tc = _frozen([c["tc"] for c in comps])
        self.pc = _frozen([c["pc"] for c in comps])
        self.omega = _frozen([c["omega"] for c in comps])
        self.molar_mass = _frozen([c["mw"] for c in comps])
        # An M12 equation's pairs are its files' parameters, each as text:
        # kij is a pair's k where it's a number (LKP's kᵢⱼ is Plöcker's, near
        # 1, not a cubic's), NaN where it's an expression or absent.
        # mixing and liquid are a cubic's EoS/Gᴱ rule and its Gᴱ model, rule
        # CPA's combining rule; each None where the fluid has none.
        self.mixing = setup.get("mixing")
        self.liquid = setup.get("liquid")
        self.rule = setup.get("rule")
        eos = self.equation in _native.EOS or self.mixing is not None
        kij = np.zeros((len(comps), len(comps)))
        for p in setup.get("pairs", []):
            k = p.get("k", np.nan)
            if eos:
                try:
                    k = float(k)
                except ValueError:
                    k = np.nan
            kij[p["i"], p["j"]] = kij[p["j"], p["i"]] = k
        kij.flags.writeable = False
        self.kij = kij
        return self

    @property
    def nc(self):
        """The number of compounds."""
        return len(self.names)

    @property
    def absolute(self):
        """Whether every compound has its ideal gas's ΔH°f and S°, so that H, S,
        G, U and A are on the formation basis. Without, they sit on an
        arbitrary zero, and only differences at one composition mean
        anything."""
        return all("dhf" in c and "s0" in c for c in self.setup["components"])

    def index(self, compound):
        """A compound's position: given as one, or by its name or CAS number."""
        if isinstance(compound, (int, np.integer)):
            if not -self.nc <= compound < self.nc:
                raise IndexError(f"no compound {compound}: the fluid has {self.nc}")
            return int(compound) % self.nc
        for j, (name, cas) in enumerate(zip(self.names, self.cas)):
            if compound in (cas, name) or str(compound).casefold() == name.casefold():
                return j
        raise KeyError(f"{compound!r} isn't in the fluid: {', '.join(self.names)}")

    def props(self, T, P, z=None, *, root="stable"):
        """A phase's properties at many points: a Properties of arrays, per mole
        and in SI. A γ–φ fluid's liquid is incompressible: it has no cv nor
        w, which are NaN at a point that's otherwise answered.

        T (K), P (Pa) and z broadcast together by NumPy's rules, z's last axis
        being the compounds' mole amounts (normalised by their sum), so one
        composition can serve every point. A pure fluid needs no z. Arrays
        already of the points' shape, C-contiguous float64, aren't copied.
        root is "liquid" (the smallest volume), "vapor" (the largest) or
        "stable" (the lower Gibbs energy); where there's one root, it's that.
        A γ–φ fluid's liquid root is its liquid, its vapour root the vapour
        model's.
        """
        from .points import props
        return props(self, T, P, z, root)

    def stability(self, T, P, z=None):
        """Whether each feed is stable as one phase at T (K) and P (Pa): a
        Stability, with tm and the phase that would appear. T, P and z
        broadcast as for props."""
        from .points import stability
        return stability(self, T, P, z)

    def flash_pt(self, T, P, z=None):
        """The PT flash at many points: a FlashResult, its arrays of the
        points' shape. T (K), P (Pa) and z broadcast as for props."""
        from .points import flash
        return flash(self, "pt", T, P, z)

    def flash_ph(self, P, H, z=None):
        """The flash at pressure P (Pa) and molar enthalpy H (J per mole of
        feed, on the basis Properties describes): it finds T. An H no
        temperature from 10 K to 10⁴ K reaches is Status.BAD_INPUT."""
        from .points import flash
        return flash(self, "ph", P, H, z)

    def flash_ps(self, P, S, z=None):
        """The flash at pressure P (Pa) and molar entropy S (J/(mol·K)): it
        finds T."""
        from .points import flash
        return flash(self, "ps", P, S, z)

    def flash_tv(self, T, V, z=None):
        """The flash at temperature T (K) and molar volume V (m³ per mole of
        feed): it finds P. It needs F(T, V, n), so a γ–φ fluid and IF97 water
        refuse it (BadArgument)."""
        from .points import flash
        return flash(self, "tv", T, V, z)

    def flash_uv(self, U, V, z=None):
        """The flash at molar internal energy U (J/mol) and molar volume V
        (m³/mol): it finds T and P. Refused as flash_tv is."""
        from .points import flash
        return flash(self, "uv", U, V, z)

    def flash_tvf(self, T, beta, z=None):
        """The flash at temperature T (K) and vapour fraction beta: it finds
        P. Both phases come back, even one with no moles at beta 0 or 1,
        whose composition is the incipient phase's."""
        from .points import flash
        return flash(self, "tvf", T, beta, z)

    def flash_pvf(self, P, beta, z=None):
        """The flash at pressure P (Pa) and vapour fraction beta: it finds T,
        with both phases as flash_tvf."""
        from .points import flash
        return flash(self, "pvf", P, beta, z)

    def bubble_p(self, T, z=None):
        """The bubble-point pressure at T: flash_tvf at beta 0, whose vapour is
        the first bubble's."""
        return self.flash_tvf(T, 0.0, z)

    def dew_p(self, T, z=None):
        """The dew-point pressure at T: flash_tvf at beta 1, whose liquid is
        the first drop's."""
        return self.flash_tvf(T, 1.0, z)

    def bubble_t(self, P, z=None):
        """The bubble-point temperature at P: flash_pvf at beta 0."""
        return self.flash_pvf(P, 0.0, z)

    def dew_t(self, P, z=None):
        """The dew-point temperature at P: flash_pvf at beta 1."""
        return self.flash_pvf(P, 1.0, z)

    def transport(self, T, P, z=None, *, phase="liquid"):
        """A phase's viscosity (Pa·s), thermal conductivity (W/(m·K)) and
        surface tension (N/m) at many points: a Transport of arrays, each
        value with its own status (M5b).

        T (K), P (Pa) and z broadcast as for props. phase is "liquid",
        "liquid2" or "vapor" (or a Phase): the phase at that label's volume
        root, the smallest volume for a liquid, the largest for a vapour,
        taken by the liquid's methods or the gas's. A cubic fluid's and a
        γ–φ fluid's are its compounds' correlations by mixing rules, water's
        IAPWS's (IF97's industrial forms for IF97).
        """
        from .points import transport
        return transport(self, T, P, z, phase)

    def psat(self, T, compound=None):
        """Vapour pressures (Pa) at temperatures T (K): a Saturation, with each
        compound's along a last axis, or one compound's (an index, name or
        CAS number). It's the fluid's equation and α for the compound alone,
        or IF97's saturation line (none below 273.15 K, BAD_INPUT); at or
        above its Tc there's none (Status.SUPERCRITICAL). A γ–φ fluid's
        compounds have none of the fluid's own (DataError)."""
        from .points import psat
        return psat(self, T, compound)

    def envelope(self, z=None, *, beta=1.0, p_start=1e5):
        """The phase envelope of the amounts z (normalised by their sum): its
        line of vapour fraction beta, by default the dew points, traced from
        p_start (Pa) through the critical point to the bubble points and back
        down. An Envelope of arrays; a compound z lacks is left out, its
        fractions 0. Needs two compounds in z at least (a pure fluid's is its
        saturation line: psat)."""
        from .envelopes import envelope
        return envelope(self, z, beta, p_start)

    def critical_points(self, z=None):
        """The critical points of the amounts z, every one above 0, by
        Heidemann and Khalil's criteria on the fluid's F(T, V, n): a list of
        CriticalPoint, possibly more than one, or none. LKP, IF97 and a γ–φ
        fluid have no F(T, V, n) (DataError): an envelope's criticals are
        where its K pass through 1."""
        from .envelopes import critical_points
        return critical_points(self, z)

    def binary_diagram(self, a, b, *, T=None, P=None):
        """Compounds a and b alone (each an index, name or CAS number), the
        others absent: their P–x–y diagram at the temperature T (K), or T–x–y
        at the pressure P (Pa), with its azeotropes. A BinaryDiagram, x and y
        a's."""
        from .envelopes import binary_diagram
        return binary_diagram(self, a, b, T, P)

    @property
    def handle(self):
        """The library's handle, while the fluid is open."""
        if not self._finalizer.alive:
            raise ValueError("the fluid is closed")
        return self._handle

    def close(self):
        """Free the fluid in the library. Closing it again does nothing."""
        self._finalizer()

    def __enter__(self):
        return self

    def __exit__(self, *exc):
        self.close()

    def __repr__(self):
        state = "" if self._finalizer.alive else ", closed"
        return f"Fluid({self.equation!r}, {self.names!r}{state})"
