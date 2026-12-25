# /// script
# requires-python = ">=3.10,<3.14"
# dependencies = ["thermo==0.6.1"]
# ///
"""M12 step 0 spike: thermo 0.6.1's PSRK, its own docstring's case.

    PYTHONIOENCODING=utf-8 uv run --python <python 3.13> spike/m12/psrk.py

thermo's PSRK class says it isn't complete: no fugacities. What it gives (the
mixture's a alpha by MHV1 on UNIFAC's PSRK table, and the volume roots) is
what step 7 can check against; ln phi comes from differentiating that by
mpmath instead.
"""
from thermo.eos_mix import PSRK
from thermo.unifac import PSRKIP, PSRKSG, UNIFAC

Tcs, Pcs, omegas, zs = [304.2, 507.4], [7.37646e6, 3.014419e6], [0.2252, 0.2975], [0.5, 0.5]
mc = [[-1.7039, 0.2515, 0.8252, 1.0], [2.9173, -1.4411, 1.1061, 1.0]]
T, P = 313.0, 1e6
ge = UNIFAC.from_subgroups(T=T, xs=zs, chemgroups=[{117: 1}, {1: 2, 2: 4}], subgroups=PSRKSG,
                           interaction_data=PSRKIP, version=0)
eos = PSRK(Tcs=Tcs, Pcs=Pcs, omegas=omegas, zs=zs, alpha_coeffs=mc, ge_model=ge, T=T, P=P)
print("PSRK CO2/n-hexane 313 K 1 MPa: phase", eos.phase, "a_alpha", repr(eos.a_alpha), "b", repr(eos.b))
for name in ("V_l", "V_g", "lnphis_l", "lnphis_g"):
    try:
        print(" ", name, repr(getattr(eos, name)))
    except Exception as e:
        print(" ", name, "->", type(e).__name__, str(e)[:80])
