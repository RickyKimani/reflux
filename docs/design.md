# Thermo design

## Everything is F(T, V, n)

Every thermodynamic model in reflux supplies one function, the reduced
residual Helmholtz energy

    F(T, V, n) = Aʳ(T, V, n) / RT        (V total volume, n mole numbers)

and its derivatives. That is the whole contract. It is the formulation of
Michelsen & Mollerup, *Thermodynamic Models: Fundamentals and Computational
Aspects*, and it's what modern open libraries such as teqp, Clapeyron.jl,
FeOs and thermopack use.

The textbook generic cubic (σ, ε, Ω, Ψ, α(Tr, ω)) describes only one family
of models. These are the ones it can't express, and where each fits here:

| Model | What it changes | Where it goes |
|---|---|---|
| PRSV, Twu, Mathias–Copeman | α has per-component parameters | a variant of `Alpha`, chosen per component (PRSV is done) |
| PRBS (Babalola–Susu) | the attractive term itself | its own `Model`, or a new cubic term |
| CPA | SRK plus a Wertheim association term; V is no longer a cubic root | `F = F_SRK + F_assoc`; the generic volume solver already handles it |
| CPC, PC-SAFT | sums of chain, dispersion and association terms | their own `Model`s |
| Péneloux volume shift | V → V + Σ nᵢcᵢ | a wrapper `Model` around any other one |

The `Model` interface is in [thermo/model.v](../thermo/model.v):

```v
pub interface Model {
	components() []Component
	min_volume(n []f64) f64                                 // packing limit, e.g. Σnᵢbᵢ
	volume_function(t f64, n []f64) VolumeFunction          // F at fixed T and n, as a function of V
	residual(t f64, v f64, n []f64) Residual                // F, F_V, F_VV, F_T, F_n
	residual2(t f64, v f64, n []f64) Residual2              // all of the above + every second derivative
}

pub interface VolumeFunction {
	at(v f64) VolumeDerivs  // F, F_V, F_VV: what the volume solver needs
	residual(v f64) Residual // the state at the root it found
}
```

There are three tiers so that each caller pays only for what it uses. The
composition Hessian in `residual2` costs O(nc²) and is needed only by Cp,
Newton flash and Jacobians.

**The volume solver's tier fixes T and n.** A volume root is found at fixed
T and n by iterating on V alone, ten or twenty steps. So `volume_function`
computes the parts that depend only on T and n once, and each step costs
only the terms in V: a cubic's A(T, n) = ΣΣ nᵢnⱼ(1 − kᵢⱼ)√(aᵢaⱼ) and
B(n) = Σ nᵢbᵢ, CPA's association strengths, SAFT's segment diameters. Its
`residual` then gives the state at the root without computing them again.
Until M3 step 10 this tier was `volume_derivs(t, v, n)`, which recomputed
every αᵢ(T) and the double sum on every step; the step-10 benchmarks found
the volume roots taking 88% of a PT flash. (That amends M1's D2.)
`thermo.volume_derivs(m, t, v, n)` remains, for one volume.

**A covolume at T** (M12's D3, as amended in step 12). Wong–Sandler's B
depends on T, so a model may implement the optional
`CovolumeAt { min_volume_at(t, n) f64 }`; `thermo.min_volume_at(m, t, n)`
asks it first and falls back to `min_volume(n)`. The volume solvers, Π's
step and the phase label, and the TV flash take it; a covolume that isn't
a positive finite number is no state at T. No other model has it, so their
paths are unchanged.

### Properties from F

Everything else is derived once, in model-independent code
([thermo/properties.v](../thermo/properties.v)), following Michelsen &
Mollerup chapter 2. n is Σnᵢ. Residual properties are on the (T, P) basis,
Mʳ = M − Mⁱᵍ at the same T, P and n, and they're extensive.

| Property | From F |
|---|---|
| P | RT(n/V − F_V) |
| (∂P/∂V)_T,n | −RT(F_VV + n/V²) |
| (∂P/∂T)_V,n | P/T − RT·F_TV |
| (∂P/∂nᵢ)_T,V | RT(1/V − F_Vnᵢ) |
| V̄ᵢ | −(∂P/∂nᵢ)/(∂P/∂V) |
| ln φᵢ | F_nᵢ − ln Z |
| (∂ln φᵢ/∂T)_P,n | F_Tnᵢ + 1/T − V̄ᵢ(∂P/∂T)/RT |
| (∂ln φᵢ/∂P)_T,n | V̄ᵢ/RT − 1/P |
| n(∂ln φᵢ/∂nⱼ)_T,P | n·F_nᵢnⱼ + 1 + n(∂P/∂nᵢ)(∂P/∂nⱼ)/(RT·∂P/∂V) |
| Gʳ/RT | F + n(Z − 1) − n ln Z  (= Σ nᵢ ln φᵢ) |
| Hʳ | −RT²F_T + PV − nRT |
| Sʳ | −RT F_T − R F + nR ln Z |
| Uʳ | −RT²F_T |
| Aʳ | Uʳ − TSʳ = RT(F − n ln Z) |
| Cvʳ | −RT(T·F_TT + 2F_T) |
| Cpʳ | Cvʳ − T(∂P/∂T)²/(∂P/∂V) − nR |

The n·∂ln φᵢ/∂nⱼ matrix is symmetric, and Gibbs–Duhem makes each of its
columns sum to zero when weighted by nᵢ. Both are tested.

### Ideal gas, reference state and total properties

`Model` is purely residual. Total properties come from a `Fluid`
([thermo/fluid.v](../thermo/fluid.v)), which pairs a phase model (below)
with each component's `IdealGas` data ([thermo/ideal.v](../thermo/ideal.v)).

**Reference state:** elements in their standard states at T° = 298.15 K
and P° = 1 bar. For component i:

    Hᵢⁱᵍ(T) = ΔH°f,i + ∫_T°^T Cp,i dT
    Sᵢⁱᵍ(T, P) = S°ᵢ + ∫_T°^T Cp,i/T dT − R ln(P/P°)

**R** here and everywhere is `quantity.molar_gas_constant`, N_A·k_B =
8.31446261815324 J/(mol·K), the 2019 SI's exact value and the double
nearest it. reflux has one R: `thermo.r_gas`, `activity.r_gas`,
`kinetics.gas_constant` and an expression's `R` are that constant, and a
test holds them so (`fit/gas_constant_test.v`).

With this convention a reactor's energy balance needs no separate heat of
reaction. ΔH°f and S° are Options; if either is missing, `Props.absolute`
is false. Differences between states of the same composition are still
correct then.

**Cp forms** (`CpForm` sum type), each with closed-form integrals:

| Form | Cp | ∫Cp dT | ∫Cp/T dT |
|---|---|---|---|
| `Polynomial` | Σ cₖTᵖᵏ | Σ cₖTᵖᵏ⁺¹/(pₖ+1); ln T when pₖ = −1 | Σ cₖTᵖᵏ/pₖ; ln T when pₖ = 0 |
| `AlyLee` (DIPPR 107) | A + B(x/sinh x)² + D(y/cosh y)², x = C/T, y = E/T | AT + BC·coth x − DE·tanh y | A ln T + B(x coth x − ln sinh x) − D(y tanh y − ln cosh y) |
| `PlanckEinstein` (M5a) | a + Σ cᵢE(uᵢ), uᵢ = θᵢ/T, E(u) = u²eᵘ/(eᵘ − 1)² | aT + Σ cᵢθᵢ/(e^uᵢ − 1) | a ln T + Σ cᵢ[uᵢ/(e^uᵢ − 1) − ln(1 − e^(−uᵢ))] |

sinh and cosh overflow above about 710, which C/T reaches at low T. The
Aly–Lee terms are therefore written in terms of e^(−x), and ln cosh x uses
log1p(2 sinh²(x/2)) for small x, where cosh x is too close to 1.

The Planck–Einstein terms are the multiparameter equations' ideal parts
(IAPWS-95's five, GERG-2008's). Aly–Lee's sinh term is one of them:
(x/sinh x)² = E(2x), so it's c = B, θ = 2C, and the tests hold the two to
each other. E is written u²e^(−u)/(1 − e^(−u))², and the integrals with
expm1 and log1p, so that a large u underflows to 0 and a small one keeps
its digits.

**Totals** for a state (T, P, V, n), with xᵢ = nᵢ/n and m = Σ nᵢMᵢ:

| | |
|---|---|
| H | Σ nᵢHᵢⁱᵍ + Hʳ |
| S | Σ nᵢ(Sᵢⁱᵍ − R ln xᵢ) + Sʳ |
| G, U, A | H − TS, H − PV, U − TS |
| Cp | Σ nᵢCp,i + Cpʳ |
| Cv | Σ nᵢCp,i − nR + Cvʳ |
| speed of sound | w² = −(V²/m)·(Cp/Cv)·(∂P/∂V)_T |
| Joule–Thomson | μ_JT = [T(∂V/∂T)_P − V]/Cp, with (∂V/∂T)_P = −(∂P/∂T)_V/(∂P/∂V)_T |

μ_JT does *not* go to zero at zero pressure. It tends to (T·dB/dT − B)/Cp,
where B is the second virial coefficient, which is why the low-pressure test
checks only Cp − Cv and w.

## The phase seam

Everything above is how an equation of state gives a phase. A γ–φ liquid
gives one with no F at all, so the flash asks for less than a `Model`
(M6's D3, [thermo/phases.v](../thermo/phases.v)): a **`PhaseModel`**, a
phase at (T, P, n).

| A phase model gives | A Helmholtz model's (`VolumeRoots`) |
|---|---|
| `components()` | the model's |
| `phase(T, P, n, root)`: V, Z and ln φᵢ of the liquid-like, the vapour-like or the phase of lower G | `solve_tp`'s volume root |
| `ln_phi_derivs(state)`: ∂ln φᵢ/∂T, ∂ln φᵢ/∂P, n·∂ln φᵢ/∂nⱼ, or why there are none | from F's second derivatives |
| `phase_label(state)` | Π, with the four-covolume rule |
| `phase_residual(state)`: Hʳ, Sʳ, Cpʳ, Cvʳ, (∂V/∂T)_P, (∂P/∂V)_T, each NaN where there's none | one `residual2` |

A phase's mass density is Σ nᵢMᵢ/V, of its state and the components' molar
masses. `thermo.by_roots(model)` puts a `Model` behind the seam, and each of
its methods gives the function's bits. `new_fluid` takes a `Model` and does
so itself; `new_phase_fluid` takes any phase model.

**What works in F(T, V, n) itself** stays on `Model`: the TV and UV
flashes, the reactors, `equilibrium`, Psat, and a fit of a cubic's kᵢⱼ.
Each takes it from `Fluid.helmholtz()`, which gives the model behind the
roots, or a `NoHelmholtzError` saying why a fluid has none.

Since a residual can be NaN, a PH or PS flash takes an energy balance for
met only when |r| ≤ etol holds, which a NaN fails, and never when |r| > etol
doesn't, which a NaN passes. Without that, Brent closes in on the edge of
where the NaN begins, as on a change of sign, and the flash returned it.

**A workspace for one flash** (M6 step 5). A model is immutable and shared,
yet a γ–φ liquid's Pˢᵃᵗ, Vᴸ, φˢᵃᵗ and τ depend on T alone, and a flash asks
for many phases at one T. A model that keeps them is also a
`thermo.Scoped`, whose `scoped()` is a copy with a workspace of its own;
`thermo.for_one_thread(m)` is that copy, or m, and every flash calls it
first. The seam itself is unchanged, as M8's `Warm` is optional to a unit.
A copy gives the bits of a model that makes its own each call.

**`numeric.newton` passes on why a system can't be evaluated** at its
start: "the system cannot be evaluated at x0" is followed by the system's
own error, or by the residual or Jacobian entry that wasn't finite. A
phase model's refusal there reaches the caller with its reason (M6 step 6).

## Finding the volume

`solve_tp` doesn't solve a polynomial, because CPA and SAFT don't have one.
It runs two safeguarded Newton iterations:

- **Liquid:** in V, starting just above the packing limit and moving right.
  P(V) is convex there, so the iteration can't overshoot.
- **Vapor:** in ρ = n/V, starting from the ideal gas (capped at half the
  packing limit). P(ρ) is concave there.

Steps are limited so that neither iteration can jump over the van der Waals
loop onto the other branch. Each returns `none` (a V Option) when its branch
doesn't reach the requested pressure. For cubics the tests check both
against the polynomial roots from `Cubic.z_roots`, over a grid of T and P.

**A model that knows its branches** (M5a's D7) says so through the
optional interface `Branches`, as a unit can be `Warm`. Its `branches(T,
n)` gives a `split`, a volume between the two branches, and `no_state`, an
isotherm outside the model's range; `fix` reads them once per (T, n). Then:

- the vapour iteration returns `none` once an iterate is denser than
  n/split;
- the liquid iteration returns `none` once an iterate is larger than split;
- with `no_state`, both return `none`;
- `phase_label` labels a single phase by its branch, below the split
  liquid and above it vapour ("Phase identification").

IAPWS-95 needs them. Inside its dome its isotherms have spurious loops whose
roots are mechanically stable with Gibbs energies up to 1e19 RT below the
real phase's (910 of 2,508 states in M5a's step-0 grid), so the root of
least Gibbs energy over all roots would be a phantom; the branches decide.
Its ideal-gas start at 300 K and 42 MPa lies inside the dome, where Newton
found such a root just above ρc. And near Tc its metastable windows are
narrower than one Newton step (0.07% of P at 646 K). A split at ρc catches
both: the spinodal's vapour side lies below ρc and its liquid side above.
Between the vapour's spinodal and ρc, P rises only where it's hugely
negative (to 600 K) or at pressures the ideal-gas start doesn't reach (625
to 640 K), so the vapour iteration needs no start of its own (M5a step 2).
A cubic has no `Branches`, so its paths don't change.

**A liquid iteration that never reaches p.** A cubic's P → ∞ at its
covolume, so halving towards it always finds P > p. A model whose P stays
finite at `min_volume`, IAPWS-95's, may not: then there's no liquid root,
rather than one converged onto vmin by the clamped steps.

**A compound alone** (`thermo.pure_of(m, j)`, M12 step 14): F(T, V, [n])
is the model's F(T, V, n·eⱼ), its n-derivatives the model's jth (F_n's
jth, F_Vn's, F_Tn's, F_nn's jj), and its covolume and branch limits the
model's at n·eⱼ. A cubic's compound alone is a new cubic of that compound
with its α instead, which keeps M10a's bits. The C API's vapour pressure
(`reflux_psat`) takes the compound alone by successive substitution, below,
and where that fails, near Tc above all, `envelope.saturation_pressure`.

**Saturation** (`saturation_pressure`, successive substitution P ← P·φᴸ/φⱽ
from Edmister's start): a pressure with no liquid root is too low, and one
with no vapour root too high. It steps by 1.1 and 0.9 until both roots
exist, and once it has seen both a too-low and a too-high pressure it tries
their geometric mean instead (M5a's D7), which finds a window of
metastability however narrow: IAPWS-95's at 647.0959 K, 0.1 mK below Tc.

**Near a critical point** the iterations stop on the residual instead. At
(Tc, Pc), P(V) − p has a triple root: dP/dV and d²P/dV² vanish there too.
Newton then converges only linearly, and rounding limits V to about ε^(1/3),
roughly 1e-5 relative. Close to the critical point dP/dV is merely tiny,
with the same effect. So once |P − p| is down to a few rounding errors of
P's own terms, 16ε·RT(n/V + |F_V|), and the Newton step still isn't below
1e-12, the volume is as converged as it can get and is returned. Elsewhere
the step test is met first, and nothing changes. M3 found this: before it,
the solver failed on 276 of 528 requests within 1e-6 of a pure component's
Tc and 1e-8 of its Pc. At the critical point itself, the liquid iteration
now stops just below Vc and the vapour one just above.

**A cubic's workspace** (M8 step 7). `solve_tp` allocates 944 bytes a call
on a five-component cubic: 704 for the volume function, its √aᵢ arrays and
the struct boxed as an interface, and 240 for the state's n and ln φ. A
reactor reads its phase about twenty times an integration step, so a
study of the owner's PFR allocated 11.8 MB a point, and threads waited on
the collector's lock. `Cubic.work()` keeps √aᵢ and ∂√aᵢ/∂T at the last T,
Aᵢ, ln φ, and one volume function, boxed once, which each call moves to
its composition in place. It does `solve_tp`'s arithmetic in `solve_tp`'s
order, `attraction`, `fix`, the volume solvers and `state_at`'s ∂F/∂nᵢ − ln Z
term by term, so it gives `solve_tp`'s bits, and allocates nothing. A
workspace is mutable: one per thread, one per reactor's calculation.

## Phase identification

`thermo.pip` ([thermo/phase.v](../thermo/phase.v)) is the phase
identification parameter of Venkatarathnam and Oellrich (2011):

    Π = V·[(∂²P/∂T∂V)/(∂P/∂T) − (∂²P/∂V²)/(∂P/∂V)]

`phase_label` calls a single phase liquid when Π > 1 and vapour otherwise,
as Caleb Bell's `thermo` does, but for a phase more than four covolumes
large, less dense than its critical density, which is vapour whatever Π
says (amended in M9 step 9). It needs no saturation curve or critical
point, so it works for any mixture, supercritical ones included.

**Why the covolumes.** At low density

    Π ≈ 1 + (B − T·dB/dT)/V,

B the second virial coefficient, and B − T·dB/dT is above zero for a gas
above its Joule–Thomson inversion temperature at zero pressure: hydrogen's
is about 200 K, nitrogen's 620 K, methane's 950 K. So Π alone calls such a
gas liquid however dilute, and M9's reformer gas at 1000 K came out of the
flash a liquid, which a drum would have sent out of its liquid port. A
cubic's critical volume is 3 (van der Waals) to 3.95 (Peng–Robinson)
covolumes, and Kay's rule on the components' is the mixture's covolume times
the same ratio, so four covolumes is less dense than the pseudo-critical
density on any cubic: no liquid is that dilute. Of M3's 1,327 fixture roots,
17 supercritical ones, 1.3 to 2.5 times their Tc with Π from 1.004 to 1.17,
are vapour where `thermo` calls them liquid; every other label is
`thermo`'s.

**A model with `Branches`** is labelled by them where it has a split (M5a's
D7, as amended in step 2): below the split liquid, above it vapour. Π fails
water near its density maximum, where (∂P/∂T)_V passes through zero: it's
−130 for liquid water at 280 K and 1 bar, −7 at 300 K, 4.6 at 350 K. Above
Tc there's no split, and the covolumes and Π decide as for any model.

∂P/∂V and ∂P/∂T are analytic. The second derivatives are third derivatives
of F, which the `Model` contract doesn't have, so they're central
differences of the analytic first ones (D6). ∂²P/∂V² is differenced in V,
with a step of 1e-5·(V − V_min) so that a liquid squeezed against its
covolume still gets a small enough step. ∂²P/∂T∂V is differenced in T, with
a step of 1e-5·T, as the T-derivative of ∂P/∂V. Π then agrees with
`thermo`'s analytic value to about 5e-9.

At a pure component's exact critical point ∂P/∂V and ∂²P/∂V² are both zero,
so Π is 0/0 and no label means anything. In a two-phase split the flash
labels by mass density instead, the less dense phase being the vapour,
because Π can call both phases liquid-like. (`thermo` then calls both
liquids.)

## Derivatives

Each model writes its derivatives analytically. The tests make that safe:

- every first and second derivative is compared against central finite
  differences;
- Euler's theorem: F is homogeneous of degree 1 in (V, n), so
  F = V·F_V + Σ nᵢ·F_nᵢ. Its derivatives in V and nᵢ are homogeneous of
  degree 0, and F_T of degree 1, which gives three more identities:
  V·F_VV + Σ nᵢF_Vnᵢ = 0, V·F_Vnᵢ + Σⱼ nⱼF_nᵢnⱼ = 0, and
  V·F_TV + Σ nᵢF_Tnᵢ = F_T;
- Σ nᵢ ln φᵢ = Gʳ/RT.

**Why not automatic differentiation?** It's the modern choice (teqp and
Clapeyron.jl use it), but in V operator overloading only works between
operands of the same type, so `2.0 * x` doesn't compile when `x` is a dual
number. Model code written over a generic number type would be cluttered with
conversions. If V lifts that restriction this is worth revisiting.
Complex-step differentiation (V has `math.complex`) is a cheap way to
double-check analytic derivatives in the meantime.

## Second derivatives of the cubic

These follow Michelsen & Mollerup's structure. The code in
[thermo/cubic.v](../thermo/cubic.v) uses the same names.

The cubic's F is built from two functions of (V, B) and one of (T, n):

    F = −n·g(V, B) − D(T, n)/(RT) · f(V, B)
    g = ln(1 − B/V)
    f = ln(d₁/d₂) / (B(δ₁ − δ₂)),  d₁ = V + δ₁B,  d₂ = V + δ₂B
    D = A = ΣᵢΣⱼ nᵢnⱼ(1 − kᵢⱼ)·sᵢsⱼ,  sᵢ = √aᵢ(T),  B = Σ nᵢbᵢ

When δ₁ = δ₂ = δ, f takes its limit 1/(V + δB). Van der Waals is δ = 0.

**g and f.** Every needed derivative has a closed form:

| | g | f |
|---|---|---|
| ∂/∂V | 1/(V−B) − 1/V | −1/(d₁d₂) |
| ∂²/∂V² | 1/V² − 1/(V−B)² | (d₁ + d₂)/(d₁²d₂²) |
| ∂/∂B | −1/(V−B) | −(f + V·f_V)/B |
| ∂²/∂B∂V | 1/(V−B)² | (δ₁d₂ + δ₂d₁)/(d₁²d₂²) |
| ∂²/∂B² | −1/(V−B)² | −(2f_B + V·f_BV)/B |

The two f_B entries come from homogeneity: f is of degree −1 in (V, B), and
f_B of degree −2. The general formulas are also correct in the limit
δ₁ = δ₂.

**D.** With qᵢ = Σⱼ(1 − kᵢⱼ)sⱼnⱼ and rᵢ = Σⱼ(1 − kᵢⱼ)s′ⱼnⱼ, where a prime
is d/dT:

| | |
|---|---|
| D | Σᵢ nᵢsᵢqᵢ |
| Dᵢ = ∂D/∂nᵢ | 2sᵢqᵢ |
| Dᵢⱼ | 2(1 − kᵢⱼ)sᵢsⱼ |
| D_T | 2Σᵢ nᵢs′ᵢqᵢ |
| D_iT | 2(s′ᵢqᵢ + sᵢrᵢ) |
| D_TT | 2Σᵢ nᵢ(s″ᵢqᵢ + s′ᵢrᵢ) |

The symmetric forms need kᵢⱼ = kⱼᵢ, which `new_cubic` enforces. Since
sᵢ = √a_c,i·√αᵢ(Tr), the s derivatives come from the square root of α,
with no division:

    s′ = √a_c·(√α)′/Tc,   s″ = √a_c·(√α)″/Tc²

where the primes on √α are taken with respect to Tr (`Alpha.root`; see
"Through the Soave zero" below).

**F.** Writing RT for R·T:

| | |
|---|---|
| F_V | −n·g_V − D/RT·f_V |
| F_VV | −n·g_VV − D/RT·f_VV |
| F_T | −f/RT·(D_T − D/T) |
| F_TV | −f_V/RT·(D_T − D/T) |
| F_TT | −f/RT·(D_TT − 2D_T/T + 2D/T²) |
| F_nᵢ | −g − n·g_B·bᵢ − f·Dᵢ/RT − D/RT·f_B·bᵢ |
| F_Vnᵢ | −g_V − n·g_BV·bᵢ − f_V·Dᵢ/RT − D/RT·f_BV·bᵢ |
| F_Tnᵢ | −f/RT·(D_iT − Dᵢ/T) − f_B·bᵢ/RT·(D_T − D/T) |
| F_nᵢnⱼ | −g_B(bᵢ + bⱼ) − n·g_BB·bᵢbⱼ − [Dᵢⱼ·f + f_B(Dᵢbⱼ + Dⱼbᵢ) + D·f_BB·bᵢbⱼ]/RT |

F_TT comes from d²(D/T)/dT² = D_TT/T − 2D_T/T² + 2D/T³. F_nᵢnⱼ is
visibly symmetric in i and j.

**α.** Each α function returns α, α′ and α″ in Tr. For the Soave form
α = k², with k = 1 + m(1 − √Tr):

    α′ = 2k·k′,   α″ = 2k′² + 2k·k″,   k′ = −m/(2√Tr),   k″ = m/(4·Tr^1.5)

PRSV is the same, with m replaced by κ(Tr) = κ₀ + κ₁h, h = (1 + √Tr)(0.7 − Tr):

    k′ = κ′u + κu′,   k″ = κ″u + 2κ′u′ + κu″,   u = 1 − √Tr
    h′ = (0.7 − Tr)/(2√Tr) − (1 + √Tr),   h″ = −1/√Tr − (0.7 − Tr)/(4·Tr^1.5)

**Twu (1991):** α = Tr^(N(M−1))·exp(L(1 − Tr^(NM))). This is easiest
through ln α:

    (ln α)′ = N(M−1)/Tr − L·NM·Tr^(NM−1)
    (ln α)″ = −N(M−1)/Tr² − L·NM(NM−1)·Tr^(NM−2)
    α′ = α·(ln α)′,   α″ = α·[(ln α)″ + (ln α)′²]

**Mathias–Copeman (1983):** α = k², with k = 1 + c₁u + c₂u² + c₃u³ and
u = 1 − √Tr, so k′ = k_u·u′ and k″ = k_uu·u′² + k_u·u″. Above Tc the
default (`truncated`) keeps only c₁, as in the original paper and in
`thermo`. At Tr = 1, u = 0, so α and α′ are continuous, but α″ drops by
exactly c₂, and Cp steps with it. `truncated: false` gives the smooth form.

**Through the Soave zero.** At Tr = (1 + 1/m)² the Soave form reaches
k = 0, so α = 0. With PR that's about 1,400 K for nitrogen and 2,400 K for
methane, so a furnace or a reformer gets there. Building s as √(a_c·α) and
dividing by it for s′ and s″ would give 0/0 at that point. So each α
function also returns its square root, `Alpha.root`. For the forms written
as α = k² (Soave, PRSV, Mathias–Copeman) that's k itself, signed, and

    s = √a_c·k,   s′ = √a_c·k′/Tc,   s″ = √a_c·k″/Tc²,

with no division at all. The other forms take √α directly: Tr^(−1/4) for
1/√Tr, and exp(½ ln α) for Twu, with (√α)′ = √α·½(ln α)′.

Past the zero k is negative and α = k² rises again, as the published form
does, and a pure component is unchanged. A mixture's cross term
(1 − kᵢⱼ)sᵢsⱼ turns negative while only one of the pair has passed its
zero. Taking |k| instead, as `thermo` does, would put a kink in a(T) and a
step in Hʳ at the zero; the signed root keeps everything smooth. Neither is
physical: Soave's α isn't meant for such Tr. The Twu α, which stays positive
and keeps falling, is the one to use for components that far above their
Tc.

## Volume shift

`Translated` ([thermo/translated.v](../thermo/translated.v)) wraps any
`Model`. With C = Σ nᵢcᵢ and W = V + C, it is the inner model evaluated at
W:

    F′(T, V, n) = F(T, W, n) + n·ln(V/W),   so   P′(T, V, n) = P(T, W, n)

In the derivatives below, F and its subscripts are the inner model's at
(T, W, n). Because ∂W/∂nᵢ = cᵢ, each n-derivative picks up a V-derivative:

| | |
|---|---|
| F′_V | F_V + n/V − n/W |
| F′_VV | F_VV − n/V² + n/W² |
| F′_T, F′_TT, F′_TV | F_T, F_TT, F_TV |
| F′_nᵢ | F_nᵢ + cᵢF_V + ln(V/W) − n·cᵢ/W |
| F′_Vnᵢ | F_Vnᵢ + cᵢF_VV + 1/V − 1/W + n·cᵢ/W² |
| F′_Tnᵢ | F_Tnᵢ + cᵢF_TV |
| F′_nᵢnⱼ | F_nᵢnⱼ + cⱼF_Vnᵢ + cᵢF_Vnⱼ + cᵢcⱼF_VV − (cᵢ + cⱼ)/W + n·cᵢcⱼ/W² |

What follows, and is tested:

- V′ = V − C at the same (T, P), and ln φ′ᵢ = ln φᵢ − cᵢP/RT;
- so Psat and phase splits don't change;
- G′ʳ = Gʳ − PC, H′ʳ = Hʳ − PC, and Sʳ and Cpʳ are unchanged (for constant
  c);
- the packing limit moves to B − C, which is why `translate` rejects any
  cᵢ ≥ bᵢ.

## IAPWS-95

`water.iapws95()` ([water/iapws95.v](../water/iapws95.v), M5a) is the IAPWS
Formulation 1995 for water (IAPWS R6-95(2018); Wagner and Pruß, 2002) as a
`Model`, one component. Its coefficients are its release's Tables 1 and 2,
transcribed in [water/coefficients.v](../water/coefficients.v).

**The release's form:** f/RT = φ°(τ, δ) + φʳ(τ, δ), τ = Tc/T, δ = ρ/ρc,
Tc = 647.096 K, ρc = 322 kg/m³, R = 0.46151805 kJ/(kg·K). With M =
18.015268 g/mol (IAPWS G5-01), ρc = 17,873.7 mol/m³ and R₉₅ = 8.314371
J/(mol·K), which the release requires: its coefficients were fitted with
it. reflux's R is 1.1e-5 larger.

**As a Model** (D3, D4), with k = R₉₅/R:

    F(T, V, n) = n·ψ,   ψ = k·φʳ(τ, δ) + (k − 1)·ln δ,   δ = n/(Vρc)

The second term makes P = RT(n/V − F_V) = ρR₉₅T(1 + δφʳ_δ), the
release's. With ψ's derivatives (ψ_δ = kφʳ_δ + (k − 1)/δ, ψ_δδ = kφʳ_δδ −
(k − 1)/δ², and k times φʳ's for the rest):

| | |
|---|---|
| F_V | −(nδ/V)·ψ_δ |
| F_VV | (n/V²)(2δψ_δ + δ²ψ_δδ) |
| F_T | −(nτ/T)·ψ_τ |
| F_TT | (n/T²)(τ²ψ_ττ + 2τψ_τ) |
| F_TV | (nδτ/(VT))·ψ_δτ |
| F_n | ψ + δψ_δ |
| F_Vn | −(δ/V)(2ψ_δ + δψ_δδ) |
| F_Tn | −(τ/T)(ψ_τ + δψ_δτ) |
| F_nn | (δ/n)(2ψ_δ + δψ_δδ) |

**The ideal part** (D5) is a `PlanckEinstein` Cp: a = R + R₉₅·n₃°,
cᵢ = R₉₅·nᵢ°, θᵢ = γᵢ°·Tc, from Eq. (5)'s φ° = ln δ + n₁° + n₂°τ + n₃° ln τ +
Σ nᵢ° ln(1 − e^(−γᵢ°τ)), whose Cp/R₉₅ is 1 + n₃° + Σ nᵢ°E(γᵢ°τ). The R − R₉₅
in a makes the ideal gas's Cv IAPWS-95's. With it and F's ln δ term, the
total Helmholtz energy is the release's but for a term linear in T, so every
property at (T, ρ) is the release's, and h, u and s differ from its by
constants (D6):

    h_reflux − h_IAPWS = Δh₀,   s_reflux − s_IAPWS = Δs₀

`water.reference_offsets` takes them at Table 6's state, by `props95`, the
release's Table 3 on its own reference (u = s = 0 for the triple point's
liquid). With water's ΔH°f = −241.814 kJ/mol and S° = 188.724 J/(mol·K),
they're −287,716.6 J/mol and 63.1939 J/(mol·K), the same over Table 7's
states to 3e-14. The cost of D4: ln φ tends to (k − 1) ln δ, not 0, at zero
density, 7e-5 at 1 bar; it cancels between water's own phases.

**φʳ's derivatives** are Table 5's, in closed form, with two changes for
their digits:

- the exponential terms' φ_δδ has its factor d − 1 − cδᶜ as it stands;
  written (d − cδᶜ) − 1 it cancels at low density;
- the non-analytic terms' ∂²Δ/∂δ² divides ∂Δ/∂δ by δ − 1, 0/0 at δ = 1.
  With d₂ = (δ − 1)² and q = d₂^(1/(2β) − 1), ∂Δ/∂δ = (δ − 1)·g with
  g = Aθ(2/β)q + 2Ba·d₂^(a−1), and

      ∂²Δ/∂δ² = g + 4Ba(a − 1)d₂^(a−1) + 2(A/β)²·d₂q² + Aθ(4/β)(1/(2β) − 1)·q

  every power positive: finite, and 0 at δ = 1 (D8).

At (Tc, ρc) itself Δ = 0. The non-analytic terms and their first
derivatives take their limits, 0, as do their parts of φʳ_δδ and φʳ_δτ;
φʳ_ττ diverges as Δ^(b−1), so it's −∞ by the sign of the term of smaller b
(n₅₅ < 0, b = 0.85): Cv and Cp are infinite there, IAPWS-95's own limit.
Table 3's w is 0 there to rounding; `Fluid.props`' is NaN, its Cp/Cv being
∞/∞ (D8, as amended in step 1), since its formula is the cubics'.

**Its branches** (D7, "Finding the volume" above): `min_volume` is at δ = 4,
where P is 1.16 GPa or more at every T from 251 K and four such volumes are
1/ρc, the volume `phase_label` takes for a critical one; below Tc the split
is n/ρc. Below 251.165 K, the melting
curve's lowest point, it has no state (`no_state`): the release's range
starts at the melting curve, its liquid's extrapolation below it has an H
that falls as T rises (at 562 MPa, H at 215.7 K is above H at 273.16 K), and
its gas is endorsed there only below the sublimation curve, which M5a
doesn't have; a UV flash found a vapour at 233.8 K and 522 Pa with the U and
V of a two-phase state at 273.16 K.

## IAPWS-IF97

`water.if97` ([water/if97/](../water/if97), M5a's steps 3 and 4) is the
industrial formulation (IAPWS R7-97(2012); Wagner et al., 2000) with its
two region-3 supplements, SR3-03(2014) and SR5-05(2016), as steam-table
functions (D9). Everything is per kg in SI, with IF97's own R = 461.526
J/(kg·K), on IAPWS's reference: u = s = 0 for the triple point's liquid, so
that its h there is 0.611783 J/kg. Its 1,555 coefficients are its releases'
tables, read from their PDFs by [tools/extract_if97.py](../tools/extract_if97.py)
into `coefficients.v`, `coefficients_sr3.v` and `coefficients_sr5.v` (D10).

**The basic equations** ([basic.v](../water/if97/basic.v)), each as
published, with no range check:

| Region | Equation | Reduced by |
|---|---|---|
| 1, the liquid | γ = g/RT = Σ nᵢ(7.1 − π)^Iᵢ(τ − 1.222)^Jᵢ, 34 terms | p* = 16.53 MPa, T* = 1386 K |
| 2, the vapour | γ = ln π + Σ nᵢ°τ^Jᵢ° + Σ nᵢπ^Iᵢ(τ − 0.5)^Jᵢ, 9 + 43 terms | 1 MPa, 540 K |
| 2, metastable vapour | as 2, with n₁°, n₂° of Table 10's footnote and 13 residual terms | 1 MPa, 540 K |
| 3, near-critical | φ = f/RT = n₁ ln δ + Σ nᵢδ^Iᵢτ^Jᵢ, 1 + 39 terms | ρc = 322 kg/m³, Tc |
| 5, high temperature | γ = ln π + Σ nᵢ°τ^Jᵢ° + Σ nᵢπ^Iᵢτ^Jᵢ, 6 + 6 terms | 1 MPa, 1000 K |

τ = T*/T and π = p/p* (δ = ρ/ρ*). Properties by the releases' Tables 3, 12,
31 and 39. Regions 2 and 5 use the split forms, v = (RT/p)(1 + πγʳ_π) and
the like, which keep low pressure's digits. Each power is an integer's, by
repeated squaring (SR5-05's c = ½ and d = ¼ as powers of √ and ⁴√).

**Region 4 and the boundaries** ([if97.v](../water/if97/if97.v)): ps(T) and
Ts(p) by Eqs. (30) and (31), exact inverses in closed form; B23,
p = n₁ + n₂T + n₃T² (MPa, K) and its inverse; B2bc in (p, h), the same form.

**The backward equations** ([backward.v](../water/if97/backward.v)), as
published, each within its release's tolerance of the basic equation:

| Equation | Form | Reduced by |
|---|---|---|
| T₁(p, h), T₁(p, s) | θ = Σ nᵢπ^Iᵢ(η + 1)^Jᵢ, Σ nᵢπ^Iᵢ(σ + 2)^Jᵢ | h* = 2500 kJ/kg, s* = 1 kJ/(kg·K) |
| T₂(p, h): 2a, 2b, 2c | Σ nᵢπ^Iᵢ(η − 2.1)^Jᵢ, Σ nᵢ(π − 2)^Iᵢ(η − 2.6)^Jᵢ, Σ nᵢ(π + 25)^Iᵢ(η − 1.8)^Jᵢ | h* = 2000 kJ/kg; 2a to 4 MPa, 2b/2c by B2bc |
| T₂(p, s): 2a, 2b, 2c | Σ nᵢπ^Iᵢ(σ − 2)^Jᵢ (Iᵢ quarters), Σ nᵢπ^Iᵢ(10 − σ)^Jᵢ, Σ nᵢπ^Iᵢ(2 − σ)^Jᵢ | s* = 2, 0.7853, 2.9251; 2b/2c at 5.85 kJ/(kg·K) |
| h3ab(p) | η = n₁ + n₂π + n₃π² + n₄π³ | 1 MPa, 1 kJ/kg |
| T₃(p, h): 3a, 3b | Σ nᵢ(π + 0.240)^Iᵢ(η − 0.615)^Jᵢ, Σ nᵢ(π + 0.298)^Iᵢ(η − 0.720)^Jᵢ | p* = 100 MPa; 760 K, 2300 kJ/kg; 860 K, 2800 kJ/kg |
| v₃(p, h): 3a, 3b | Σ nᵢ(π + 0.128)^Iᵢ(η − 0.727)^Jᵢ, Σ nᵢ(π + 0.0661)^Iᵢ(η − 0.720)^Jᵢ | 0.0028 m³/kg, 2100 kJ/kg; 0.0088, 2800 |
| T₃(p, s): 3a, 3b | Σ nᵢ(π + 0.240)^Iᵢ(σ − 0.703)^Jᵢ, Σ nᵢ(π + 0.760)^Iᵢ(σ − 0.818)^Jᵢ | 760 K, 4.4; 860 K, 5.3 kJ/(kg·K); split at s_c |
| v₃(p, s): 3a, 3b | Σ nᵢ(π + 0.187)^Iᵢ(σ − 0.755)^Jᵢ, Σ nᵢ(π + 0.298)^Iᵢ(σ − 0.816)^Jᵢ | 0.0028, 4.4; 0.0088, 5.3 |
| p3sat(h), p3sat(s) | π = Σ nᵢ(η − 1.02)^Iᵢ(η − 0.608)^Jᵢ, Σ nᵢ(σ − 1.03)^Iᵢ(σ − 0.699)^Jᵢ | 22 MPa; 2600 kJ/kg, 5.2 kJ/(kg·K) |

with s_c = 4.41202148223476 kJ/(kg·K), and SR5-05's v(p, T)
([region3_v.v](../water/if97/region3_v.v)): v/v* = [Σ nᵢ((π − a)^c)^Iᵢ((θ −
b)^d)^Jᵢ]^e in 25 subregions and v/v* = exp Σ nᵢ(π − a)^Iᵢ(θ − b)^Jᵢ in 3n,
each subregion's v*, p*, T*, a, b, c, d and e from Tables 4 and 12, the
subregion by Tables 2 and 10 from the boundaries T = Σ nᵢπ^Iᵢ (Eq. 1),
T = Σ nᵢ(ln π)^Iᵢ (Eq. 2: T3ab, T3op, T3wx) and T3ef = 3.727888004(π −
22.064) + 647.096 K. Where Tables 2 and 10 meet the saturation line at
T = Ts(p), a side (liquid or vapour) chooses.

**The steam-table functions** ([functions.v](../water/if97/functions.v))
take (p, T), (p, h), (p, s), (T, x) and (p, x):
- The range: 273.15 K to 1073.15 K up to 100 MPa, and to 2273.15 K up to
  50 MPa; (T, x) and (p, x) from 273.15 K to Tc. Anything outside is
  refused saying so. In (p, h) and (p, s) a value within its rounding of the
  range's edge (1e-12 of RT, or of R) is in it.
- The region from (p, T) by R7-97's Fig. 1: region 1 to 623.15 K at or above
  ps, region 3 between 623.15 K and B23, region 5 above 1073.15 K, region 2
  the rest. From (p, h) or (p, s), by comparing the value with the regions'
  on their boundaries at p: region 1's at 273.15 K and 623.15 K (or at Ts),
  the saturated phases', region 2's at Ts or T23(p) and at 1073.15 K, and
  region 5's at 2273.15 K.
- Each backward equation's answer is finished on its basic equation (D9):
  Newton in T at fixed p for regions 1, 2 and 5 (dh/dT = cp, ds/dT = cp/T),
  bisecting where a step would leave the region's T-bracket, which has 1e-9
  of room at its ends; Newton in (ρ, T) on p and h (or s) for region 3,
  from SR3-03's T and v, with Table 31's derivatives. Region 5 has no
  backward equation: its Newton starts where the value lies between its
  ends, linearly, and may reach 1 K below 1073.15 K, since region 5's h
  there is within Table 43's 0.1 kJ/kg of region 2's.
- Newton stops at rounding: a step below 4 ulps, or below 1e-10 of x and no
  longer halving (where the residual's own rounding sets the step). A
  bisection never counts.
- Region 3 at (p, T) is SR5-05's v(p, T) finished by Newton on p(ρ, T) = p,
  bracketed. Below pc the isotherm has a loop whose spinodals straddle ρc
  (as IAPWS-95's do, D7): a liquid keeps to ρ > ρc and a vapour to ρ < ρc,
  and a step into the loop, where p falls as ρ rises, moves the bracket
  past it. The answer's p(ρ, T) must be within 1e-9 of p. A state found by
  Newton at p carries p as asked.
- The dome: a mixture of the saturated phases at region 4's (p, T), its x
  from h or s. Up to 623.15 K the phases are regions 1 and 2 at (ps, T);
  above, region 3's two densities at Eq. (30)'s p, found as above on either
  side of ρc, to 1 µK below Tc; at Tc both are the critical point, which
  Eq. (28) reproduces exactly. Within about 10 µK of Tc the vapour's
  spinodal on Eq. (28) is up to 8e-4 Pa below Eq. (30)'s p (the two
  equations' inconsistency there, Table 44), and its density is the
  spinodal's.
- A mixture's cp, cv and w are NaN; a saturated phase (x of 0 or 1) keeps
  its own.

**Where the equations meet** (R7-97's Tables 43 and 44): the basic
equations differ along their boundaries by up to 0.02% in v, 0.13 kJ/kg in
h, 0.4% in cp and w (B23); Maxwell's criterion on regions 1 and 2 gives ps
within 0.0069% and Ts within 0.0006% of Eqs. (30) and (31), and on region 3
ps within 0.0026%. The steam-table functions don't hide these: each answer
is its region's equation's.

**Two edges, found by M5b's flashes and fixed:** a backward answer whose
root lies within h's own rounding of the last Newton step (region 1's h
has about 6e-9 J/kg of it at 273 K and 25 MPa) took a step out of a
bracket closed to rounding, and halving a closed bracket never settled;
such a step now returns the state it's at. And above 50 MPa a value
within the edge's rounding above region 2's top at 1073.15 K, which
`by_p` lets in, went to region 5's search, which has no state there; it's
region 2's now.

### IF97 as a phase model

`water.If97Phases` ([water/if97_phases.v](../water/if97_phases.v), M5b's
D12 to D14) is IF97 as a `thermo.PhaseModel`, so that the flash, and a
flowsheet (`Database.if97`), give the steam tables' states.

- **A phase at (T, P):** `.stable` is the region map's state (`state_pt`),
  region 4 deciding liquid or vapour below the critical point, never the
  lower Gibbs energy, which disagrees within millikelvins of the line.
  `.liquid` and `.vapour` are each side's equation across the line, as far
  as it has a state (`liquid_pt`, `vapour_pt`): region 1 or region 3's
  liquid side; region 2, or region 3's vapour side above B23. Above Tc, the
  one state. Within 1e-9 of T past an edge of IF97's range, the edge's own
  equation: a search's last probe can step that far past an answer on the
  edge (Brent's, 4.8e-7 K past 1073.15 K at 100 MPa).
- **Its ideal gas** is region 2's ideal-gas part, γ° = ln π + Σ nᵢ°τ^Jᵢ°,
  τ = 540/T, whose Cp per mole, −R₉₇τ²γ°_ττ (R₉₇ = 461.526 J/(kg·K) times
  IAPWS's M), is a `thermo.Polynomial` in T with powers 5 to 1, −2 and −3
  (`ideal_cp_if97`). Every region's residual is against it, per mole of M:

      Hʳ = M(h − h°₂),  Sʳ = M(s − s°₂) + (R − R₉₇)ln(P/P°),  Cpʳ = M(cp − cp°₂),
      Cvʳ = M(cv − cp°₂) + R,  ln φ = Gʳ/RT,  Gʳ = Hʳ − TSʳ,

  so that a stream's H and S are IF97's times M plus one pair of constants
  everywhere, and ln φ's P-derivative is (V − RT/P)/RT with reflux's R, as
  M5a's D4 carried IAPWS-95's. ∂ln φ/∂T = −Hʳ/RT²; n·∂ln φ/∂n = 0.
  (∂V/∂T)_P comes from each region's own derivatives, which IF97's states
  now carry (`dvdt`): (R/p*)(γ_π − τγ_πτ) in region 1,
  (R/p)(1 + πγʳ_π − τπγʳ_πτ) in regions 2 and 5, and
  (δφ_δ − δτφ_δτ)/(ρT(2δφ_δ + δ²φ_δδ)) in region 3.
- **A phase's region**, for its derivatives, its residuals and its label,
  is had again from its T, P and density (`state_at`): below Tc by ρ
  against ρc, region 3 at its ρ and the rest at (P, T); above Tc by the
  region map. The label is region 1's liquid, regions 2 and 5's vapour,
  region 3's by ρc.
- **Its saturation line** is region 4's, through `thermo.Saturates` (D13):
  the flash's paths for one compound take T or P from Pˢᵃᵗ(T) or Tˢᵃᵗ(P),
  check one by the other to 1e-12, and take the two phases there
  (`saturated_at`); their ln φ, IF97's inconsistency apart (5.4e-5 at
  most), must be within the Prague value for the saturation pressure's
  consistency, 0.05% (`saturation_gap`, 5e-4). The result's path is
  `own_line`. At and above the critical point there's no line.
- **Its range:** outside 273.15 K to 1073.15 K to 100 MPa and to 2273.15 K
  to 50 MPa it has no state, and says so through `thermo.NoState`, so that
  a PH or PS search's step past it halves back (`at_or_closer`, which now
  asks a phase model with no equation of state behind it). The TV and UV
  flashes refuse it: it has no F(T, V).
- **Where its regions meet,** within Table 43's inconsistency, one h (or s)
  can be had at two temperatures: on B13 (623.15 K above 16.53 MPa) up to
  2.1 mK apart, and at 1073.15 K between regions 2 and 5 up to 58.7 mK. A
  PH or PS flash there gives an IF97 state with the value asked, which
  needn't be the one IF97's own backward functions choose.

**IF97 water's transport** (D10, `water.TransportIf97`): R12-08's and
R15-11's industrial forms on the phase's IF97 state, and R1-76's σ for a
liquid.

## Water's transport

[water/transport.v](../water/transport.v) (M5a's step 6, D11) holds IAPWS's
correlations for water's viscosity (R12-08), thermal conductivity (R15-11)
and surface tension (R1-76(2014)), each a function of (T, ρ) with ρ in
kg/m³, or of T alone for σ. Reduced: T̄ = T/T*, ρ̄ = ρ/ρ*, p̄ = p/p*, with
T* = 647.096 K, ρ* = 322 kg/m³, p* = 22.064 MPa, μ* = 1 µPa·s and
λ* = 1 mW/(m·K).

**The viscosity**, μ̄ = μ̄₀(T̄)·μ̄₁(T̄, ρ̄)·μ̄₂(T̄, ρ̄):

    μ̄₀ = 100√T̄ / Σᵢ₌₀³ Hᵢ/T̄ⁱ
    μ̄₁ = exp[ρ̄ Σᵢ Σⱼ Hᵢⱼ (1/T̄ − 1)ⁱ (ρ̄ − 1)ʲ]          (Table 2's 21 terms)
    μ̄₂ = exp(x_μ Y)

with Y by Eq. (15) where ξ ≤ 0.3817016416 nm,

    Y = (1/5) q_Cξ (q_Dξ)⁵ [1 − q_Cξ + (q_Cξ)² − (765/504)(q_Dξ)²],

and by Eq. (16) beyond,

    Y = (1/12) sin 3ψ − sin 2ψ/(4q_Cξ) + (1 − (5/4)(q_Cξ)²) sin ψ/(q_Cξ)²
        − [(1 − (3/2)(q_Cξ)²)ψ − |(q_Cξ)² − 1|^(3/2) L(w)]/(q_Cξ)³,
    ψ = arccos (1 + (q_Dξ)²)^(−1/2),  w = |(q_Cξ − 1)/(q_Cξ + 1)|^(1/2) tan(ψ/2),
    L(w) = ln((1 + w)/(1 − w)) if q_Cξ > 1, else 2 arctan |w|.

The correlation length is ξ = ξ₀(Δχ̄/Γ₀)^(ν/γ), with Δχ̄ = ρ̄[ζ(T̄, ρ̄) −
ζ(T̄_R, ρ̄)·T̄_R/T̄] and ζ = (∂ρ̄/∂p̄)_T̄, which IAPWS-95 gives as
p*/(ρ*·(∂p/∂ρ)_T), (∂p/∂ρ)_T = RT(1 + 2δφʳ_δ + δ²φʳ_δδ) (R = 461.51805
J/(kg·K)). Where Δχ̄ < 0, and at ρ = 0, ξ = 0. The constants: x_μ = 0.068,
q_C⁻¹ = 1.9 nm, q_D⁻¹ = 1.1 nm, ν = 0.630, γ = 1.239, ξ₀ = 0.13 nm,
Γ₀ = 0.06, T̄_R = 1.5.

**The thermal conductivity**, λ̄ = λ̄₀(T̄)·λ̄₁(T̄, ρ̄) + λ̄₂(T̄, ρ̄):

    λ̄₀ = √T̄ / Σₖ₌₀⁴ Lₖ/T̄ᵏ
    λ̄₁ = exp[ρ̄ Σᵢ₌₀⁴ (1/T̄ − 1)ⁱ Σⱼ₌₀⁵ Lᵢⱼ (ρ̄ − 1)ʲ]
    λ̄₂ = Λ ρ̄ (cp/R) T̄/μ̄ · Z(y),   y = q̄_D ξ,
    Z(y) = 2/(πy) {[(1 − κ⁻¹) arctan y + κ⁻¹y] − [1 − exp(−1/(y⁻¹ + y²/(3ρ̄²)))]},

with Λ = 177.8514, q̄_D⁻¹ = 0.40 nm, κ = cp/cv, μ̄ the whole viscosity
above, ξ as for μ, and Z = 0 for y < 1.2e-7 (where its terms cancel). At
ρ = 0 IAPWS-95's derivatives diverge and λ̄₂ = 0 (Table 4's note).

**The industrial forms**, on an IF97 state: μ̄₂ = 1, on IF97's ρ; and λ by
R15-11's Section 3, the same λ̄₀λ̄₁ + λ̄₂ with IF97's ρ, cp, cv and ζ =
(p*/ρ*)(∂ρ/∂p)_T, ζ(T̄_R, ρ̄) by Eq. (25), 1/Σᵢ₌₀⁵ Aᵢⱼρ̄ⁱ with column j
by ρ̄ against Table 6's edges (0.310559006, 0.776397516, 1.242236025,
1.863354037), the industrial μ̄ in λ̄₂, ζ and cp taken as 10¹³ where IF97
gives them negative or larger (footnote 2), and λ̄₂ = 0 in region 5
(footnote 3). IF97's state carries (∂ρ/∂p)_T for it: −RTγ_ππ/(p*²v²) in
region 1, −RT(γʳ_ππ − 1/π²)/(p*²v²) in regions 2 and 5 (γ° giving the
−1/π²), 1/(RT(2δφ_δ + δ²φ_δδ)) in region 3, and NaN for a mixture.

**The surface tension**, σ = B τ^μ (1 + bτ), τ = 1 − T/Tc, B = 235.8 mN/m,
b = −0.625, μ = 1.256, from 248.15 K (−25 °C, the release's endorsed
extrapolation into the supercooled liquid) to Tc.

**The ranges** (D11, as read in step 6): R12-08's Eq. (9) and R15-11's Eq.
(14) run from the melting curve to 1173.15 K at pressures to 1000 MPa, and
both endorse extrapolation to IAPWS-95's range, to 1273.15 K, and from
250 K for the vapour and subcooled liquid. Above 1273.15 K they endorse
only the dilute gas, the viscosity's to 2500 K and the conductivity's to
about 1500 K; a gas is read as dilute to ρ = 0.01ρc, where μ̄₁ and λ̄₁ are
within about 1% of 1. Anything else is a `TransportError` saying why.
Neither function knows the melting curve, which `reflux water` checks.

**A stream of IAPWS-95 water** (M5b's D10, [water/phase_transport.v](../water/phase_transport.v)):
`water.Transport95` is a `transport.Model` giving each phase R12-08's μ
and R15-11's λ at its T and density, M/V, and R1-76's σ for a liquid,
these functions' own numbers, to the bit; a gas has no surface tension.

## Transport of mixtures

The [transport](../transport) module (M5b, [m5b-plan.md](m5b-plan.md)) gives
a phase its viscosity, thermal conductivity and, for a liquid, its surface
tension, from each compound's ChemSep correlations by mixing rules, with
pressure corrections. Every method was chosen by measuring the candidates
against measured mixtures from NIST's ThermoML archive (the plan's step 0).
`components` builds its compounds from the component files
(`Record.transport_pure`, `Database.transport`, `Setup.transport`), as it
builds activity's models.

**Each compound's values** (D3, [transport/pure.v](../transport/pure.v)):
its liquid's and vapour's viscosity and conductivity, its surface tension,
its liquid density and its vapour pressure, each its correlation in SI by
`tdep` (scale × Y(T), components' own arithmetic), or none with the file's
lack: no correlation, an impossible range, a form `tdep` can't evaluate.
Outside a correlation's fitted range the value is its extrapolation (M2's
D7), noted in the phase's notes. A saturated liquid's quantity (the
liquid's three, the density, the vapour pressure) is none at or above the
compound's Tc, and any value that isn't a positive finite number is none:
190 of ChemSep's surface tensions go negative by Tc, water's 1 K below
it. No estimate stands in for a correlation. Constants a method needs and
the file lacks are NaN, and the method says so: 49 compounds have no
dipole moment, for Lucas's polar term (data-quality.md).

**A gas at low pressure** (D4, [transport/wilke.v](../transport/wilke.v)):
Wilke's rule, M9's, moved here with its arithmetic (and its kept factors,
`WilkeAt`; see "The reactors"), and the conductivity by Wassiljewa's form
with Mason and Saxena's Aᵢⱼ at ε = 1,

    λ = Σᵢ yᵢλᵢ / Σⱼ yⱼAᵢⱼ,   Aᵢⱼ = Φᵢⱼ = [1 + (μᵢ/μⱼ)^½(Mⱼ/Mᵢ)^¼]² / [8(1 + Mᵢ/Mⱼ)]^½,

Wilke's Φᵢⱼ of the viscosities, so one `WilkeAt` serves both.

**A gas at pressure** (D5, [transport/gas.v](../transport/gas.v)), as
Poling, Prausnitz and O'Connell give the methods (5th ed., §9-4, §9-6,
§10-5, §10-7). The viscosity is the low-pressure value times Lucas's
factor Y·Fp·Fq, with Lucas's mixture rules over the phase's compounds:

    Tcm = Σyᵢ Tcᵢ,  Pcm = R·Tcm·ΣyᵢZcᵢ/ΣyᵢVcᵢ,  Tr = T/Tcm,  Pr = P/Pcm,
    Fp°m = Σyᵢ Fp°ᵢ,  Fq°m = A·Σyᵢ Fq°ᵢ,

each compound's at its own Tr = T/Tcᵢ: Fp° = 1 for μr = 52.46μ²Pc/Tc² below
0.022 (μ in debye, Pc in bar), 1 + 30.55(0.292 − Zc)^1.72 below 0.075, and
1 + 30.55(0.292 − Zc)^1.72·|0.96 + 0.1(Tr − 0.7)| beyond (refused for
Zc ≥ 0.292); Fq° = 1.22Q^0.15{1 + 0.00385[(Tr − 12)²]^(1/M) sign(Tr − 12)}
for He, H₂ and D₂ (Q = 1.38, 0.76, 0.52; M in g/mol), 1 otherwise. A =
1 − 0.01(M_H/M_L)^0.87 where the heaviest compound present is more than
nine times the lightest and 0.05 < y_H < 0.7 (compared as doubles: the
reforming gas's 0.05 of CO₂ is on the bound, and out), else 1. Then, with
Z₁ = [0.807Tr^0.618 − 0.357e^(−0.449Tr) + 0.340e^(−4.058Tr) + 0.018]Fp°Fq°,

- above Tr = 1 (to Tr 40 and Pr 100):

      Z₂ = Z₁[1 + a·Pr^1.3088 / (b·Pr^f + (1 + c·Pr^d)⁻¹)],  Y = Z₂/Z₁,
      a = (1.245e-3/Tr)·exp(5.1726·Tr^−0.3286),  b = a(1.6553·Tr − 1.2723),
      c = (0.4489/Tr)·exp(3.0578·Tr^−37.7332),  d = (1.7368/Tr)·exp(2.2310·Tr^−7.6351),
      f = 0.9425·exp(−0.1853·Tr^0.4489);

- at or below Tr = 1, for a vapour below its saturation pressure (refused
  at Pr ≥ 1):

      Z₂ = 0.600 + 0.760·Pr^α + (6.990·Pr^β − 0.6)(1 − Tr),
      α = 3.262 + 14.98·Pr^5.508,  β = 1.390 + 5.746·Pr,  Y = Z₂(P)/Z₂(0).

Lucas's Y is Z₂/Z₁ on both branches, but below Tr = 1 his Z₂ tends to
0.6·Tr at zero pressure, not Z₁, so the published factor isn't 1 there
(0.972 for methanol–water's vapour at 350 K and 1 atm): D5 takes Y against
its own value at zero pressure, which is Lucas's own above Tr = 1. polykin
(after Reid, Prausnitz and Poling, 4th ed.) has 6.990 in Z₂ below Tr = 1;
Cantera has 0.6990. Then

    Fp = 1 + (Fp° − 1)(Y⁻³ − 1)/Fp°,  Fq = 1 + (Fq° − 1)(Y⁻¹ − 0.007(ln Y)⁴ − 1)/Fq°,

Lucas's [1 + (Fp° − 1)Y⁻³]/Fp° and [1 + (Fq° − 1)(Y⁻¹ − 0.007(ln Y)⁴)]/Fq°
rearranged so that at Y = 1 each is 1 to the bit, and the factor exactly 1
at zero pressure. The conductivity is the low-pressure value plus Stiel and
Thodos' residual at the phase's molar volume V, ρr = Vcm/V, on Yorizane's
pseudo-critical constants:

    Vcᵢⱼ = (Vcᵢ^⅓ + Vcⱼ^⅓)³/8,  Vcm = ΣΣyᵢyⱼVcᵢⱼ,  Tcm = ΣΣyᵢyⱼVcᵢⱼ(TcᵢTcⱼ)^½/Vcm,
    Zcm = 0.291 − 0.08Σyᵢωᵢ,  Pcm = Zcm·R·Tcm/Vcm,  Mm = ΣyᵢMᵢ,
    (λ − λ°)ΓZcm⁵ = 1.22e-2(e^(0.535ρr) − 1)   (ρr < 0.5)
                  = 1.14e-2(e^(0.67ρr) − 1.069) (ρr < 2)
                  = 2.60e-3(e^(1.155ρr) + 2.016) (ρr ≤ 2.8; beyond, refused),
    Γ = 210(Tcm·Mm³/Pcm⁴)^⅙   (M in g/mol, Pc in bar),

0 at zero density.

**A liquid** (D6 to D8, [transport/liquid.v](../transport/liquid.v)):

    ln μ = Σᵢ xᵢ ln μᵢ + ½ΣᵢΣⱼ xᵢxⱼGᵢⱼ        (Grunberg–Nissan; Gᵢⱼ = 0 unless given)
    λ = ΣᵢΣⱼ φᵢφⱼ·2/(1/λᵢ + 1/λⱼ),  φᵢ = xᵢVᵢ/ΣxⱼVⱼ   (Li, DIPPR 9I)
    σ = ΣᵢΣⱼ xᵢxⱼ(σᵢσⱼ)^½VᵢVⱼ/(ΣₖxₖVₖ)²             (Winterfeld, Scriven and Davis)

each Vᵢ the compound's liquid-density correlation's, each μᵢ times Lucas's
compressed-liquid factor and each λᵢ times Missenard's. Lucas's, as
`chemicals` has it, with Tr = min(T/Tc, 1) and ΔPr = (P − Pˢᵃᵗ)/Pc by the
compound's own vapour pressure, 0 below it (DWSIM takes |ΔPr|):

    μ/μˢᵃᵗ = [1 + D(ΔPr/2.118)^A] / (1 + Cω·ΔPr),
    A = 0.9991 − 4.674e-4/(1.0523·Tr^−0.03877 − 1.0513),
    D = 0.3257/(1.0039 − Tr^2.573)^0.2906 − 0.2086,
    C = −0.07921 + 2.1616Tr − 13.404Tr² + 44.1706Tr³ − 84.8291Tr⁴
        + 96.1209Tr⁵ − 59.8127Tr⁶ + 15.6719Tr⁷.

Missenard's is λ/λ° = 1 + Q·Pr^0.7, Pr = P/Pc, Q bilinear in Tr and Pr on
his table (Tr 0.5, 0.6, 0.7, 0.8 by Pr 1, 5, 10, 50, 100, 200; Q from 0.012
to 0.038) and held at its edges beyond it, as `chemicals`' spline of degree
1 is: 1 at zero pressure.

**A phase** (D9, [transport/phase.v](../transport/phase.v)): `Mixture.phase`
takes a phase's label, T, P, composition and molar volume, as a flash gave
it, and gives each value or why it has none (`Result`), with notes. A
vapour takes the gas's methods; so does a phase whose every compound is
above its Tc, whatever its label, the dense-gas methods being for
supercritical fluids too. A liquid or liquid2 takes the liquid's, a
compound above its Tc left out, the rest renormalised and the moles left
out noted, unless they're more than 10% of the liquid (`dissolved_limit`),
which then has none. One compound alone is its own value times its
factors, with no mixing rule's rounding. A gas has no surface tension. A
value that a mixing rule's arithmetic makes other than positive and finite
(a pair's G large enough to overflow exp) is none, saying so. Numbers in a
reason or note are to 6 significant figures (`quantity.figures`, by
`math.round` on an exact power of ten), so that a report's notes read the
same from tcc's build as from gcc's.

**In a flowsheet** (D11, D15, D16, [flowsheet/file.v](../flowsheet/file.v),
[flowsheet/report.v](../flowsheet/report.v)): `load` builds the fluid's
transport model beside the fluid, `Setup.transport()` for an equation of
state or water, `components.mixture` for a γ–φ fluid, and adds format 5's
`[[transport.pairs]]`, each G an expression in T parsed as M6's pairs are
(`activity.plain`, dimensionless), refused at its line. Nothing in a solve
asks it: the report does, after the solve, at each phase's T, P,
composition and molar volume, so no other number moves. Report format 5
gives each phase its three values or null, and its notes: each reason once
with the properties it's for (`PhaseTransport.reasons`), then the
compounds a liquid left out and the values beyond their fitted ranges; and
`model.transport`, each method (`Model.methods()`) and every pair's G, the
file's or "none listed: 0".

**From C and Python** (D17, [capi/transport.v](../capi/transport.v)):
`reflux_transport` takes a fluid, a label and many (T, P, z), solves the
label's volume root (the smallest for a liquid, the largest for a vapour),
and gives each value with a status of its own, `REFLUX_POINT_NO_VALUE`
where it has none; err holds the first point's reasons. A cubic fluid's
pairs are all G = 0. `Fluid.transport` is the package's.

**What the tests show** ([transport](../transport)'s tests, against
`testdata/m5b_transport.json` from `tools/gen_m5b_transport.py`): each of
the 11,058 points of every transport correlation is `chemicals`' within
2.8e-16 of its terms' size; Mason–Saxena mpmath's within 2.2e-16 and
Lucas's factor within 4.4e-16, Lucas's own η° (its Fp° and Fq°) `chemicals`'
within 4.4e-16, Stiel and Thodos' residual within 1.3e-15; Lucas's liquid
factor and Missenard's the same bits as `chemicals`'; whole phases within
1.4e-14 of the pieces put together; Wilke's M9 bits. And every worked
example Poling et al.'s 5th edition prints for these methods (Lucas's
dense gas, mixture rules and compressed liquid, Wilke, Mason–Saxena,
Stiel–Thodos on Yorizane's rules, Missenard, Grunberg–Nissan) to its
printed figures, each gap the book's own rounding or slip, shown in
[transport/poling_test.v](../transport/poling_test.v). Lucas's mixture
rules are `lucas_mixture`, which `lucas_factor` takes, and Lucas's Z₂
below Tr = 1 has the book's 6.990 (Eq. 9-6.7), not Cantera's 0.6990.

## `reflux water`

[water_command.v](../water_command.v) (M5a's step 7, D13) is a steam table
on the command line. Two SPECs, each NAME=VALUE with the value's unit read
by `quantity` (T and P with offsets and gauges; h, s and ρ per kg or per
mole, by IAPWS's molar mass 18.015268 g/mol), fix a state:

| Pair | IAPWS-95 | IF97 |
|---|---|---|
| T, P | the PT flash | `state_pt` |
| T, ρ | Table 3 at (T, ρ); below Tc, the lever rule between the saturated phases' densities where ρ'' < ρ < ρ' | refused: regions 1, 2 and 5 are in (p, T) |
| T, x | the saturated phases by the T-vapour-fraction flash, and the lever rule | `state_tx` |
| P, x | the same by the P-vapour-fraction flash | `state_px` |
| P, h; P, s | the PH and PS flashes on `water.fluid`, h and s moved to reflux's reference by D6's constants | `state_ph`, `state_ps` |

Each IAPWS-95 phase's properties are then Table 3's at its own (T, ρ)
(`props95`), per kg on IAPWS's reference, and its μ and λ the full
correlations; each IF97 phase's are its state's, and its μ and λ the
industrial forms. A wet state's whole is the lever rule in v, h, s and u
with x the vapour's mass fraction; it has no cp, cv, w, μ or λ. A saturated
state (x given, or wet) has σ(T).

The other nine pairs are refused as a wrong command (exit 2), with why: T
and h fix no state (an isotherm's h hardly moves with P); T and s, P and ρ,
and h, s or ρ with x can each fix two states (liquid water's density
maximum near 4 °C makes s(P) at fixed T, and ρ(T) at fixed P, rise and
fall; along the saturation line h'' has a maximum, 2803 kJ/kg near 235 °C,
and s and v at a fixed x rise and fall too); and reflux doesn't yet solve
for T and P from two of h, s and ρ.

A phase's name: supercritical at or above both Tc and pc, vapour above Tc
below pc, and below Tc liquid or vapour by its side of ρc (IAPWS-95's
branches, D7).

**The range.** IAPWS-95 holds from 251.165 K (its model's states, D7) to
1273.15 K and 1000 MPa (R6-95); IF97's functions refuse outside theirs.
Either way, a state above the melting pressure of the ice that bounds the
liquid at its T is refused (exit 1), by R14-08:

    ice III, 251.165 K to 256.164 K:  p/208.566 MPa = 1 − 0.299948(1 − θ⁶⁰),    θ = T/251.165 K
    ice V,   256.164 K to 273.31 K:   p/350.100 MPa = 1 − 1.18721(1 − θ⁸),      θ = T/256.164 K
    ice VI,  273.31 K to 355 K:       p/632.400 MPa = 1 − 1.07476(1 − θ^4.6),   θ = T/273.31 K

(ice VII, above 355 K, melts beyond 2216 MPa, outside both ranges). Below
273.16 K, a state between ice Ih's sublimation and melting pressures stands
with a note that it's metastable (a supercooled liquid, or a vapour over
ice), as does every saturated state there:

    melting,     p/pₜ = 1 + Σᵢ aᵢ(1 − θ^bᵢ),  a = (1.19539337e6, 8.08183159e4, 3.33826860e3),  b = (3, 25.75, 103.75)
    sublimation, ln(p/pₜ) = θ⁻¹ Σᵢ aᵢθ^bᵢ,   a = (−21.2144006, 27.3203819, −6.10598130),  b = (0.00333333333, 1.20666667, 1.70333333)

with θ = T/273.16 K and pₜ = 611.657 Pa.

The table rounds each number to seven figures with `math.round`, never
printf; the JSON (the water report, [report-format.md](report-format.md))
gives every number in SI, per kg and per mole, and leaves out a property a
state hasn't.

## Rachford–Rice

`numeric.rachford_rice` ([numeric/rachford_rice.v](../numeric/rachford_rice.v))
solves, for fixed K-values,

    f(β) = Σᵢ zᵢ(Kᵢ − 1) / (1 + β(Kᵢ − 1)) = 0,   xᵢ = zᵢ / (1 + β(Kᵢ − 1)),   yᵢ = Kᵢxᵢ.

The pole-free window runs from c₁ = 1/(1 − K_max) < 0 to cₙ = 1/(1 − K_min) > 1,
taking K_max and K_min over the components present. f falls from +∞ to −∞
across it, so the root is unique. It may lie outside [0, 1]: that's the
negative flash, and the compositions are still positive.

The numerical danger is the denominator eᵢ = 1 + β(Kᵢ − 1). It is tiny for
a heavy component when the liquid is a trace, and computing it from β
subtracts two numbers near 1. So β is written as a position in the window,
β = c₁ + t(cₙ − c₁) with s = 1 − t. Substituting gives

    eᵢ = s·uᵢ + t·vᵢ,   uᵢ = (K_max − Kᵢ)/(K_max − 1),   vᵢ = (Kᵢ − K_min)/(1 − K_min),

and both uᵢ and vᵢ are non-negative for every component present. (Check
the ends: at t = 0, β = c₁ and the K_max component's e is 0; at t = 1,
β = cₙ and the K_min component's is.) A sum of non-negative terms has no
cancellation, so every eᵢ has full relative precision anywhere in the
window, given t and s to full relative precision. The smaller of the two is
stored and the larger is 1 minus it. So a root 1e-30 from an end still has
all its digits, and so do β and L near their own small values: β from
c₁ + (cₙ − c₁)t, L from (1 − cₙ) + (cₙ − c₁)s.

The equation solved is Leibovici and Neoschil's, f multiplied by the
distances to both poles:

    Φ(t) = t·s·Σᵢ zᵢ(Kᵢ − 1)/(s·uᵢ + t·vᵢ).

It's finite at both ends, Φ(0) = Σ over the K_max components of zᵢ(Kᵢ − 1)/vᵢ
and Φ(1) = Σ over the K_min ones of zᵢ(Kᵢ − 1)/uᵢ, and close to linear near
each. For two components it is exactly linear, so the first guess, the
straight line between Φ(0) and Φ(1), is the root. Newton runs on Φ in t,
and bisection takes over whenever a step would leave the bracket.

What β can be trusted to is set by the K-values, not the method. Given eᵢ
to a few ulps, β = (eᵢ − 1)/(Kᵢ − 1) carries an absolute error of about
ε·(|β| + min(|c₁|, cₙ)). That's about ε for an ordinary mixture, but about
2e-8 when every K is within 1e-8 of 1. Mass balance doesn't suffer, because
L·xᵢ + β·yᵢ = xᵢ·eᵢ = zᵢ holds whatever β's error.

## Stability

`flash.stability` ([flash/stability.v](../flash/stability.v)) is Michelsen's
(1982) tangent-plane test. For a trial phase of mole numbers W, with
w = W/ΣW and dᵢ = ln zᵢ + ln φᵢ(z),

    tm*(W) = 1 + Σᵢ Wᵢ(ln Wᵢ + ln φᵢ(w) − dᵢ − 1).

Its stationary points satisfy ln Wᵢ + ln φᵢ(w) = dᵢ. There tm* = 1 − ΣW,
and the normalised distance tm = Σ wᵢ(ln wᵢ + ln φᵢ(w) − dᵢ) equals
−ln ΣW. The feed is unstable when some stationary point has tm < 0, and
then that w is the first estimate of the new phase. Every phase takes its
volume root of lower Gibbs energy.

**Trials.** One starts vapour-like (Wᵢ = zᵢKᵢ) and one liquid-like
(Wᵢ = zᵢ/Kᵢ), with Wilson's K. Then comes one nearly pure phase of each
component present: Wᵢ = 1, with the others at 1e-10·zⱼ. A caller can add
more: the phases of a split, to re-check it.

The pure trials were added in M3 step 4. Wilson's two trials can miss a
liquid–liquid split entirely. With water, n-decane and methane (PR, a
water–hydrocarbon kᵢⱼ of 0.5) at 350 K and 5 bar, they call the methane-rich
phase stable, yet a nearly pure water phase lies at tm = −2.2 against it.
On 6,000 random PR mixtures the pure trials find 29 instabilities that
Wilson's missed, and once they're there, dropping either Wilson trial
changes no verdict. They cost about 2.4 times the work on the reference
set. `pure_trials: false` turns them off where no second liquid can form.

**Successive substitution,** ln Wᵢ ← dᵢ − ln φᵢ(w), lowers tm* at every
step. Every fifth step Michelsen's dominant-eigenvalue method extrapolates:
with Δ the last step and λ = Δ·Δ/(Δ_prev·Δ), substitution behaves like a
geometric series of ratio λ, and adding λ/(1 − λ) times the last step sums
the rest. Michelsen and Mollerup keep the extrapolated point only if it
lowers tm*. On 6,000 random states that test changed no verdict, so reflux
doesn't make it. Without the extrapolation the reference set takes a third
more steps and nearly three times as many second-order finishes.

**The second-order finish.** After 20 steps the trial switches to Newton
in αᵢ = 2√Wᵢ, minimising tm* itself. The gradient and Hessian are

    gᵢ = √Wᵢ·rᵢ,   Hᵢⱼ = δᵢⱼ(1 + rᵢ/2) + √(WᵢWⱼ)·(n∂ln φᵢ/∂nⱼ)/ΣW,

with rᵢ = ln Wᵢ + ln φᵢ − dᵢ. The δᵢⱼ term keeps H well conditioned even
with traces. Two choices mattered, both found near the methane/n-butane
critical locus:
- **Minimise tm*, don't solve g = 0.** On the way to the trivial solution
  near a critical point, tm* has a long valley whose curvature is nearly
  zero, and ‖g‖ has dips there that aren't stationary points. A root-finder
  (numeric.newton) stopped in them and handed the trial back to
  substitution, which then took up to 465 steps. One state failed outright.
- **Know f's rounding.** tm* = 1 + Σ… is a small difference of terms of
  size 1, so its rounding is about ε, not ε·|tm*|. numeric.minimize takes
  that as `fscale`. Where f stops showing progress it finishes on the
  gradient (the polish), and it counts that as convergence only if the
  unshifted Newton model agrees.

On 33,600 states 0.1 bar apart near that critical locus, no trial takes
more than 42 steps and none fails.

**The trivial solution.** A trial that ends within 1e-5 of the feed in
every ln(Wᵢ/zᵢ) is the feed itself: tm = 0, and it says nothing. It's
flagged trivial and never offered as a new phase.

**The verdict.** The feed is unstable when a non-trivial trial reaches
tm < −1e-10. A trial that runs out of steps still proves instability that
way, since any W with tm < 0 is a proof. If no trial does and one didn't
converge, the result is a FlashError, not "stable".

**A trial with no state** (M12 step 15). Where the model has no volume
root for a trial phase, at its start or on its way (PC-SAFT's and LKP's
floors are each composition's own, so a heavy trial phase can be below its
floor where the feed isn't), no such phase can form there: the trial is
absent (`Stability.absent` counts them) and the verdict is the other
trials'. A trial that leaves the model's states after reaching tm < 0 has
proved instability already, and is kept. PC-SAFT's natural gas at 113.56 K
and 1 bar, the bubble line's start, refused before.

## PT flash

`flash.pt` ([flash/pt.v](../flash/pt.v)) tests the feed's stability first.
A stable feed is one phase, labelled by its PIP, with β = 1 for a vapour and
0 for a liquid. An unstable feed is split into two phases.

**Starting K.** From an unstable trial phase W, stationarity,
Wᵢφᵢ(w) = zᵢφᵢ(z), gives Kᵢ = Wᵢ/zᵢ. The trials are tried in order of their
tm, lowest first. Whether W is the lighter phase doesn't matter: K and 1/K
describe the same split with the roles swapped. Rachford–Rice then gives
β′ = 1 − β, x′ = y and y′ = x, every later step mirrors the other, and the
phases are labelled by density at the end.

**Successive substitution,** ln Kᵢ ← ln φᵢᴸ(x) − ln φᵢⱽ(y), with x, y and β
from Rachford–Rice at each step. Every fifth step it uses the same
dominant-eigenvalue extrapolation as stability. Rachford–Rice may give β
outside [0, 1] on the way (the negative flash); only the converged split
must have 0 < β < 1.

Unlike stability's, the split's extrapolation is kept only if it lowers the
residual, max |ln fᵢⱽ − ln fᵢᴸ|, below that of the split it was made from.
Otherwise the plain step it replaced is taken, and the rejected one counts
as a step. Michelsen and Mollerup's test is that G falls, but G has no
meaning at a β outside [0, 1], which the negative flash passes through, and
the residual does. M10a step 8 found the case. A natural gas (PR: 80%
methane, ethane to n-pentane) at 265 K and 81 bar is well inside its
two-phase region, with K from 1.7 to 0.07. There the extrapolation at the
sixth step threw β from 0.14 to 0.87 and the residual from 0.005 to 1.5.
The split then slid off towards the feed and collapsed onto it, and the
flash failed. On 16,160 PT flashes of that gas, from 150 to 350 K and 1 to
160 bar, the test undoes 392 extrapolations. It removes the one failure and
leaves the total steps the same: 67,754 against 67,751, with that point's
21 included.

**Newton on G.** After 20 steps it switches to minimising the Gibbs energy
of the split over the vapour mole numbers v (one mole of feed, l = z − v):

    G/RT = Σᵢ vᵢ ln fᵢ(y) + Σᵢ lᵢ ln fᵢ(x),   gᵢ = ln fᵢ(y) − ln fᵢ(x),
    Hᵢⱼ = (δᵢⱼ/yᵢ − 1 + Φⱽᵢⱼ)/V + (δᵢⱼ/xᵢ − 1 + Φᴸᵢⱼ)/L,

where Φ is each phase's n·∂ln φᵢ/∂nⱼ. This uses numeric.minimize, with
fscale set to the size of the terms G is summed from. Near the critical
locus, 44 of the reference set's 166 splits end this way.

A component with almost no moles in a phase, 1e-305 say, puts 1/(V·yᵢ) ≈
1e305 on H's diagonal. Its step leaves the domain unless the shift μ is as
large as that, and then no step moves anything else. So μ climbs to
overflow, and minimize fails, as it must. Until step 9 it looped forever
there, because its limit on μ, 1e20 times H's largest diagonal, had
overflowed to +inf first. A failed Newton leaves substitution to carry on.

**Accepted** only with every |ln fᵢⱽ − ln fᵢᴸ| ≤ tol (1e-12) and 0 < β < 1,
and a Newton result is held to the same test. A split that slides onto the
feed (every |ln K| < 1e-4) is refused: there the fugacities are equal too,
and it would pass for two identical phases.

**Extreme K-values.** A K is held within e^±700, so that it and the mole
fractions it makes stay finite doubles. A component whose K would lie
beyond that has a mole fraction below 1e-300 in one phase, which is zero
to double precision: tripalmitin's in the vapour below about 150 K, or
mercury's in PR with ChemSep's constants. Below that floor (`trace_floor`)
its fugacities aren't compared, since they can't be represented well
enough to agree. The robustness sweep found 49 such points that the
unbounded K turned into 0 or +inf for Rachford–Rice.

**More than one start.** The starts are tried in turn until one gives a
verified split. A split with an unstable phase can be a local minimum of G
that another start avoids. If none does better, the answer is
`more_phases`, with that split's proof, rather than a later start's
failure to converge.

**The feed's test stops early** (M4 step 9). It stops at the first proof of
instability once Wilson's two trials have run (`first_proof`): one proof is
all a split needs, and the nearly pure trials, nc more, were most of a split
flash's stability work. Both of Wilson's run, because the better of the two is
the better start: stopping at the first proof alone took 7% more split steps
on the reference set. If no split from those trials stands, the test runs all
of them and the starts are tried as above. All 166 of the reference set's splits
start from Wilson's trials alone; 11 of the robustness sweep's 10,000 points
need the rest.

**Verified** (`verify`, on by default): each phase is re-tested for
stability, with the other phase as a trial. An unstable phase means a third
phase or a better split. That's a FlashError (`more_phases`) rather than an
answer, since M3 handles two phases. The water, n-decane and methane
mixture above is the example. There, a two-phase flash, reflux's without
the re-test or `thermo`'s FlashVL, returns a split whose fugacities are
equal but which isn't the equilibrium.

**The order of the phases.** By increasing *mass* density, ΣnᵢMᵢ/V (D6,
amended in step 6). Molar volume isn't a substitute. In methane with
n-decane at 300 K and 200 bar, the methane-rich phase has the smaller molar
volume and yet weighs 168 kg/m³, against the decane-rich phase's 585. Step
4 compared molar volumes and called the decane-rich phase the vapour.

**Their names** (M6's D9, `labelled` in [flash/multi.v](../flash/multi.v)).
Each phase is named by its model's `phase_label` (an equation of state's
by Π and the four-covolume rule, above; a γ–φ fluid's by the model that
made it); of the phases called vapour only the least dense stays so, the
rest being liquids; and of the liquids the less dense is the liquid and
the denser liquid2. A third liquid has no name and is refused. β is the
vapour's fraction, or 0 with none. Until M6 the less dense phase of a split
was the vapour whatever Π said, so a liquid–liquid split by an equation of
state was called vapour and liquid: of M3's sweep's 3,344 splits by PR,
2,289 are liquids by Π, now liquid and liquid2.

## Three phases

M6's D8 ([flash/multi.v](../flash/multi.v)), Michelsen's stage-wise flash.
A two-phase split whose verification finds a phase unstable takes that
phase's trial composition as a third phase: the split's two and the trial,
the trial with 1% of the feed and the others 99% of theirs. With no moles
the trial would hold a component that lives almost only in it in no phase
at all.

**The split.** Successive substitution: at each step each phase's φᵢⱼ at its
composition, then the fractions and compositions from Michelsen's (1994)
multiphase Rachford–Rice (`numeric.multiphase_rr`,
[numeric/multiphase.v](../numeric/multiphase.v)) on Kᵢⱼ = 1/φᵢⱼ:

    Q(β) = Σⱼ βⱼ − Σᵢ zᵢ ln Eᵢ,   Eᵢ = Σⱼ βⱼKᵢⱼ,   β ≥ 0,
    xᵢⱼ = zᵢKᵢⱼ/Eᵢ,   ∂Q/∂βⱼ = 1 − Σᵢ xᵢⱼ,   ∂²Q/∂βⱼ∂βₖ = Σᵢ zᵢKᵢⱼKᵢₖ/Eᵢ².

Q is convex, so its minimum over β ≥ 0 is unique; there each phase present
has Σᵢ xᵢⱼ = 1 (so Σⱼ βⱼ = 1 and Σⱼ βⱼxᵢⱼ = zᵢ), and a phase held at 0 has
Σᵢ xᵢⱼ ≤ 1, stable absent. Each component's K-values are scaled by its
largest, so none overflows. Newton runs on the free phases, a phase at 0
whose step would go below it held there and the step taken again; the step
is cut short to keep β ≥ 0, and halved until Q falls or rises by no more
than its rounding (near the minimum a Newton step moves Q by about the
gradient squared). The phase that cuts the step short goes to 0 exactly:
β + (−β/d)·d rounds to about β·ε, not 0, and a phase leaving by such
residues shrinks by ε a step until −β/d underflows and nothing moves, as two
components in three phases, with a singular Hessian, did after 20 steps
(0.6.0). With two phases it is a Rachford–Rice with the negative flash cut
off at 0 and 1: the same root inside, to 2e-15.

A phase held at 0 three steps running leaves the split, and of two phases
that come within 1e-4 in every ln x, one does. After 30 steps the split
goes on by Newton on G.

**Newton on G over the phases.** Each component present has a dependent
phase rᵢ, the one holding the most of it, which takes the rest of the feed;
its moles in every other phase are the variables. Then

    gᵢⱼ = ln fᵢⱼ − ln fᵢᵣᵢ,
    Hᵢⱼ,ₖₘ = (δⱼₘ − δⱼᵣₖ)Aʲᵢₖ − (δᵣᵢₘ − δᵣᵢᵣₖ)Aʳⁱᵢₖ,
    Aʲᵢₖ = (δᵢₖ/xᵢⱼ − 1 + Φʲᵢₖ)/Nⱼ,

the two-phase form, H = δⱼₘAʲ + Aˡ, when one phase l is every component's.
With one dependent phase for all, a trace such as water's 1e-29 of decane is
z − Σ of numbers near 0.3, rounding, and Newton is lost; as a variable of
its own it keeps its digits. And the variables are scaled by √n: a trace's
Hessian entry is 1/n, 1e29 beside entries of order 1, which Cholesky can't
factor, and scaled every diagonal entry is of order 1 (Michelsen and
Mollerup). The scaled gradient is s·g, so its test is held at the smallest
s, and the stop is left to a step too small to move anything or a fall G's
rounding can't show; the split holds the answer to tol in every ln f.

**The answer** has every |ln fᵢⱼ − ln fᵢᵣ| ≤ tol and every fraction above 0,
and with `verify` each phase is tested for stability, the others as
trials. An unstable phase of a split of two grows it to three; of a split
of three, it is a fourth, `.more_phases`. A phase that leaves on the way
leaves a split of two, verified again.

**PH and PS** (D10) search first on unverified PT flashes, which stay
two-phase, and if that misses the energy balance, again on verified ones:
in a region of three phases an unverified flash's H(T) is a false split's.
Newton's finish in (v, ln T) is two-phase, so a split of three is finished
by Brent alone, to etol. **TV and UV** stay two-phase: an answer of three
is refused, `.more_phases`, though the search may pass through three.

## Vapour-fraction flashes

`flash.tvf(model, T, β, z)` finds P, and `flash.pvf(model, P, β, z)`
finds T ([flash/vf.v](../flash/vf.v)). `bubble_p`, `dew_p`, `bubble_t`
and `dew_t` are the β = 0 and β = 1 cases. The answer is a FlashResult
with both phases even when one has no moles.

**The equations** (Michelsen & Mollerup, chapter 12). The unknowns are ln Kᵢ
for each component present, and τ = ln P (T given) or ln T (P given):

    Fᵢ = ln Kᵢ + ln φᵢ(y) − ln φᵢ(x) = 0,
    F_R = Σᵢ (yᵢ − xᵢ) = 0,
    xᵢ = zᵢ/dᵢ,  yᵢ = Kᵢxᵢ,  dᵢ = 1 + β(Kᵢ − 1),

with each phase solved at its normalised composition. ln φ depends on mole
numbers only through the mole fractions, so with Φ = n·∂ln φᵢ/∂nⱼ at one
mole and S the sum of each phase's unnormalised x or y:

    ∂Fᵢ/∂ln Kq = δᵢq + Φⱽᵢq·yq(1 − β)/(dq·Sy) + Φᴸᵢq·βKqxq/(dq·Sx),
    ∂Fᵢ/∂τ = P(∂ln φᵢⱽ/∂P − ∂ln φᵢᴸ/∂P)   or   T(∂ln φᵢⱽ/∂T − ∂ln φᵢᴸ/∂T),
    ∂F_R/∂ln Kq = zqKq/dq²,   ∂F_R/∂τ = 0.

Newton stops with every |F| ≤ tol, so the mass balance holds to tol. Its
last step is quadratic, so in practice F_R ends near round-off.

**The roots.** Phase x takes its liquid root and phase y its vapour root
throughout. Giving each its lower-Gibbs root instead let an incipient phase
start on the feed's kind of root, so the phases looked alike and the
iteration slid to the trivial solution K = 1, which solves these equations
at any τ. At the end each phase must be on its lower-Gibbs root, or the
boundary is between metastable phases and is refused.

**Starts.**
- Newton (with a line search) starts from Wilson's K-values at the τ where they
  satisfy Rachford–Rice. With Kᵢ = aᵢ/P that's a bisection in ln P.
  For P given, ln Kᵢ is linear in 1/T, so it's a bisection in 1/T.
- If Newton fails from there, it starts again from the K-values of the
  nearest two-phase PT flash it can find: τ is stepped out both ways, 10%
  in P or 2% in T, up to 20 steps each way.
- If no PT flash in that range splits, the failure is `outside_envelope`.
  That's the evidence for "no such point here", such as a dew point above
  the cricondenbar.
- A caller's `estimate` starts from the PT split there, if there is one.
- On the reference set:
  - Newton takes 163 steps for `thermo`'s 40 bubble and dew points, and
    the dogleg 182. (While Rachford–Rice's equation was weighted by 100,
    the line search's merit function was distorted and the dogleg did
    better; the weight bought nothing and is gone.)
  - successive substitution first, as in the PT flash, slid to K = 1 from
    Wilson's poor starts near a critical point.

**Two answers.** At a temperature between a mixture's critical point and its
cricondentherm there are two dew pressures, and near the critical point both
ends of an isobar can be bubble points. The flash returns the one Newton
reaches from its start, and `estimate` chooses another start. At 90 bar,
methane/n-butane (40/60) splits from 327 to 379 K, and both ends are bubble
points: there is no dew point at that pressure at all.

**Checks.**
- The fugacity residual must be ≤ tol (1e-12), and the iteration must not
  have collapsed onto the feed.
- Phase y, of fraction β, must come out the less dense by mass. Otherwise
  the answer's vapour fraction is 1 − β, and it is refused
  (`phases_swapped`) rather than relabelled.
- With `verify`, each phase is re-tested for stability, as in the PT flash.
  In both flashes the re-test calls a phase unstable at
  tm < −max(1e-8, 10·tol): an answer converged only to a loose tol has tm
  of about that size against its own phases.

**A pure component** has K = 1 at any answer, so it gets its own Newton in τ
alone: ln φ on the liquid root equals ln φ on the vapour root. It first
moves τ until both roots exist. With only a vapour root, P is too low or T
too high, and the reverse with only a liquid root. Any β gives the same T
and P.

**Azeotropes** (M6 step 6, [flash/azeotrope.v](../flash/azeotrope.v)).
`flash.azeotrope_t(model, P, x0)` finds the azeotrope near x0 at P, and
`azeotrope_p(model, T, x0)` at T. A vapour-fraction flash can't: its two
phases are the same composition there, which it takes for the trivial
solution. The unknowns are x over the components present but the last,
which is 1 − Σ of the rest, and τ = ln T (or ln P); the equations are equal
fugacities with y = x,

    gᵢ = ln φᵢᴸ(x) − ln φᵢⱽ(x) = 0,   one for each component present,

with Φ = n·∂ln φᵢ/∂nⱼ and l the last component,

    ∂gᵢ/∂xₖ = (Φᴸᵢₖ − Φᴸᵢₗ) − (Φⱽᵢₖ − Φⱽᵢₗ),
    ∂gᵢ/∂τ = T(∂ln φᵢᴸ/∂T − ∂ln φᵢⱽ/∂T)   or   P(∂ln φᵢᴸ/∂P − ∂ln φᵢⱽ/∂P).

Newton starts from x0's bubble point. Where x0 is an azeotrope already, or
within about 1e-4 of one, that bubble point collapses onto K = 1, the
trivial solution it refuses, so the start is the bubble point 2% from x0
towards each component in turn, Newton still starting at x0. The answer is
shown: each |gᵢ| ≤ tol, every xᵢ in (0, 1), the liquid and the vapour two
phases, not one root twice (where an equation of state has one root, every
gᵢ is 0 at any x), and the liquid stable with the vapour as a trial. Which
phase has the lower G says nothing here: at an azeotrope the two are
equal. A liquid that would split is a
heterogeneous azeotrope, refused as `.more_phases` (three phases are step
7's). The result is the vapour and the liquid, each of composition x, at
β = 0. A caller finds where to look by where y − x changes sign along the
bubble points, as the tests do.

## PH and PS flashes

`flash.ph(fluid, P, H, z)` and `flash.ps(fluid, P, S, z)`
([flash/ph.v](../flash/ph.v)) find T and the split from a molar H or S, on
the Fluid's reference state. They take a Fluid, not a phase model, because
H and S need the ideal gas.

**The Q-function** (Michelsen 1999, D5). At fixed P and H the equilibrium
is the stationary point of

    Q(T, v) = (G(T, P, v) − H_spec)/RT      (PS: (G + T·S_spec)/R),

a minimum in the vapour mole numbers v and a maximum in T. Minimising over
v at fixed T is the PT flash, and what is left, Q*(T), has

    dQ*/dT = −(H(T) − H_spec)/RT²           (PS: S_spec − S(T)),

where H(T) is the equilibrium enthalpy. H(T) at fixed P never falls as T
rises, latent heat included, so the sign of H(T) − H_spec brackets the
answer, however steep or broken H(T) is.

**The steps.**
- **Start:** the temperature at which the feed as an ideal gas has
  H_spec (or S_spec), by bisection, but no lower than half the feed's mean
  Tc, or the caller's `estimate`. A liquid's H is far below the ideal
  gas's, so that temperature can be near absolute zero, where PR's liquids
  split in ways no answer needs and the PT flash refuses. Where the model
  has no state there, the start moves up by a quarter at a time, up to 12
  times (M12 step 15): half the mean Tc of methane, propane and n-decane,
  164.9 K, is below LKP's Tr 0.3 of their pseudo-critical T, 181 K.
- **Bracket:** T is stepped out by 50% at a time, with a PT flash at
  each step, until the residual changes sign. (Steps of 1.5× and 2× take
  the fewest flashes on the reference set, and 1.25× takes 3% more.)
- **Narrow:** Brent's method on the residual, to 1e-3 in T.
- **Finish:** if the PT flash there splits, Newton on Q's stationary
  conditions in (v, ln T) together, equal fugacities and the energy
  balance, takes it to round-off.
- **Fallback:** otherwise, or if Newton fails, Brent goes on.
- **The answer** is a verified PT flash at the final T, with
  |H − H_spec| ≤ etol·RT or |S − S_spec| ≤ etol·R (etol 1e-10).
- **Only the answer is verified** (M4 step 9). The PT flashes of the bracket
  and Brent's steps only steer T, and verifying a split's phases costs two
  more stability tests each. A split there that isn't the equilibrium can
  move the search but not the answer, which is verified wherever it ends.
  One phase has nothing to verify, so a single-phase answer is taken as it is.

**Q's Hessian**, Newton's Jacobian. With gᵢ = ln fᵢⱽ − ln fᵢᴸ,
r_E = (H − H_spec)/RT (or (S − S_spec)/R) and
cᵢ = T·∂(ln φᵢⱽ − ln φᵢᴸ)/∂T at fixed composition:

    ∂gᵢ/∂vⱼ = the PT flash's Hessian (above),   ∂gᵢ/∂ln T = cᵢ,
    ∂r_E/∂vⱼ = −cⱼ             (PS: −gⱼ − cⱼ),
    ∂r_E/∂ln T = Cp/R − r_E    (PS: Cp/R),

with Cp the two phases' heat capacity at fixed composition. They follow
from H = Σᵢ(vᵢh̄ᵢⱽ + lᵢh̄ᵢᴸ) and h̄ᵢⱽ − h̄ᵢᴸ = −RT²·∂(ln φᵢⱽ − ln φᵢᴸ)/∂T.
For S there is also the mixing entropy:
s̄ᵢⱽ − s̄ᵢᴸ = −R·gᵢ − RT·∂(ln φᵢⱽ − ln φᵢᴸ)/∂T.

**Brent's method** ([numeric/roots.v](../numeric/roots.v)) is inverse
quadratic interpolation or the secant where they make progress, and
bisection where they don't (Brent 1973). On a smooth function it converges
superlinearly, and it is never much slower than bisection, so a jump in
H(T) only narrows the bracket onto it. It's slow on a multiple root, as
Brent's method is, but a flash's residual has none. Its tolerance is
relative (4ε|x|, plus xtol/2), so a root at 0 needs an xtol.

**A pure component's** H jumps at Tsat by the heat of vaporisation, so no
T gives an H inside the jump. There the Q-function's maximum is at the
kink, T = Tsat, with the vapour fraction the energy balance gives:

    β = (H_spec − Hᴸ(Tsat))/(Hⱽ(Tsat) − Hᴸ(Tsat)).

The flash finds Tsat with pvf, then answers this way for an H_spec
between the saturated liquid's and vapour's, within etol of either end.
Outside that range the answer is a single phase on its own side of Tsat,
found by Brent on that root alone. Above 1.01 Pc there is no Tsat, past
every model's critical point, so pvf isn't asked (M5a step 10): it can only
fail there, and for IAPWS-95's water at 30 MPa it took 8 ms to, 30 times
the rest of the flash. The answer is the single phase its failure led to,
bit for bit.

**A search that steps past the model's range** (M5a step 2). The single
phase's bracket steps T by 1.5 at a time, and the UV flash's bracket ln T by
ln 1.5. Where a step fails at a T where the model says it has no state
(`Branches.no_state`: IAPWS-95 below 251.165 K), `at_or_closer` halves it
back towards the last T that had one, up to 30 times: the answer lies
between. From liquid at 273.16 K and 1 kPa, the search went from Tsat,
280 K, to 186.7 K, with no state there, nor halfway back at 233.4 K; at
256.7 K there is. Any other failure is the search's, as before: a cubic has
no `Branches`, so it fails where, and as fast as, it always did. (Stepping
back on every failure, as first written, ran up to 30 more TV flashes in
each of the cubic trace's 709 failing UV flashes, M4's cold liquids.) But
UV's bracket does step back from every failure (M12 step 15): from CPA
water–n-hexane's 469 K it closes on the answer at 400 K from above, where
below a T near it the state needs a vapour too and the TV flash fails, its
steps taking 2, 3, 4 and more halvings. So a UV flash that fails costs up
to 30 TV flashes more a step again.
**A model that refuses a T** (M6 step 6). A γ–φ liquid is refused outside
its correlations' ranges (D4), and a flash says so as `no_volume_root`. The
bracket then steps back from that T towards the last, by halves, up to 40
times, and goes on from the farthest T the model takes. Only if the model
takes none is the specification outside its range. An equation of state
never refuses a phase there, so its brackets don't move.

**An invariant state** (M12 step 15). k compounds in k + 1 phases at a
fixed P have no freedom left (F = k − (k + 1) + 1 = 0), so the state is at
one T, where H and S jump, as a pure compound's do at Tsat. Water and
1-butanol's heteroazeotrope at 1 atm is one: two liquids and a vapour at
366.19 K, where an H between the two liquids' and the vapour–liquid
split's is no PT flash's at any T. Brent then closes on T* to round-off
with the balance off. From the PT flashes at its bracket's two ends, whose
phases (counted once where the same, within 1e-6 in every xᵢ) are the
k + 1 phases' starts, Newton ([flash/invariant.v](../flash/invariant.v))
solves, in ln xᵩ,ᵢ and ln T,

    Σᵢ xᵩ,ᵢ = 1                                  for each phase φ,
    ln xᵩ,ᵢ + ln φᵩ,ᵢ = ln x₀,ᵢ + ln φ₀,ᵢ          for φ ≥ 1 and each i,

(k + 1)k + 1 equations in as many unknowns, ln φ at x/Σx, so
∂ln φᵩ,ᵢ/∂ln xₗ = xₗ·dn[i][l]/Σx and ∂/∂ln T = T·∂ln φ/∂T. The fractions
then solve the balances, Σᵩ βᵩxᵩ,ᵢ = zᵢ and Σᵩ βᵩhᵩ = h (or s), each βᵩ
positive, else the specification isn't in the jump. T* must lie in the
bracket (to 1e-9: the PT flash's switch is 3.2e-10 of T below T*, its
stability test's tolerance), and with `verify` each phase is stable with
the others as trials. D9 names three phases at most, so k is 2: a binary.

**Newton's own state** (M6 step 6). Within a hundredth of a kelvin of an
azeotrope, H rises so steeply with T that the PT flash at the nearest double
to Newton's T can miss the balance: methanol–water at 1.39e-10 against
1e-10. Newton's own (v, ln T) meets it. So where the answer's balance is
off and the PT flash split, the answer is Newton's state from Brent's last
split, if it is one: each phase on its phase of lower G, the fugacities
equal to tol, the balance met to etol, both phases' amounts positive, and
with `verify` each phase stable with the other as a trial. The vapour is
the phase of lower mass density, as in a PT split.

## TV and UV flashes

`flash.tv(model, T, V, z)` finds P and the split from a molar volume, and
`flash.uv(fluid, U, V, z)` finds T, P and the split from a molar internal
energy and volume ([flash/tv.v](../flash/tv.v)). TV needs only a Model,
since the ideal gas's part of A is the same for any split at fixed T, and
nothing less, since it works in F(T, V, n): a caller with a fluid passes
`fluid.helmholtz()!`. UV refuses a fluid without one, saying why.

**Q-functions** (D5). At fixed T and V the equilibrium minimises A, and
Q(P) = G − P·V_spec has dQ*/dP = V(P) − V_spec, with V(P) the equilibrium
volume, which falls as P rises. At fixed U and V it maximises S, and
Q(T) = (A − U_spec)/T has dQ*/dT = −(U(T) − U_spec)/T², with U(T) the TV
flash's U, which rises with T. So each has a monotone residual to bracket,
as the PH flash does.

**TV, step by step.**
- **The feed as one phase:** its pressure P(T, V) comes from the model
  directly, and a PT flash there confirms the phase is stable and has this
  volume. If that PT flash splits instead, its split starts the Helmholtz
  minimisation below.
- **Otherwise,** ln P is stepped by ln 2 with PT flashes until
  V(P) − V_spec changes sign, and Brent narrows that to 0.1%.
- **The Helmholtz minimisation,** in the model's own variables. Over the
  vapour's mole numbers nⱽ and volume Vⱽ, with nᴸ = z − nⱽ and
  Vᴸ = V − Vⱽ, it minimises

      A/RT = Σ over phases [F(T, V, n) + Σᵢ nᵢ(ln(nᵢ/V) − 1)] + a constant,
      ∂/∂nᵢⱽ = (F_nᵢ + ln(nᵢ/V))ⱽ − (…)ᴸ = (μᵢⱽ − μᵢᴸ)/RT,
      ∂/∂Vⱽ = (F_V − n/V)ⱽ − (…)ᴸ = (Pᴸ − Pⱽ)/RT,

  with the Hessian the two phases' sums of F_nn + δᵢⱼ/nᵢ, F_Vn − 1/V and
  F_VV + n/V². It needs no volume root: only F(T, V, n) and its
  derivatives.
- **The start:** the PT split, the liquid keeping its volume, since it
  hardly compresses, and the vapour taking the rest of V.
- **The answer** is a verified PT flash at the pressure found, held to
  |V − V_spec| ≤ vtol·V_spec (vtol 1e-10).
- **The doubles** (M12 step 15). Brent stops once its bracket is about
  4ε|ln P|, a few ulps. Where V(P) is steep, a liquid with a trace of
  vapour just below its bubble pressure, those ulps move V by more than
  vtol: Wong–Sandler's acetone–water at exp(ln 300) K, 2.6e-11 of V an
  ulp, Brent's ends −1.3e-10 and +5.8e-10 off. So within 1e-6 of V (not at
  a jump, where a third phase lies between) the doubles between, up to 32,
  are flashed for one that meets vtol. Where V(P) is noise across them
  (MHV2's acetone–n-hexane, 2e-9: the trace's β is that ill-conditioned,
  whatever the PT flash's tol) none does, and the TV flash refuses.

**UV, step by step.**
- **Bracket:** ln T is stepped by ln 1.5 with TV flashes until
  U − U_spec changes sign, from the ideal gas's T for U_spec. That T can
  be far too low for a liquid's U, low enough that no TV flash at this V
  has an answer; then the search starts from 300 K, and where that has
  none either (M12 step 15), from the first of 330, 375, 469, 586 and
  732 K that has. These are liquids' V, which a higher T reaches: a liquid
  with a trace of vapour at exp(ln 300) K, whose V(P) no double P meets,
  starts at 330 K; two liquids' V, which below their own T needs a vapour
  too, three phases, at 375 K (PC-SAFT water–1-pentanol's at 360 K) and
  469 K (CPA water–n-hexane's at 400 K). Each T without one costs a failed
  TV flash, 0.7 to 8.7 s for these under gcc; below 300 K none answered.
  The bracket's steps then step back from any failure, as below.
- **Narrow:** Brent, to 0.1%.
- **Finish:** Newton.
  - For a split it works in (nⱽ, Vⱽ, ln T): the Helmholtz conditions plus
    r_U = (U − U_spec)/RT, with
    U = Σᵢ zᵢ(ΔH°f,ᵢ + ∫Cpᵢ dT − RT) − RT²·Σ F_T. With
    cᵢ = T(F_Tnᵢⱽ − F_Tnᵢᴸ) and c_V = T(F_TVⱽ − F_TVᴸ), the extra
    derivatives are
    ∂gᵢ/∂ln T = cᵢ, ∂g_V/∂ln T = c_V, ∂r_U/∂nᵢⱽ = −cᵢ, ∂r_U/∂Vⱽ = −c_V
    and ∂r_U/∂ln T = Cv/R − r_U, with Cv = Σᵢ zᵢ(Cpᵢ − R) − RT·Σ(T·F_TT +
    2F_T).
  - For one phase it works on U(T) at this V, from F alone.
- **The answer** is a verified TV flash at the final T, held to
  |U − U_spec| ≤ etol·RT.

**Why not start with the one-phase Newton.** Newton on the one phase's U(T)
from the start would save the bracket, but it can run far. From a split's
U it found a one-phase answer at 5035 K, where the test data's quadratic
Cp has turned negative (n-butane's at 3290 K) and U(T) falls again. The
bracket finds the nearest change of sign instead.

**A pure component** inside its saturation dome has P = Psat(T), from tvf,
and β = (V − Vᴸ)/(Vⱽ − Vᴸ). Outside it, the one phase's pressure is P(T, V),
on the root of that volume.

**Conditioning.** A liquid's P moves V little, so V moves P a lot: by the
bulk modulus over P, a factor of a thousand here and there. `thermo`'s V
differs from reflux's by about 1e-11, which is 1e-8 in a liquid's P, so
the round trips start from reflux's own V and U.

## The robustness sweep

`sweep` runs PT flashes of random PR mixtures (D8) and checks each answer
from scratch, without trusting the flash's own tests.

**The points** come from splitmix64 (Steele, Lea & Flood 2014), seeded, so
they're the same on every platform:
- a u64 to f64 in (0, 1) is (⌊u/2¹¹⌋ + ½)/2⁵³, never 0;
- 2 to 10 compounds, drawn without replacement from the 640 with Tc, Pc,
  ω, M and an ideal-gas Cp;
- T = T_min·(T_max/T_min)^u, and P likewise: log-uniform over 100–1000 K
  and 0.1–1000 bar;
- zᵢ = eᵢ/Σe with eᵢ = −ln uᵢ, exponential draws, which makes z uniform
  over the simplex.

**Stability is judged from scratch.** `flash.stability` only searches, from
its own trials and five random compositions drawn the same way. At every
composition w its trials reach, the sweep computes

    tpd(w) = Σᵢ wᵢ(ln wᵢ + ln φᵢ(w) − ln xᵢ − ln φᵢ(x))

from the model's phases alone (`thermo.solve_tp`'s, for a cubic), each at
its root of lower G, and the
lowest tpd is the verdict. A negative tpd at any w shows that x lies above
some phase's tangent plane, so x is unstable. A phase of a converged split
is no use as a trial for the other: it sits on that phase's tangent plane,
a stationary point with tm = 0.

**One phase** must have no tpd below −1e-10, the flash's own tolerance.

**A split** must satisfy criterion 3:
- 0 < β < 1;
- the phases differ, some |ln(yᵢ/xᵢ)| ≥ 1e-4, since two copies of a stable
  feed pass every other check;
- |β·yᵢ + (1 − β)·xᵢ − zᵢ| ≤ 1e-12;
- |ln yᵢ + ln φᵢ(y) − ln xᵢ − ln φᵢ(x)| ≤ 1e-10, except where xᵢ or yᵢ is
  below `trace_floor`;
- |Σx − 1| and |Σy − 1| ≤ 1e-14;
- neither phase with a tpd below −1e-8.

**A third phase** (`more_phases`) is proved, not taken on trust. Unverified,
the flash returns the first split it found, which is the one the verified
flash found first and refused. One of its phases must have a tpd below
−1e-8.

## Petroleum cuts

An oil isn't a list of compounds, so a part of it is known by where it boils and how dense it
is, and made into a compound's record from those two (M16's D8 to D11). Nothing after the
reader knows it isn't one. [components/petroleum.v](../components/petroleum.v) has the
estimates, [assay.v](../components/assay.v) the curves, and
[flowsheet/petroleum.v](../flowsheet/petroleum.v) their tables in a file.

### The estimates

Tb is the normal boiling point in K, S the specific gravity at 60 °F, S = 141.5/(API + 131.5)
from an API gravity, and Watson's K = (1.8·Tb)^⅓/S.

**The critical point,** by Kesler and Lee (1976), Tc in K and Pc in bar:

    Tc = 189.8 + 450.6·S + (0.4244 + 0.1174·S)·Tb + (0.1441 − 1.0069·S)·10⁵/Tb

    ln Pc = 5.689 − 0.0566/S
            − (0.43639 + 4.1216/S + 0.21343/S²)·10⁻³·Tb
            + (0.47579 + 1.182/S + 0.15302/S²)·10⁻⁶·Tb²
            − (2.4505 + 9.9099/S²)·10⁻¹⁰·Tb³

**The acentric factor,** with θ = Tb/Tc. Up to θ = 0.8 it's the ω that makes Lee and Kesler's
vapour pressure 1 atm at Tb, P in atm:

    ω = (−ln Pc − 5.92714 + 6.09648/θ + 1.28862·ln θ − 0.169347·θ⁶)
        / (15.2518 − 15.6875/θ − 13.4721·ln θ + 0.43577·θ⁶)

and above it Kesler and Lee's own fit, for the heaviest cuts:

    ω = −7.904 + 0.1352·K − 0.007465·K² + 8.359·θ + (1.408 − 0.01063·K)/θ

**The molar mass,** by Riazi and Daubert (1987), g/mol:

    M = 42.965·exp(2.097·10⁻⁴·Tb − 7.78712·S + 2.08476·10⁻³·Tb·S)·Tb^1.26007·S^4.98308

**The gas's heat capacity,** by Kesler and Lee, kJ/(kg·K), which M makes molar. It's a
`Polynomial`, its range 200 to 1000 K:

    Cp = −1.41779 + 0.11828·K − (6.99724 − 8.69326·K + 0.27715·K²)·10⁻⁴·T − 2.2582·10⁻⁶·T²
         − F·[1.09223 − 2.48245·ω − (3.434 − 7.14·ω)·10⁻³·T − (7.2661 − 9.2561·ω)·10⁻⁷·T²]

    F = [(12.8 − K)·(10 − K)/(10·ω)]² for K from 10 to 12.8, and 0 outside

A number the file gives takes its estimate's place, here and in the estimates after it: a
measured Tc moves ω.

**Why these.** Step 0 of M16 tried four sets on reflux's own hydrocarbons. A cut is used for its
vapour pressure, and there Kesler and Lee's errors in Tc, Pc and ω cancel best: 2.8 % on
average 50 K below the boiling point, against 3.3 to 4.9 %. Their molar mass drifts with
the boiling point, and Riazi and Daubert's of 1987 doesn't.
[data-quality.md](data-quality.md#petroleum-cuts-estimates-m16) has each one's error.

**What's refused:** estimates that aren't a fluid's. Tc has to be above Tb and Pc above 1 atm,
and the heat capacity positive from 200 to 1000 K. A cut outside the ranges Riazi and Daubert
give, 20 to 560 °C and S from 0.630 to 0.973, solves with a warning.

**What a cut hasn't got,** and isn't given (D11): a formula, a heat of formation or an entropy,
groups, or a thermal conductivity. `Props.absolute` is false with one in the mixture, and
differences between states of one composition are right.

**Its viscosity and surface tension** are estimates too ([transport/oil.v](../transport/oil.v), D11 as
amended in step 12), and take their places in a mixture's rules as a compound's correlations do:

- **The liquid's viscosity** is Twu's (1985). He has the kinematic viscosity ν of the *n*-alkane that
  boils where the cut does, at 100 and 210 °F, moved by how much denser the cut is than that
  alkane. Between those two temperatures and beyond them it's the ASTM's line (D341),
  ln ln Z = a + b·ln T, with Z near ν + 0.7 in mm²/s. ρ is Rackett's, through the density at 60 °F.
- **The gas's** at low pressure is Lucas's formula with no dipole.
- **Surface tension** is the API's procedure 10A3.2, σ = 673.7·(1 − Tr)^1.232/K_W, in mN/m, with K_W
  Watson's K.

`docs/data-quality.md` has each one's error on 141 hydrocarbons.

### Curves cut up

A distillation curve is temperatures T against the volume distilled v, straight between its
points.

**ASTM D86** boils a sample in a flask, without the stages a true boiling point needs. The method
of the API's Technical Data Book of 1987 (Riazi and Daubert's) makes each into the other, both
in K, at seven volumes:

    TBP = a·T^b

| v, % | 0 | 10 | 30 | 50 | 70 | 90 | 95 |
|---|---|---|---|---|---|---|---|
| a | 0.9177 | 0.5564 | 0.7617 | 0.9013 | 0.8821 | 0.9552 | 0.8177 |
| b | 1.0019 | 1.0900 | 1.0425 | 1.0176 | 1.0226 | 1.0110 | 1.0355 |

T there is read off the measured curve, so its points needn't be at those volumes. At least two
of the seven must lie within what was measured. Past 95 % there's no method, and what was
measured there is left out. Each volume is converted alone, so a curve that's nearly flat can
come out falling, which is refused.

**Both ends** carry on in the straight line of the curve's last two points, to v = 0 and to 1.

**The cuts** are n parts of equal volume. Each boils at its part's mean,

    Tbₖ = n·∫ T dv, from (k − 1)/n to k/n,

exact, since the curve is straight between its points. The means put together again are the
curve's own. One Watson K does for them all, which makes each one's density Sₖ = (1.8·Tbₖ)^⅓/K.
The whole weighs what its parts do, ΣSₖ/n = S, so

    K = Σ (1.8·Tbₖ)^⅓ / (n·S).

Of equal volumes, a cut's share of the mass is Sₖ/ΣSⱼ, and of the moles (Sₖ/Mₖ)/Σ(Sⱼ/Mⱼ).

**A curve's name stands for its cuts** wherever a table goes by component (`Spread`): an amount by
moles is shared by the moles' shares, one by mass by the mass's, and anything else is each
one's alike. So F·zₖ is linear in what the file gives, and the derivatives by it are exact:
the row of the curve's number is each cut's row times its share.

**Varied.** Every property rests on what a cut is made from. `Loaded.with` reads the whole file
again for one, on the data it has open, and `slopes` has no exact derivative by it, so a study's
and an optimiser's are whole solves differenced (M8's D10). A specification would need the
components remade inside a block's iteration, and is refused.

## Units of measure

`quantity` is where numbers with units come in (M4's D10). Since M9 (its
D3) it has a dimension algebra, so a unit can be compound and every unit
knows its dimension.

**A dimension** is the exponent of each SI base unit, kg, m, s, K, mol and
A: a pressure is kg·m⁻¹·s⁻². The exponents are exact rationals p/q in
lowest terms, with |p| and q at most 10⁶, so that bar^0.5 squared is bar
again exactly, and no sum or product of two in range overflows 64 bits; one
out of range is refused. The ampere is there for the coulomb, and so for the
Faraday constant. Each of M4's named dimensions is one of these, and a
difference has its absolute quantity's: ΔT is K, ΔP is kg·m⁻¹·s⁻². A
dimension is written in base units, its positive powers over its negative
ones, as kg/(m·s²), mol/(kg·s), kg^(1/2)/(m^(1/2)·s) or 1, and that text
reads back as the same dimension with scale 1.

**A unit** is a scale on a dimension. Each symbol is a row of one table,

    SI = (x + pre)·scale + post,        x = (SI − post)/scale − pre

A scaled unit has pre = post = 0. Celsius and Fahrenheit shift before they
scale, and gauge pressures add a standard atmosphere after:

    T/K  = t/°C + 273.15
    T/K  = (t/°F + 459.67)·5/9
    T/K  = (T/°R)·5/9
    P/Pa = (P/barg)·10⁵ + 101325
    P/Pa = (P/psig)·6894.757… + 101325

A temperature or pressure *difference* uses the same scales with no
offset: 9 degF of ΔT is 5 K, and there are no gauge differences.

The scales that aren't SI prefixes, minutes or hours are built from the
exact definitions in NIST SP 811 (2008), appendix B. None is a rounded
number typed in:

| Unit | Definition |
|---|---|
| pound | 0.45359237 kg |
| inch | 0.0254 m, so the foot is 0.3048 m |
| standard gravity g₀ | 9.80665 m/s² |
| psi | lbf/in², with lbf = pound·g₀: 6894.757293… Pa |
| atm | 101325 Pa; the torr is 1/760 of it, 133.322368… Pa |
| conventional mmHg | 13.5951 g/cm³ · g₀ · 1 mm = 133.322387415 Pa, 1.4e-7 above the torr |
| IT Btu | 1055.05585262 J, so Btu/lb is exactly 2326 J/kg |
| IT kilocalorie | 4186.8 J |
| US gallon | 231 in³ |
| horsepower | 550 ft·lbf/s = 745.699871… W |
| pound-mole | 453.59237 mol: a pound's worth of moles |
| IT calorie | 4.1868 J |
| metric ton (t) | 1000 kg |
| day (d) | 86400 s |
| poise (P) | 0.1 Pa·s, for the centipoise |

SP 811 prints some of the factors built from them (psi, mmHg, torr, lb/h,
gal/min, Btu, Btu/h, hp) to 7 figures, and reflux's values round to them.

The symbols are the SI units m, kg and g, s, K, mol, A, C, L, N, J, W, Pa
and P; in, ft, t, lb, min, h, d, lbmol, gal, cal, kcal, Btu, hp, bar, atm,
psi, psia, mmHg and torr; the temperatures degC, °C, degF, °F and R; the
gauge pressures barg and psig; and %. Of these, m, g, s, K, mol, A, C, L,
N, J, W, Pa, bar and P take the prefixes G, M, k, h, d, c, m, µ (or μ, or
u) and n. The kilogram is a symbol of its own, so that it is exactly 1. Pico and smaller are left out, so
that "ps" can't read as a picosecond where psi was meant.

**A compound unit** is read by

    unit     := factor (("*" | "·") factor | "/" factor)*
    factor   := ("1" | symbol | "(" unit ")") [exponent]
    exponent := digits right after a symbol (m3), superscripts (m³, s⁻¹),
                or "^" and an integer, a decimal or "(p/q)" (bar^-2, bar^0.5)

- **Its scale** is the product of its numerator's scales over the product of
  its denominator's, in one division at the end, as M4's table computed
  kmol/h = 1e3/3600. A whole power is a repeated product, so cm³ is
  0.01·0.01·0.01, the same bits on every platform; a fractional one is
  `math.pow`, the C library's. (From the fourth power, `math.pow` is
  sometimes an ulp nearer the exact value, but Windows' and Linux's
  libraries differ.) So every unit M4 read, read now through the algebra,
  gives M4's bits.
- **Division goes left to right,** so J/mol/K is J/(mol·K). A * after a / is
  refused as ambiguous: kmol/kg*h might mean kmol/(kg·h) or kmol·h/kg.
- **Offsets only standing alone.** °C, °F, barg and psig keep their offsets
  only as a whole unit of an absolute temperature or pressure. In a compound
  unit °C is a kelvin of difference and °F 5/9 K, as in kJ/(kg·°C), and a
  gauge pressure is refused.
- A scale must be finite and above zero, and parentheses nest at most 16
  deep.

Reading is strict:
- the text is a number, whitespace and one unit;
- the number is what `strconv.atof64` reads, and must be finite;
- only a fraction may be a bare number;
- an absolute T or P must be above zero.

A unit that isn't one gets the closest of the dimension's common units
(M4's): those within two edits (Levenshtein, ignoring case), nearest first,
at most three. A unit of another dimension is named by what it is a unit
of: a named dimension, a common one (energy, viscosity, molar entropy, …),
or else its base units, as in "kmol/(kg*h) is a unit of mol/(kg·s), not
molar flow". A unit that doesn't parse says why and at which character.

## Expressions

`expr` is reflux's one expression language (M9's D1, D2 and A9): a rate
law, a rate constant, an adsorption term, later a pressure drop or a design
specification. An expression is parsed into a tree and never evaluated as
text. Every name in it is bound, every node has a dimension, and the tree
writes itself back.

**The grammar,** loosest first:

    expr   := term (("+" | "-") term)*
    term   := factor (("*" | "·" | "×" | "/") factor)*
    factor := ("-" | "+") factor | power
    power  := atom ["in" unit] ["^" factor]
    atom   := number [unit] | name | name "[" key "]" | function "(" expr ")"
              | "(" expr ")" ["[" unit "]"]
    name   := word ["." word] | quoted "." word

So ^ binds tighter than a minus sign and to the right, and · and / go left
to right, as in Python and SymPy: −x^2 is −(x²), x^-2 is x⁻², a^b^c is
a^(b^c), and a/b·c is (a/b)·c. − (U+2212) is a minus too. Whitespace,
line breaks included, goes anywhere between tokens.

**A number's unit** follows it after a space and runs to the next space, or
to a ) or , that isn't its own: `exp(-240.1 kJ/mol / (R*T))`. Or it's in
brackets, `240.1 [kJ/mol]`. The number becomes its SI value as it's read,
by `quantity`'s scale, and its node has the unit's dimension. A word after a
number that is also a name here is refused rather than guessed: "2 R" could
be two rankines or twice the gas constant, so it asks for 2*R or 2 [R]. A
unit with an offset (°C, °F, barg, psig) after a number is refused, since in
arithmetic its offset would be wrong; in a compound, °C is a kelvin of
difference and reads. Two values side by side, with no operator, are
refused: "2T", "2 T", "T (P)".

**A reading** (D2, as amended before M9 step 10) is a value's number on a
unit's scale, a pure number, so that a correlation goes in as its source
prints it: `0.85 - 0.0018*(T in degC)` is the tutorial's X = 0.85 − 0.0018 T
with T in °C, and `log10(P in mmHg)` is Antoine's. With `quantity`'s
SI = (x + pre)·scale + post, the reading of a value v is

    x = (v − post)/scale − pre,

T in °C being T − 273.15 K over 1 K, and P in barg (P − 101325 Pa)/10⁵ Pa.
It's the one place an offset applies, and these rules keep it there:
- `in` takes the name, member or bracketed group just before it, as a unit
  binds to its number: `0.0018*T in degC` is `0.0018*(T in degC)`, and
  `T in degC ^ 2` squares the reading. A number before `in` is refused,
  as "2 in degC" (after a number, `in` alone is still the inch).
- The unit must have the value's dimension.
- A unit with an offset reads only a context variable, T or P, which is
  absolute: `(T - 300 K) in degC` is refused, since a difference reads in
  K, and so are a family member and a definition, which may be differences.
- A reading renders as `(T in degC)` in plain text, `(T in °C)` in Unicode
  and `\left(T\ \mathrm{in}\ \mathrm{{}^{\circ}C}\right)` in LaTeX,
  always in parentheses, so that it reads as one value wherever it stands.
- `in` is reserved, so no definition can take it. A reading that repeats
  is named once by a definition, `t = "T in degC"`; there is no declaration
  for a whole expression, which would rebind T and let `T/300` through.
- A sum of a pure number and a temperature or pressure, or a pure number
  asked for and a temperature given, is refused with the reading
  suggested: likeliest, a correlation typed as printed without one.

The tape computes a reading as the tree does, the three operations in
order, skipping only x − 0 and x/1, which change no bit; its derivative is
1/scale.

**A group may take a unit** in brackets after it, `(85 - 0.18*(T in degC))
[%]`: the group's value times the unit's scale, with the group's dimension
times the unit's, as a number's unit does for a number. Only in brackets,
so that a word after a group is still two values side by side; a unit with
an offset is refused there as after a number.

**Names** are letters, digits and _, starting with a letter, and bind to:
- the context's variables, such as T and P, and its families' members, by
  any key the context gives a member, so p[CH4], p[Methane] and
  p['74-82-8'] are the same input. A key with other characters is quoted;
- a definition, by name;
- a built-in constant, at the 2019 SI's exact value:

| Name | Value | Unit |
|---|---|---|
| R | N_A·k_B = 8.31446261815324, exactly | J/(mol·K) |
| N_A | 6.02214076e23 | 1/mol |
| k_B | 1.380649e-23 | J/K |
| h | 6.62607015e-34 | J·s |
| F | N_A·e = 96485.3321233100184…, exactly | C/mol |
| c | 299792458 | m/s |
| g_n | 9.80665, standard gravity | m/s² |
| p_std | 1e5, the standard pressure, 1 bar | Pa |
| pi | π | |

- the functions exp, ln, log10, sqrt and abs, each of one argument. log is
  refused as ambiguous, with ln and log10 offered.

A name that binds to nothing is refused, with the closest names within two
edits.

**A flowsheet's names** (M8's D3) have one dot: a stream's or a unit's
name, then one of its variables, as the file names them. A scope that
isn't a word is quoted, `'let down'.T`, and no space goes either side of
the dot. Each is an input slot, filled from a solution:

| Name | Dimension | Its value |
|---|---|---|
| `s.T`, `s.P` | temperature, pressure | the stream's |
| `s.F` | molar flow | Σ nᵢ |
| `s.n[X]` | molar flow | X's flow nₓ |
| `s.y[X]` | none | nₓ / Σ nᵢ, of the whole stream; none where Σ nᵢ = 0 |
| `s.h` | molar enthalpy | the stream's, on the fluid's reference |
| `s.vf` | none | its vapour fraction, β |
| `u.duty`, `u.work` | power | the unit's energy stream of that name |

A component answers to the file's name, its compound's name, CAS number and
aliases, and its formula where no other component has it, which is what it
renders as; otherwise the file's name. A unit names its energy streams
before it calculates (`Energies`), so an adiabatic reactor has no duty to
name, and a mixer nothing. A name that isn't there is refused by what's
wrong: a scope that isn't there ("no stream or unit prodct here", with
product.T offered), a variable its scope hasn't ("stream product has no TT:
it has T, P, F, h, vf, n[…], y[…]"), a scope alone ("product is a stream:
name one of its variables"), or a variable without its scope ("n is a
stream's: say whose, as feed.n[CH4]"). Plain text writes a quoted scope
back quoted; LaTeX writes a scope upright, `\mathrm{let\ down}.T`.

**A value, or why there's none** (M8's D9). `Expr.value` computes what `eval`
does, in its order and to its bits, but refuses, at the node and in words,
where `eval` would give ±∞ or NaN:

| Node | Refused when | Saying |
|---|---|---|
| an input | it's NaN | it has no value here, and why if the caller knows: "gas has no flow" |
| a/b | b = 0 | it divides by b, which is zero here |
| ln a, log10 a | the result isn't finite (a ≤ 0) | a, and that a logarithm needs a number above zero |
| sqrt a | a < 0 | a, which is negative here |
| a^b | 0^(b < 0), or a < 0 and b not whole | which |
| anything else | the result isn't finite | that it's too large for a number |

Tutorial 2's product conversion, (in − out)/in with none in, is the first
division's refusal, not −∞.

**Equations** are two expressions with `=`, `<=` or `>=` between them (`≤`
and `≥` too): a spec's target (D5) or an optimisation's constraint (D13).
The relation is found outside brackets and quotes; none, two, a strict `<`
or `>`, or `==` is refused. Each side is parsed with the other blanked, so
its lines and columns are the whole text's, and the two must have one
dimension.

**Definitions** name expressions for reuse, in any order. Each may use the
others but not itself through any chain, found by a depth-first walk that
reports the chain: "u uses itself: u → v → w → u". A definition can't take
the name of a function, a constant, a variable or a family. Definitions are
checked in an order where each follows what it uses.

**Dimensions,** node by node, in the tree's order, where every operand
comes before its use:

| Node | Dimension |
|---|---|
| number | its unit's, or none |
| a + b, a − b | a's, which must be b's |
| a·b, a/b | a's times or over b's |
| −a, abs(a) | a's |
| sqrt(a) | a's to the ½ |
| exp(a), ln(a), log10(a) | none, and a must have none |
| a^b | b must have none. If a has none, none. If a has one, b must be a fixed value, folded from numbers, constants and fixed definitions, and a fraction p/q with q ≤ 10⁶ within 1e-12 (by continued fractions: 1/3, 2.5, 1.37), and the result is a's to the p/q |

A place that needs a dimension asks with `must_be`: "a rate per mass of
catalyst must be a mol/(kg·s), but this is a mol/(m³·s)". DWSIM's
`exp(-240100/8.314/T)` is refused here: its argument is in 1/K.

**A number that looks like a constant** is flagged, not refused: one with a
constant's dimension within 1% of it but not equal, such as 8.314
J/(mol·K) for R, with how far it is. A paper fitted with 8.314 may still
write it (D2). The standard pressure is left out, since a pressure near
1 bar, 1 atm say, usually means what it says.

**Writing back.** Three styles from one walk, with the same precedence:
- **plain,** in the language's own syntax, which reads back to the same
  tree, node for node. So it keeps the tree's grouping, not just its value:
  a + (b + c) and a·(b/c) keep their parentheses, being other trees than
  a + b + c and a·b/c;
- **Unicode,** for a terminal: · for a product, superscripts for a whole
  power (x², x⁻¹), a trailing number in a name as a subscript (k₁), a
  formula's digits as subscripts (p_CH₄), Greek names as letters (θ), π, p°
  and gₙ. 4.22e15 is 4.22·10¹⁵, so it binds as a product and keeps its
  parentheses as a divisor or a base. A number with a unit keeps its
  parentheses as an operand of ·, / or a minus sign, so that its unit never
  runs into the operator after it: (4.22·10¹⁵ kmol/(kg·h))·exp(−(240.1
  kJ/mol)/(R·T));
- **LaTeX,** for a notebook: \frac, \cdot, ^{}, \left( \right), \exp, \ln,
  \log_{10}, \sqrt, \left| \right|, 4.22 \times 10^{15}, units in
  \mathrm{}, species as p_{\mathrm{CH_{4}}}.

**Powers** are a^b by `raise`: a whole power up to 16 as a repeated
product, a negative one as 1 over that, and any other by `math.pow`. The
product's bits are the same on every platform, where `math.pow` is the C
library's, and the tree and the tape both raise this way.

### The tape

Expressions are compiled for speed into a tape (D5, as step 0 amended it):
a flat array of operations on slots, one slot per operation, every operand
before its use. Several expressions compile onto one tape, so what they
share is computed once.

**Compiling,** node by node:
- **Folding:** an operation whose operands are all constants is computed
  as eval would, and becomes a constant.
- **Merging:** an operation identical to one already there (its kind, its
  operands, its constants) is that one. + and · put their operands in
  order first, which IEEE arithmetic allows exactly. A definition is
  compiled once, whatever uses it, so a chain of definitions each using the
  next twice compiles in linear time.
- **Fusing,** each keeping the tree's arithmetic to the bit:

| Tree | Tape | Why the bits are the same |
|---|---|---|
| x + c, c + x | addc(x; c) | + commutes exactly |
| x − c | addc(x; −c) | x − c is x + (−c), and negation is exact |
| c − x | csub(x; c) | the same operation |
| c·x, x·c | mulc(x; c) | · commutes exactly |
| x/c, c/x | divc(x; c), cdiv(x; c) | the same operations |
| exp(d/x) | aexp(x; 1, d) | 1·y is y |
| c·exp(d/x) | aexp(x; c, d), if the exponential isn't scaled already | the same operations |
| exp(c + d/x), exp(c − d/x) | expl(x; c, ±d) | c − d/x is c + (−d)/x, exactly |
| a^c, c fixed | powc(a; c) | `raise` both ways |

  So Arrhenius' A·exp(−E/(R·T)) is one operation on the slot of R·T, which
  every such term shares, and an equilibrium constant's exp(30.42 −
  27106 K/T) is one operation on T's.
- **Pruning:** what no output uses is dropped. Then the constants go
  first, the inputs used next, and the operations after, in order.

**Evaluating** writes each slot's value into a buffer the caller owns,
whose constants were put in place once when it was made. Nothing is
allocated. The tape's value is eval's, to the bit.

**The gradient** comes from one reverse sweep after an evaluation, carrying
an adjoint per output in each slot, so every output's derivative with
respect to every input comes at once. Each operation adds its adjoint times
its local derivatives to its operands':

| Operation, v its value | ∂v/∂a | ∂v/∂b |
|---|---|---|
| a + b, a − b | 1 | 1, −1 |
| a·b | b | a |
| a/b | 1/b | −v/b |
| a^b | b·v/a (b·a^(b−1) at a = 0) | v·ln a (0 where v = 0) |
| −a | −1 | |
| exp(a), ln(a), log10(a) | v, 1/a, 1/(a·ln 10) | |
| √a, \|a\| | 1/(2v), sign(a) | |
| a^c | c·v/a (c·a^(c−1) at a = 0) | |
| a + c, c − a, c·a, a/c, c/a | 1, −1, c, 1/c, −v/a | |
| c·exp(d/a), exp(c + d/a) | −v·d/a² | |

An input no output uses has a derivative of 0.

## Reactions

M9 step 4: a compound's formula, equations read and balanced, a set's
independence, and each reaction's standard properties and K(T).

### Formulas

[chem/](../chem/chem.v) knows the elements: their symbols, and CIAAW's
standard atomic weights of 2021, abridged, with the conventional value for
an element whose weight is an interval. A formula is element counts, by
atomic number, read from:

- **a formula,** element symbols each with a whole count after it if not 1,
  and groups in ( ) or [ ] with a count after them: CH3OH, C2H5OH,
  CH3(CH2)2CH3. Case matters, so Co is cobalt and CO carbon monoxide. A
  fractional count is refused: no compound has a fraction of an atom.
- **a SMILES string** ([chem/smiles.v](../chem/smiles.v)): atoms in the
  organic subset (B C N O P S F Cl Br I, aromatic b c n o p s) and in
  brackets (isotope, element, chirality, hydrogens, charge, class), bonds,
  branches, ring bonds (`1`, `%12`) and dots. An organic-subset atom takes
  OpenSMILES' implicit hydrogens: enough to bring the sum of its bond orders
  v to its lowest normal valence that holds them (B 3; C 4; N 3, 5; O 2;
  P 3, 5; S 2, 4, 6; halogens 1), and none if none does. An aromatic atom
  gives one bond to its ring, so it takes max(0, V₀ − v − 1), V₀ its lowest
  valence: benzene's c one, pyridine's n none, furan's o and thiophene's s
  none. A bracket atom has the hydrogens it says. The net charge is the
  bracket atoms' charges summed.

A formula is written in Hill's order: carbon, then hydrogen, then the rest
by symbol; without carbon, every element by symbol, hydrogen among them.

**A compound's formula** ([components/formula.v](../components/formula.v))
comes from its file's three sources: its structure (ChemSep's, with the -
that marks a ring's ends and the spaces between groups dropped), its SMILES
string, and its molar mass. It's the formula two of them agree on: the
structure's and the SMILES's if they're equal, otherwise whichever of them
weighs the file's molar mass, to

    |Σ nₑ Aₑ − M| ≤ 2·10⁻⁴ M,

which is the most ChemSep's older atomic weights move a mass (sulfur's
32.065 against 32.06). A hydrogen more or less is beyond that below
5,000 g/mol. A compound with no formula two agree on, a mixture's
pseudo-compound, can't react.

### Equations

[kinetics/equation.v](../kinetics/equation.v) reads an equation, `CH4 +
H2O = CO + 3 H2`: terms joined by + on each side of one =, each a species
with a coefficient before it if not 1. An arrow is refused: whether a
reaction runs both ways is its rate law's to say.

- **A coefficient** is a whole number, a decimal or a fraction, read
  exactly, and may touch its species (3H2) unless the whole term is a
  species' name (1-butene).
- **A species** is found ([kinetics/species.v](../kinetics/species.v)) by
  its name or an alias, ignoring case, by its CAS number, or by its
  formula, read as above, so CH3OH, CH4O and HOCH3 are methanol. A name
  that two species answer to, or a formula two share (ethanol's and
  dimethyl ether's), is refused, and so is a name not found, with the
  closest names and formulas. Quotes hold a name with a + or an = in it.
- Each species appears once: twice on one side, or on both sides, is
  refused.

The coefficients ν are signed, below zero on the left, and exact.

**Balance.** For each element e, and for the charge z where any species
has one,

    Σ_left |νᵢ| nₑᵢ = Σ_right νᵢ nₑᵢ,

exactly. An equation that doesn't balance is refused with each element's
counts on each side, and a suggestion from the element matrix's null
space. With A the matrix of counts (an element per row, the charge last, a
species per column), the balanced coefficients are the vectors ν with
A·ν = 0, found by exact elimination to reduced row echelon form:

- **one direction:** scaled to the smallest whole numbers, signed so that
  the first species keeps its side, and suggested. A species with 0 is left
  out, and one whose sign changed is moved, each said;
- **none:** no coefficients would balance it. An element on one side only
  is named;
- **more than one:** the species balance in that many independent ways, so
  there's no one equation to suggest.

### Independence

A set of reactions is independent if its stoichiometric matrix (a reaction
per row) has full rank. [kinetics/dependence.v](../kinetics/dependence.v)
eliminates one reaction at a time, exactly, against the independent ones
before it, carrying each row's makeup, the combination of reactions it is.
A reaction reduced to nothing is a combination of earlier ones:

    0 = Σⱼ mⱼ νⱼ,  mₖ = 1   ⇒   νₖ = Σ_{j<k} (−mⱼ) νⱼ

so the owner's overall reforming reaction is steam reforming plus the
shift. That's fine for kinetics, each reaction having its own rate, and
refused for an equilibrium over reactions (step 7).

### Standard properties and K(T)

At a standard state of the ideal gas at 1 bar (D7),
[kinetics/standard.v](../kinetics/standard.v) takes each species' H and S
as thermo's `Fluid` does,

    H°ᵢ(T) = ΔH°f,i + ∫_T°^T Cp,i dT,    S°ᵢ(T) = S°ᵢ + ∫_T°^T Cp,i/T dT,

with T° = 298.15 K, and

    ΔH° = Σ νᵢ H°ᵢ,   ΔS° = Σ νᵢ S°ᵢ,   ΔG° = ΔH° − TΔS°,
    ln K = −ΔG°/RT,   d ln K/dT = ΔH°/RT²,

with R = N_A·k_B = 8.31446261815324 J/(mol·K), expr's built-in constant,
since K appears in rates that use it. K is on activities p/1 bar.

**What a rate's workspace keeps** (M8's D11,
[kinetics/evaluate.v](../kinetics/evaluate.v)). The two integrals are
quadratures for most compounds: 521 of the database's 640 give Cp as
ChemSep's equation 16, A + exp(B/T + C + D·T + E·T²), which has no
antiderivative in closed form. So `Kinetics.fill` computes each K only
when T has moved since the workspace's last fill, which an isothermal
reactor's never does, and at a new T it integrates each species once,
however many reactions it's in. Each reaction then sums its species' H° and
S° exactly as above, in the same order, so a K kept or shared is the K
`Reaction.standard` gives, to the bit. A fill that fails keeps nothing.

**The check against ΔG°f.** In a balanced equation the elements' entropies
cancel, so a data set whose ΔG°f agrees with its ΔH°f and S° gives

    Σ νᵢ ΔG°f,i = ΔH°(T°) − T°ΔS°(T°),

and `formation_gap` is the difference. For a compound alone
([components/formation.v](../components/formation.v)) the gap is

    ΔG°f − [ΔH°f − T°(S° − Σₑ nₑ S°ₑ)],

with the elements' entropies in their reference states from CODATA's key
values (H₂, N₂, O₂, F₂ and Cl₂ gases, Br₂ liquid, I₂ solid, each per atom;
graphite, rhombic sulfur, silicon, liquid mercury, and the noble gases).
The data-quality report lists every compound over 1 kJ/mol.

**ChemSep's standard states are mixed.** Its S° for H₂, H₂O, CO, CO₂, N₂ and
NH₃ are 0.10 to 0.11 J/(mol·K) below thermo's 1-bar values, as 1-atm values
are (R ln 1.01325 = 0.109), while methane's and methanol's are at 1 bar.
reflux takes the files as they are, so reforming's K is about 4% below
what consistent 1-bar data would give. The differences from thermo's data
are recorded in the tests.

### Rate laws and sites

M9 step 5 ([kinetics/law.v](../kinetics/law.v),
[kinetics/kinetics.v](../kinetics/kinetics.v)), as
[kinetics.md](kinetics.md) designs it (D4, D6).

**A rate's context** has T and P; each species' partial pressure p,
fugacity f, concentration c and mole fraction y; and each reaction's K at
1 bar from its Gibbs energies (D7), `Keq[reforming]`, a pure number. Not
`K`, which would make every number in kelvins ambiguous by D2's rule. A
species is a member by the name it's written with in the equations, so
methanol written CH3OH renders as p_CH₃OH, and answers to that, its name,
its aliases, its CAS number and its formula in Hill's order where no other
species shares it.

**Structured forms write text.** Each form keeps its structure, for its
checks and for a site every reaction on it shares, and writes the
expression a user would type for it, which `expr` parses. So a structured
rate and the same rate typed are the same tree (D4), and the constants keep
the numbers and units as written, rendering as the paper prints them. Each
constant becomes a definition:

| Form | Text |
|---|---|
| Arrhenius | A·exp(−Eₐ/(R·T)), or centred: k_ref·exp(−Eₐ/R·(1/T − 1/T_ref)) |
| van 't Hoff | A·exp(−ΔH/(R·T)), or centred; a ΔH below zero written as exp(\|ΔH\|/(R·T)) |
| fixed, written | the number, or the expression, as given |
| a site's term | K·Π aᵢ^eᵢ, a negative power divided: K_H2O·p_H2O/p_H2 |
| a site | θ = 1 + Σ terms, defined once (`theta_` and its name, or its symbol) |

**The driving force,** with orders α and coefficients ν:

| Form | k·(driving force) |
|---|---|
| irreversible | k·Π aᵢ^αᵢ |
| approach (Vanden Bussche and Froment) | k·Π aᵢ^αᵢ·(1 − Q/K), Q = Π aᵢ^νᵢ |
| difference (Xu and Froment) | k·Π_{αᵢ<0} aᵢ^αᵢ·(Π_{αᵢ>0} aᵢ^αᵢ − Π aᵢ^(αᵢ⁺+νᵢ)/K) |

The two reversible forms are the same function: the difference's backward
term is its forward one times Q. **K in the rate's activities** is
K°·p°^Δn on partial pressures or fugacities, K°·(p°/RT)^Δn on
concentrations and K°·(p°/P)^Δn on mole fractions, with K° = Keq[...] and
p° = `p_std`; or a correlation the paper fitted, refused unless its
dimension is the activity's to the Δn (bar² for steam reforming).

**The forms:**
- **power law:** k·(driving force);
- **LHHW:** k·(driving force)/θⁿ. A reaction may override its site's term
  with terms of its own, defined as its own θ (`DEN_2`), sharing the site's
  constants where their texts are the same and refused where a name would
  mean two;
- **Eley–Rideal:** k·K_A·a_A·a_B·(1 − Q/K)/θ, K_A the adsorbed species' own
  term on the site, K_A·a_A¹;
- **expression:** any expression in the context.

Every rate must be a mol/(kg·s), per mass of catalyst, or a mol/(m³·s),
per volume, as its law says.

**Evaluating.** A point holds a state's inputs, made once and filled at
each state ([kinetics/evaluate.v](../kinetics/evaluate.v)):

    pᵢ = yᵢP,   fᵢ = φᵢyᵢP,   cᵢ = yᵢP/(ZRT),   yᵢ,   Keq_r = exp(ln K_r(T)),

K only for the reactions some rate uses. The rates are the tape's outputs,
into the caller's buffer. Their derivatives with respect to T, P and each
yⱼ, with φ and Z held fixed (exact for the ideal gas; a reactor that knows
their derivatives adds their terms), follow from the tape's gradient g by
the chain rule:

    dr/dT  = g_T − Σᵢ g_cᵢ cᵢ/T + Σ_r g_Keq_r Keq_r ΔH°_r/(RT²)
    dr/dP  = g_P + Σᵢ (g_pᵢ + g_fᵢ φᵢ) yᵢ + g_cᵢ yᵢ/(ZRT)
    dr/dyⱼ = (g_pⱼ + g_fⱼ φⱼ) P + g_cⱼ P/(ZRT) + g_yⱼ

### Checks and the factor table

M9 step 6 ([kinetics/check.v](../kinetics/check.v),
[kinetics/explain.v](../kinetics/explain.v)), `reflux kinetics check` and
`explain` (D12). Reading a file refuses what's wrong: an equation that
doesn't balance, a rate or a constant in the wrong units, a name that isn't
there. The checks are on what's legal but worth a look, each a note or a
warning:

| Finding | When |
|---|---|
| a reaction that combines others (note) | `dependence`: fine for kinetics, not for an equilibrium over reactions |
| ΔG°f against ΔH°f and S° (warning) | a reaction's Σν ΔG°f more than 1 kJ/mol from ΔH°(T°) − T°ΔS°(T°) |
| a fitted K against the Gibbs energies' | ln K_fit − (ln K° + Δn ln a°), a° the basis's standard state (p°, p°/RT or 1), at the state's T if there is one, else from 300 to 1500 K; a warning past a factor of 2 |
| a negative activation energy (warning) | Eₐ < 0 in an Arrhenius constant: an apparent one can be, from lumped constants |
| an adsorption enthalpy above zero (warning) | ΔH > 0 in a site term's van 't Hoff constant: K rising with T |
| a constant at or below zero (warning) | A, or a fixed value, ≤ 0 |
| a reaction's own adsorption term (note) | an override, with the terms it lacks or adds |
| a look-alike constant (warning) | a number within 1% of a built-in constant of its dimension (expr's lint), and, at a state, how far it moves each rate: the trees evaluated with the number swapped for the constant, r_typed/r_constant − 1 |

**The factor table** evaluates each rate's parts at a state, as the rate
law recorded them when it was built: its constant; K in its activities, Q
and Q/K for a reversible rate; its site's term and each of that term's
terms. Then every definition the rate uses, directly or through others,
with its value, and the rate. Values are in SI, a part's unit written over
the rate's bases (mol/(kg·s), mol/(m³·s), or none) times Pa or mol/m³ to a
power, mol·Pa^0.5/(kg·s) rather than its base units. Numbers are written to
five significant figures from their digits rounded to a whole number by
`math.round`, so the text is the same whichever compiler built reflux.

## Chemical equilibrium

M9 step 7 ([equilibrium/rand.v](../equilibrium/rand.v),
[equilibrium/equilibrium.v](../equilibrium/equilibrium.v)), D9 and D10.

**What's minimised,** at T and P, in one phase (D9):

    G/RT = Σⱼ nⱼ μⱼ/RT,   μⱼ/RT = gⱼ + ln(P/p°) + ln(nⱼ/n) + ln φⱼ,
    gⱼ = μ°ⱼ/RT = (H°ⱼ − TS°ⱼ)/RT,

with H° and S° along Cp as kinetics' standard properties take them, R
exact and p° = 1 bar, subject to C·n = b, b = C·n⁰. A Gibbs minimisation's
C is the element matrix, a row per element of the feed's species, with a
row of its own for each species held inert or without a formula. Before
anything else, what the feed can't make goes: a row whose coefficients
share a sign, with nothing of it in the feed (an element the feed hasn't),
fixes its species at zero, and they and it are dropped.

It can take several rows together to show it (M16 step 1). Water alone can't
make hydrogen where nothing there can take its oxygen, though hydrogen's row
and oxygen's each have something in the feed. The changes a feed allows are
the cone

    K = {d : C·d = 0, dⱼ ≥ 0 where n⁰ⱼ = 0},

and an absent species j can be made if some d in K has dⱼ > 0. With e one for
each absent species in question and 0 elsewhere, the nearest point of K to e
is d = 0 only where every d in K has d·e ≤ 0, so where none of them can be
made; otherwise it has some dⱼ > 0. `numeric.qp` finds it, those with dⱼ > 0
come out of the question, and it's asked again until it finds no more. What's
left in question is dropped. A feed of one species, with nothing it can
become, is its own answer.

What's left is reduced to independent rows.

**The RAND method in CEA's form** (Gordon and McBride, NASA RP-1311, 1994):
Newton on the constraints' potentials π and on ln n, the total amount a
variable of its own, every species in log space, so that a vanishing one is
a large negative ln nⱼ and never a negative nⱼ. Each step solves

    Σᵢ (Σⱼ cₖⱼcᵢⱼnⱼ) πᵢ + (Σⱼ cₖⱼnⱼ) Δln n = bₖ − Σⱼ cₖⱼnⱼ + Σⱼ cₖⱼnⱼ μⱼ/RT
    Σᵢ (Σⱼ cᵢⱼnⱼ) πᵢ + (Σⱼ nⱼ − n) Δln n = n − Σⱼ nⱼ + Σⱼ nⱼ μⱼ/RT

then Δln nⱼ = −μⱼ/RT + Σᵢ cᵢⱼπᵢ + Δln n, damped by CEA's control factor

    λ = min(1, 2/max(5|Δln n|, |Δln nⱼ| over majors), λ₂),
    λ₂ = min over traces rising of |(−ln(nⱼ/n) − 9.2103404)/(Δln nⱼ − Δln n)|,

a trace being below 1e-8 of the total, so no trace rises past 1e-4 of it in
one step. Every species starts at an equal share of the feed's total. A
full step that moves no species' ln n by more than 1e-10 has converged,
Newton's error after it being of the order of its square; 500 steps
haven't. A step that small is never damped.

**A feed that hardly changes** (M16 step 1), as water at 900 K, a few parts in
10⁸ of it dissociated, leaves the elements' rows all but proportional over
what there is, and the difference between them, which is the hydrogen and the
oxygen, is lost to rounding. Where the steps above don't converge they begin
again with the rows rewritten at each step, by Gauss–Jordan on the species in
order of amount, so that each of the m largest independent ones is in a row of
its own, and with each row and column of the matrix over the root of its
diagonal. The potentials are taken back by the same combinations. An answer
found without it keeps its bits.

**A cubic** (D9): φ at the answer's amounts, from the model's stable root,
held fixed inside RAND and updated outside it until ln φ moves by no more
than 1e-12, at most 100 times. The answer's phase is then tested by
Michelsen's stability test, and one that would split is refused: a second
phase is M6's.

**Over chosen reactions** (D10, as amended in step 7), the same
minimisation with other constraints and potentials. C is what the
reactions conserve, a basis of the null space of their coefficients ν (the
vectors c with c·νᵣ = 0 for every reaction), by reduction to row echelon
form. The potentials are stand-ins,

    g = −νᵀ(ννᵀ)⁻¹ ln K,

the least-norm g with Σⱼ νᵣⱼ gⱼ = −ln Kᵣ for every reaction. At a
stationary point μⱼ/RT = Σᵢ cᵢⱼπᵢ, so each reaction's Σⱼ νᵣⱼ μⱼ/RT = 0:
ln Q = ln K, Q on fugacities at 1 bar. A species no reaction touches is a
conserved quantity of its own, held at its feed. The null space's basis
mixes the elements, so the element rows, which every balanced equation
conserves, are looked at too for what the feed can't make. The reactions
must be independent (`kinetics.dependence`).

**Shown right before it's returned:** every conserved row holds the feed's
to 1e-12 of its largest term; a Gibbs minimisation's every species present
has μⱼ/RT = Σᵢ cᵢⱼπᵢ to 1e-9, G at a minimum over what the elements allow;
an equilibrium over reactions has each ln Q its ln K to 1e-9; and a
cubic's phase is stable. A species held alone by a row, an inert one, is
set to the feed's amount exactly. The answers match mpmath's at 50 digits
by another method (Newton on ln n, `tools/gen_m9_equilibrium.py`) to
6.0e-13 in ln y, combustion's traces at 1e-29 included.

### The consistency check

Kinetics.md's check 4 ([equilibrium/consistency.v](../equilibrium/consistency.v)):
from a state's T, P and mole fractions, taken as amounts, the equilibrium
over the kinetics' independent reactions, K from the Gibbs energies. Then
each reversible rate, a structured law with a K or an expression, is
followed along its own reaction from there,

    n(ξ) = n_eq + νᵣ ξ,

to where it's zero: probing outwards both ways, 2⁻⁵⁰ of the way to where a
species runs out and doubling, then halving what's left, the way it runs
first, until its sign changes, then bisecting to rounding. Both ways,
because a rate with its sign reversed is zero at equilibrium but runs away
from it. Its reaction's ΔG/RT = ln(Q/K) there, Q on fugacities, is where it
stops:

| Rate | Stops at ΔG/RT |
|---|---|
| consistent with the Gibbs energies | 0, within 1e-10 (2.7e-15 at worst on Xu and Froment's) |
| a fitted K, in the ideal gas | ln K_fit − (ln K° + Δn ln a°), check_fitted's distance |
| on partial pressures in a gas that isn't ideal | Σν ln φ, where Q on pressures is K |
| on concentrations in such a gas | Σν ln φ + Δn ln Z |
| on mole fractions without (p°/P)^Δn | Δn ln(P/p°) |

A consistent rate is zero where its own Q is K, whatever the equilibrium's
accuracy, so the tolerance is rounding's. A stop past 1e-10 is a note, past
a factor of 2 in Q/K a warning, as a fitted K's distance is. At the state,
a rate that runs against its reaction's ΔG (r·ΔG > 0, |ΔG/RT| past 1e-10),
and not because it stops beyond equilibrium as a fitted K can, is warned
of. A rate never zero along its reaction is a warning for a structured law
and a note for an expression, irreversible as written. A reaction whose
species the state can't make isn't judged, with a note saying so.
`reflux kinetics check` runs it in the ideal gas when given a state.

## The integrators

M9 step 8 ([numeric/ode.v](../numeric/ode.v),
[numeric/dopri5.v](../numeric/dopri5.v),
[numeric/rodas4.v](../numeric/rodas4.v)), D8: `dopri5` for what isn't stiff,
`rodas4` for what is. Both follow Hairer's codes, DOPRI5 and RODAS, in
their steps, error norm and step control, and take the problem as an
interface: `Ode`, y' = f(t, y), and `StiffOde`, with ∂f/∂y and ∂f/∂t.

**The error norm** is Hairer's: a step is accepted when

    ‖e‖ = √(Σᵢ (eᵢ/sᵢ)²/n) ≤ 1,   sᵢ = atolᵢ + rtol·max(|y₀ᵢ|, |y₁ᵢ|),

e the error estimate, y₀ and y₁ the step's ends. rtol must be above 10
units of roundoff and every atol above zero, as Hairer's codes ask.

**The first step** is Hairer's HINIT: with d₀ = ‖y₀‖ and d₁ = ‖f(t₀, y₀)‖
in the norm above, h₀ = 0.01·d₀/d₁ (1e-6 where either is below 1e-5), one
Euler step of h₀ estimates d₂ = ‖f(t₀ + h₀, y₀ + h₀f₀) − f₀‖/h₀, and

    h = min(100·h₀, (0.01/max(d₁, d₂))^(1/p), hmax),

p the method's order, 5 or 4.

**Dormand and Prince's 5(4) pair** (Hairer's CDOPRI coefficients, SciPy's
RK45's too): seven stages, the last f at the new point and the next step's
first (FSAL). The fifth-order solution goes on; the error estimate is its
difference from the fourth-order one, e = h·Σ eᵢkᵢ. The step control is
Hairer's PI controller, with β = 0.04:

    h_new = h / max(1/10, min(5, ‖e‖^(0.2 − 0.75β) / ‖e_prev‖^β / 0.9)),

‖e_prev‖ the last accepted step's, at least 1e-4. A rejected step shrinks
by min(5, ‖e‖^(0.2−0.75β)/0.9) and the step after a rejection can't grow.
**Stiffness:** every 1000 accepted steps, and on each step while it
suspects stiffness, |hλ| ≈ |h|·‖k₇ − k₆‖₂/‖y₁ − y₆‖₂, the last two stages
at the same t. Above 3.25 for 15 steps in a row is stiff, and refused for
rodas4; 6 steps below clear the suspicion.

**RODAS4** (Hairer and Wanner II, §IV.7; the coefficients ROCOE's, METH =
1): six stages of

    (I/(hγ) − J)·kᵢ = f(t + cᵢh, y + Σⱼ<ᵢ aᵢⱼkⱼ) + Σⱼ<ᵢ (cᵢⱼ/h)kⱼ + h·dᵢ·∂f/∂t,

γ = 1/4, J and ∂f/∂t at the step's start, one LU of I/(hγ) − J for all six.
y₅ = y + Σ a₅ⱼkⱼ, y₆ = y₅ + k₅, y_new = y₆ + k₆: stiffly accurate, so
L-stable, with y₆ the embedded solution of order 3 and k₆ the error
estimate. The step control is Gustafsson's predictive controller, as
RODAS's:

    h_new = h / max(1/6, min(5, ‖e‖^(1/4)/0.9)),
    and after the first step, h / max(that, (h_prev/h)·(‖e‖²/‖e_prev‖)^(1/4)/0.9),

‖e_prev‖ at least 0.01. A singular I/(hγ) − J halves the step, five times
in all at most, as RODAS counts them.

**Failures:** an evaluation that fails, or isn't finite, rejects the step
and halves it, so a problem can refuse a point outside its domain (a
negative flow) and the integrator steps back. A step that falls to 10
units of roundoff in t, or more than max_steps, is an `OdeError`, with
the last accepted point.

**What the tests show** ([numeric/ode_test.v](../numeric/ode_test.v),
[numeric/stiff_test.v](../numeric/stiff_test.v)):
- Each solution's order, by one step at halving sizes: RODAS4's 4 and its
  embedded 3, Dormand–Prince's 5 and 4, within 0.35 (0.14 and 0.29 at
  worst).
- RODAS4's |R(z)| ≤ 1 over the left half-plane, and R(−1e12) = 8.8e-12.
- Closed forms: a linear system with eigenvalues −1, −1e3 and −1e6, and
  Prothero and Robinson's problem, within 0.16 tolerance units; Kepler's
  orbit and Arenstorf's, whose errors grow along the orbit (730 to 24,000
  units), each recorded.
- The Test Set for IVP Solvers' HIRES, Robertson, van der Pol, Oregonator
  and pollution problems within 0.13 tolerance units of the reference, the
  Oregonator's within 2.9, at rtol 1e-4 to 1e-10, the steps recorded.
- **E5 is beyond RODAS4 in double precision.** y₂ − y₃ − y₄ is conserved
  exactly, and any Rosenbrock method keeps a linear invariant in exact
  arithmetic. But a Rosenbrock stage solves for its whole increment from
  f's values, so its rounding is relative to f's terms, where an implicit
  method's Newton solves for small corrections. While E5's y₂ and y₃ are
  1e-10 their rates' terms are 1e-7 and cancel, and the 1e-22 lost then
  stays when they have fallen to 9e-23 at t = 1e13. RODAS4's y₂ and y₃ end
  51% from the reference under tcc and a factor of 20 under gcc, whose last
  bits differ, the drift 7.9e-23 and 1.9e-21; SciPy's Radau 3.4e-4; the
  reference, in 128-bit arithmetic, keeps the invariant to 1.3e-25. The
  test holds y₁'s and y₄'s decay and the drift below 1e-20. A PFR's flows
  don't fall a dozen orders below their rates' terms.

## The reactors

M9 step 9 ([reactors/](../reactors/pfr.v)), D10: five flowsheet units with
makers for the file (D1), each with one inlet and one outlet, its outlet a
flash at its state, in one phase.

**Balances on the elements.** A unit that reacts reports what it conserves
(`Outcome.conserved`): a row per element of the file's components, with a
row of its own for a component without a formula, which can't react. The
flowsheet's solver checks such a unit on those rows instead of each
component, to 1e-10 of its flow, and the whole flowsheet too where it has a
reactor, a tear's gap in one component allowed to move an element's
balance by the most atoms a component has. The energy needs nothing new: H
is referred to the elements (§ Ideal gas), so each stream's H holds its
heats of formation.

**Temperature.** Every reactor is isothermal (at its `T`, or its inlet's),
adiabatic, or at a given duty. An isothermal reactor's duty is F·H out
less F·H in. For an equilibrium, conversion or Gibbs reactor out of
isothermal, the outlet's T solves F·H(T) = F·H_in + Q by Brent, bracketed
outwards from the inlet's T by doubling steps from 50 K, between 0.5 and
10,000 K, the outlet recomputed at each T; the CSTR and the PFR carry T
themselves.

**The reactors:**

| Reactor | Its outlet |
|---|---|
| Gibbs | `equilibrium.gibbs` over every component (D9) |
| equilibrium | `equilibrium.over_reactions`, K from the Gibbs energies, its reactions independent |
| conversion | each step in order: extent ξ = X·n_key/(−ν_key), on the key as it enters the step; a reactant taken below zero beyond 1e-12 of the flow is refused, and within it is zero. X is a number or an expression in T, evaluated at the outlet's T (an adiabatic or a duty's found with the energy balance), which must give 0 to 1 there |
| CSTR | Fᵢ,in − Fᵢ + V·Sᵢ = 0, and where T moves F·H(T, P, F) = F·H_in + Q, by `numeric.newton` from the inlet; where that fails, by continuation in V, from 10⁻⁶ of it to the whole, each solve from the last, the step in ln V doubled on success and halved on failure (fast rates near equilibrium, as in reforming at 1000 K, make the balances too steep for Newton from the inlet) |
| PFR | dFᵢ/dV = Sᵢ, with T and P where they move, by `rodas4` (or `dopri5`) |

**A conversion reactor past equilibrium** (D10, as amended before step
10) is warned of, not refused, since its conversion is the user's to give:
for each step's reaction, at the outlet,

    ln(Q/K) = Σᵢ νᵢ (ln yᵢ + ln φᵢ + ln(P/1 bar)) − ln K(T) > 10⁻⁸,

K at 1 bar from the Gibbs energies (D7) and φ from the outlet's flash, the
tolerance being what the two's rounding allows. The warning gives Q/K, T
and P; a reaction whose species lack formation data is noted as unchecked.
The owner's Tutorial 2 at 320 °C holds 27.4% at 30 bar, where Q/K = 4.56.

And only (M7's D18, as amended in step 11) where the outlet is past
equilibrium by more than a millionth of its flow in extent: the δ at which
n − δν, its ln φ held, has ln Q = ln K, found by bisection in ln δ from
10⁻³⁰⁰ of the flow to the most its products allow (going back lowers ln Q).
Complete combustion leaves a reactant at exactly 0, so Q is infinite: CAT
1's afterburner, stoichiometric oxygen at 800 °C, is 3·10⁻¹⁴ of its flow
past equilibrium for methane and 1.4·10⁻⁷ and 4.2·10⁻⁷ for carbon monoxide
and hydrogen (K ≈ 1.7·10¹⁸), none of it warned of.

**A reactor's source of each species,** from the kinetics' rates
([reactors/source.v](../reactors/source.v)):

    Sᵢ = Σⱼ sⱼ νᵢⱼ rⱼ(T, P, y),   mol/(m³·s),

sⱼ the catalyst loading (kg/m³) for a rate per mass of catalyst and 1 for
one per volume. φ, Z and the phase's volume come from the fluid's model at
each state. A flow that rounding takes below zero is read as zero in the
rates, as DWSIM reads it. Its derivatives by the flows follow from the
rates' by the chain rule through yₗ = Fₗ/ΣF:

    ∂Sᵢ/∂Fₖ = Σⱼ sⱼνᵢⱼ [∂rⱼ/∂yₖ − Σₗ yₗ ∂rⱼ/∂yₗ]/ΣF,

with φ and Z held fixed, as kinetics' `jacobian` holds them.

**The PFR** ([reactors/pfr.v](../reactors/pfr.v)): the state is the flows,
then T where it moves, then P under Ergun's drop; a given drop's P is a
line in V. Where T moves, F·H rises by the duty per volume q, and with
h̄ᵢ = H°ᵢ(T) − RT²(∂ln φᵢ/∂T) each species' partial molar enthalpy, and
(∂H/∂P)_T = −Cp·μ_JT,

    dT/dV = (q − Σᵢ h̄ᵢSᵢ + Cp·μ_JT·dP/dV)/Cp.

Ergun's drop, with u = Q_v/A the superficial velocity, A = V/L, ρ the gas's
density and μ its viscosity:

    dP/dV = −[150 μ(1 − ε)²u/(ε³d²) + 1.75 ρ(1 − ε)u²/(ε³d)]/A.

`rodas4` takes the flows' block of the Jacobian exactly, from the rates;
the rows of T and P, and a given drop's ∂f/∂V, are central differences of
the right-hand side, each column's step 6e-6 of its value (about ε^(1/3)).
The absolute tolerances are 1e-6·rtol of the inlet's flow for each flow,
rtol·T_in and rtol·P_in. At the outlet, an isothermal PFR is flashed at its
T and P; otherwise the outlet is a PH flash on the energy balance, and the
integrated T must agree with its T to 100·rtol of T (plus 1e-9 of it), or
the energy equation and the fluid disagree and the PFR fails. The profile
is the inlet and every accepted step.

**The gas viscosity** ([transport/wilke.v](../transport/wilke.v), moved
from `reactors` by M5b's D2, built by `components.wilke`), for Ergun (D10,
as amended in step 0), which keeps it at low pressure (M5b's D11): each
component's from its file's
vapour-viscosity correlation (ChemSep's equation 102) at T, mixed by
Wilke's rule,

    μ = Σᵢ yᵢμᵢ / Σⱼ yⱼΦᵢⱼ,   Φᵢⱼ = [1 + (μᵢ/μⱼ)^½(Mⱼ/Mᵢ)^¼]² / [8(1 + Mᵢ/Mⱼ)]^½,

pressure ignored. It matches `chemicals`' Wilke and EQ102 to 2.2e-16.

Everything in it but the mole fractions depends on T alone: each μᵢ, and
each pair's 1 + (μᵢ/μⱼ)^½(Mⱼ/Mᵢ)^¼ and [8(1 + Mᵢ/Mⱼ)]^½. A PFR keeps those
(`WilkeAt`) until T moves (M8's D11), so that along an isothermal reactor
each state costs the sums alone, with no correlation, power or square
root. The sums are the rule's own arithmetic in its own order, so the
viscosity is the same number, to the bit, kept or not. A viscosity that
isn't Wilke's, as a test's, is asked whole at every state.

**What the tests show:** an isomerisation's exp(−kPV/F) and 1/(1 + kPV/F)
to 3.2e-11 and 1e-12, and a dehydrogenation's −X − 2 ln(1 − X) = kPV/F₀ to
1e-11; the Gibbs and equilibrium reactors on mpmath's equilibria to 1e-11
in ln y; Ergun's drop within 3.3e-4 of its ideal-gas closed form; a long
PFR on fugacities within 2.8e-14 of the Gibbs reactor's equilibrium; and
every reactor in a chain closing its elements to 1e-10.

### The yield reactor

[reactors/yield.v](../reactors/yield.v) (M16's D15). Nobody knows a cracker's reactions, but its
products are weighed. So each product's yield Yᵢ is a mass per mass of what the yields are of, ṁ:
all that's fed, or one reactant fed, or what's used of it. ΣYᵢ must be 1 to 1e-9.

    nᵢ = nᵢ,in − usedᵢ + Yᵢ·ṁ/Mᵢ

- **What's used** is all the feed, or the reactant, a curve's cuts in the proportions they're fed,
  times its `conversion` if one is given. With no conversion, what's left of a reactant is a yield
  of its own.
- **One product may be the `rest`,** 1 less the others, so that a study can vary one yield alone.
- **Mass is all it keeps,** so mass is what its balance is checked on. An element that's out by more
  than 1e-6 of what goes in is said in a warning, and `yields.elements` has each one's flow in and
  out. A cut has no elements, and is named in `no_formula`.
- **Its energy** is the streams' own, whose enthalpies are from the elements', as any reactor's
  is. Where something made or used has no heat of formation, a cut say, it needs a
  `heat_of_reaction` ΔH, J/kg of ṁ, at 298.15 K as ideal gases. What the streams' enthalpies take for
  the reaction is then put right by an energy stream of its own, `formation`:
  ṁΔH less Σ Δnᵢ·Hᵢⁱᵍ(298.15 K).
- Its outlet is a flash at its T, or at its enthalpy, in as many phases as it comes to. No rate
  needs to know which.
- **In the whole flowsheet's balance** what a yield reactor makes counts as fed, so every other
  reactor's elements are still checked.

## Streams and units

A material stream holds its component molar flows nᵢ (mol/s) and the flash
that gave its state (M4's D2), so it's always fully specified. Its molar
properties are its phases', weighted by their shares of its moles:

    h = Σₖ βₖ hₖ,    s = Σₖ βₖ sₖ,    v = Σₖ βₖ vₖ

A feed is given by (T, P), (P, h), (T, β) or (P, β), each by its own flash.
An empty stream, which a split fraction of 0 makes, has no flows but keeps
its composition in its flash, so it has a state and passes through a valve
or heater.

A state whose h, s or v isn't finite is refused where it's made: a feed at
its table, a unit's outlet as the unit's flash failure. Above about 1e10 K
the ideal-gas Cp overflows, and a flash there returns such a state; a
balance over it is NaN, and the solver's balance checks are written as
`!(x <= bound)` so that NaN fails them too (M10b step 9's fuzzing).

A unit takes its inlets and gives its outlets and any energy streams. A
rate Q above zero goes into the unit's material, so with F the total flow,
each unit balances as

    Σ_in nᵢ = Σ_out nᵢ,    Σ_in F h + ΣQ = Σ_out F h

- **Mixer.** The flows and enthalpy flows add, then a PH flash at the outlet
  pressure:

      nᵢ = Σⱼ nᵢⱼ,    h = Σⱼ Fⱼ hⱼ / F,    P = minⱼ Pⱼ

  P may be given, but not above the lowest inlet's. An empty inlet adds
  nothing and doesn't set P. The flash starts from the flow-weighted mean T.
- **Splitter.** Each outlet k has the inlet's state and a fraction of its
  flows, nᵢₖ = fₖ nᵢ with Σₖ fₖ = 1. Nothing is flashed. By an outlet's
  flow (M7's D18), of two outlets one takes f = F_spec/F and the other
  1 − f, refused where F_spec > F.
- **Valve.** Isenthalpic: a PH flash at h_out = h_in and the outlet pressure,
  from the inlet's T. It can't raise the pressure. Throttling is
  irreversible, so s can only rise.
- **Heater.** With P_out = P_in − ΔP, the specification picks the flash:

  | Specification | Outlet |
  |---|---|
  | outlet T | PT at (T, P_out) |
  | ΔT | PT at (T_in + ΔT, P_out) |
  | outlet β | the vapour-fraction flash at (P_out, β) |
  | duty Q | PH at (P_out, h_in + Q/F), from the inlet's T |

  The duty it reports is always Q = F (h_out − h_in). With a duty given,
  that's the one the flash reached, within its energy tolerance.
- **Pump.** With v the inlet's molar volume,

      h_out = h_in + v (P_out − P_in) / η,    W = F (h_out − h_in)

  then a PH flash. At η = 1 this holds v at the inlet's, where dh = v dP at
  constant s has v follow the liquid, so it leaves
  T Δs ≈ ½ (v_in − v_out) ΔP. A pump takes no vapour. An empty inlet has
  none to refuse.
- **Compressor and expander.** A PS flash finds the isentropic outlet,
  h_s at (P_out, s_in). Then

      compressor:  h_out = h_in + (h_s − h_in) / η
      expander:    h_out = h_in + η (h_s − h_in)

  and a PH flash finds the outlet, which can be two-phase, from T_s. The work
  W = F (h_out − h_in) is below 0 for an expander.
- **Flash drum.** The inlets blend as in a mixer, then a flash at the drum's
  pressure: PT at a given T, or PH at h = (Σⱼ Fⱼ hⱼ + Q) / F. A duty of 0 is
  adiabatic. Each phase k leaves by its label's outlet (M6's D9 and D11):
  the vapour by the vapour port, and every liquid, liquid2 too, by the
  liquid port, a stream of both at their shares. Its flows are

      nᵢₖ = F βₖ xᵢₖ

  saturated at the flash's T and P. That needs no second flash: its result is
  the first's, with the phase's composition as z and the other phase at no
  moles, the form a bubble or dew point's answer has. A single phase leaves by
  its own outlet, and the other outlet is empty. A liquid–liquid split, D9's
  liquid and liquid2, leaves by the liquid port, and the drum's outcome warns
  that its liquid has two phases.
- **Decanter** (M6's D11). A flash drum with an outlet for each phase: the
  same blend and flash, and each phase k by its label, the vapour by vapour,
  liquid by light and liquid2 by heavy, each nᵢₖ = F βₖ xᵢₖ as above. A
  label the flash didn't give has an empty outlet, so a single liquid, D9's
  liquid, leaves by light.
- **Component separator.** A fraction fᵢ of each component goes to the first
  outlet and the rest to the second, each flashed at the given T and P. It's
  a black box, so Q is whatever closes the balance, and its pressure can rise.
- **Heat exchanger** (M7's D17). Hot and cold inlets, each side's outlet at
  P_in − ΔP, counter- or co-current. A duty Q gives each outlet by a PH
  flash, h_h,out = h_h,in − Q/F_h and h_c,out = h_c,in + Q/F_c. The curves
  at Q: at a fraction f of the duty from the hot inlet, the hot side at
  h_h,in − fQ/F_h and P_h,in − fΔP_h, the cold side at h_c,in + gQ/F_c and
  P_c,in − gΔP_c with g = 1 − f counter-current and g = f co-current, each T
  by a PH flash; the points are 24 equal steps of f and each side's bubble
  and dew points at its mean pressure, where its curve has a kink.

  | Spec | Q |
  |---|---|
  | an outlet's T | F (h_in − h(T, P_out)) on that side, by a PT flash |
  | the duty | given |
  | the minimum approach ΔT_min | the root of min_k (T_h,k − T_c,k) = ΔT_min, by Brent from 0 to Q_max |
  | UA | the root of Σ_k ΔQ_k / LMTD_k = UA, by Brent from 0 to just short of the duty at which the curves touch (Q_max where they first touch only there) |

  Q_max is the lesser of the hot side cooled to the cold inlet's T and the
  cold heated to the hot's. Each zone's LMTD is (a − b)/ln(a/b) of its two
  ends' ΔT. Every answer is checked along both curves: a point with
  T_h ≤ T_c is a cross, refused with where (its fraction of the duty, and
  both T). On constant-Cp lines LMTD is exact, so UA's Q is ε–NTU's.
  A hot outlet asked for at or below the cold inlet's T, or a cold one at or
  above the hot inlet's, is refused before any flash (M16).
  An empty outlet takes the inlet's composition, so it has a state.

## The pipe

[flowsheet/pipe.v](../flowsheet/pipe.v), with its friction in
[hydraulics](../hydraulics) (M16's D13). What flows loses pressure to friction and to the rise, and
gains or loses heat. So its pressure P and its enthalpy h are integrated along it, per kilogram,
with u its speed, G = ρu, v = 1/ρ, D the diameter, L the length and s the rise over the length:

    dP/dz = −(f/D + K/L)·ρu²/2 − ρgs − G²·dv/dz
    dh/dz = q/ṁ − gs − u·du/dz

- **The friction factor** f is Darcy's: 64/Re below Re = 2040 (Avila et al. 2011), and past it
  Colebrook's, 1/√f = −2 log₁₀(ε/(3.7D) + 2.51/(Re√f)), solved by Newton to rounding. ε is
  0.045 mm unless it's given, commercial steel's. The viscosity is the model's own transport's.
- **K** is the fittings', all of them in velocity heads, spread along the length.
- **q,** W/m, is a duty over the length, or UπD(T_outside − T).
- **One phase's expansion.** v moves with P and h, so the last term of each is the others' over
  1 − (u/w)²:

      dv/dz = [ (∂v/∂P)_h·(−fall) + (∂v/∂h)_P·(heat less the rise) ] / (1 − u²/w²)

  where (∂v/∂h)_P = (μcp + v)/(T·cp) and (∂v/∂P)_h = −(cp/cv)·v²/w² + (∂v/∂T)_P·μ, all per mole, w
  the speed of sound and μ the Joule–Thomson coefficient. At u = w nothing more goes through, and
  the pipe is refused with where.
- **A stream has no speed or height,** here as in every other unit. So the integration's h begins
  at the inlet's less u²/2, and the outlet is the inlet's enthalpy with the heat and the rise
  alone, at the pressure reached. The rise takes ṁg·(the rise), an energy stream of its own,
  `lift`, and the heat is `duty`.
- **With nothing flowing** a pipe standing full of liquid has ρgh between its ends. One holding two
  phases has no answer, since nothing says how they share it.

### Two phases

By Beggs and Brill (1973), with the flow patterns' edges as they were redrawn after it. λ is the
liquid's share of the flow, u the two together, Fr = u²/(gD), and N = u_L·(ρ_L/(gσ))^¼.

- **The pattern** is segregated, transition, intermittent or distributed, by λ and Fr against
  L₁ = 316λ^0.302, L₂ = 0.0009252λ^−2.4684, L₃ = 0.1λ^−1.4516 and L₄ = 0.5λ^−6.738.
- **The liquid's share of the pipe** on the level is H₀ = aλᵇ/Frᶜ, at least λ:

  | | a | b | c |
  |---|---|---|---|
  | segregated | 0.98 | 0.4846 | 0.0868 |
  | intermittent | 0.845 | 0.5351 | 0.0173 |
  | distributed | 1.065 | 0.5824 | 0.0609 |

  and at a slope θ, H = H₀·[1 + C·(sin 1.8θ − sin³(1.8θ)/3)], C = (1 − λ)·ln(dλᵉNᶠFrᵍ), at least 0,
  with d, e, f and g the pattern's going up (C is 0 where it's distributed) and one set for all
  going down. The transition is between segregated and intermittent, in proportion.
- **Friction** is f·eˢ·ρ_λu²/(2D), f at the Reynolds number of the two as one at the share λ, and S
  the fit in ln(λ/H²), which has a line of its own between 1 and 1.2.
- **The gradient** is (friction + ρ_H·g·s)/(1 − E), E = ρ_H·u·u_G/P. At E = 1 nothing drives them
  faster, and the pipe is refused with where.
- H is held between 0 and 1, with a warning, where the fit leaves them.
- Two liquids are refused: the method is for a gas and one liquid.

### Integrating it

By `dopri5` at a relative 1e-8, in at least 10 steps, or by `rodas4` where it's stiff, as a wall
that lets heat straight through makes it. It's known for that before it begins, by its transfer
units: over 100 of U·π·D·L/(F·Cp), as while a valve beyond it shuts and next to nothing flows.
With a billion the gas is within some 1e-9 K of what's outside all along it, so a trickle that
would have more is given that many, and its answer is still good at 1e-20 mol/s.
Every place it stops at goes in the profile.

It's given up after 1,000 steps, where a hundred is a lot. A gas that starts to condense as it
nears the speed of sound is why: one phase's equations lead into two, and two's back into one.

**Each place's state** is a flash at P and h, and there are hundreds along a pipe. Proving one
stable, by Michelsen's test from every phase there might be, costs twice what finding it does. So
[flash/following.v](../flash/following.v) follows the state from the last one:

- One phase is found by Newton on T in its own root, from where the last place's Cp and
  Joule–Thomson coefficient put it, and the root checked to be the stable one.
- Only the phase nearest to appearing is looked for, by substitution from where it was last found.
  Where there's none, the whole test is made again each time T has moved by 0.3% or P by 2%, well
  before one could appear.
- Two phases are Newton's from the last two, and taken as all there are.
- **Every place kept is proved** by the whole test on the phase there is, or by a flash where
  there are two, but for one within those same distances of the last one proved. If one isn't
  what was followed, or the pipe can't be followed to its end, it's integrated again with every
  place proved.
- The outlet is a stream's state, so a PT flash there that knows nothing of the way has to find the
  same, and where it doesn't the outlet is a flash's by P and h.

That makes a pipe about twice as fast as with every place proved, with the same answers.

## The flowsheet graph

A flowsheet's units are nodes, and the streams between them are edges (M4's
D5). Two units can be joined by parallel edges, and a stream can leave and
enter one unit. `Flowsheet.plan` turns that into blocks to solve in order.

**Partition.** Tarjan's algorithm (1972) finds the strongly connected
components, each after the ones it needs. A component with a cycle in it is
a *net*: its units have to be solved together. Everything else is solved
once, in order. A net with nothing coming into it, from a feed or another
unit, has no material in it at all, and is refused.

**Cycles.** Johnson's algorithm (1975) lists a net's elementary cycles, as
lists of edges, so that parallel streams are separate cycles.

**Tears.** Tearing a set of streams T breaks a cycle c if T meets it. With
b_c = |T ∩ c| the times c is torn, the choice is the best T by, in turn:

1. fewest tears, |T|, with every b_c ≥ 1: a minimum hitting set;
2. fewest second breaks, Σ_c (b_c − 1). A set with none is what Upadhye and
   Grens (1975) call nonredundant, and it's what converges best by direct
   substitution. It isn't always there at the minimum size: the sulfuric
   acid plant's 5 tears can't do better than 36;
3. earliest streams, by the unit they leave, so a plan is reproducible.

Among streams in exactly the same cycles, which all do equally well, it takes
one coming back to where material enters the block: the recycle, in other
words. A tear there can start empty, so the first pass is once-through with
real material, and no guess reaches a pump as a gas.

This order is the reverse of FOQUS's and Pyomo's, which keep each cycle's
breaks down first and count tears second. Every tear here costs a block of
iteration variables, so reflux takes the fewest.

The search is branch and bound, which is exact when it finishes:
- Streams in exactly the same cycles, as those in series are, form a class,
  and only one class member can be chosen. These are Upadhye and Grens's
  families, whose members behave alike under direct substitution.
- It branches on the shortest cycle not yet torn, one branch per class. A
  class tried in one branch is excluded from its siblings, so that no set is
  reached twice.
- Cycles that are untouched and share no class need a tear each, which
  bounds what's left.

Its budget is a count of cycles looked at, not a time, so plans are
reproducible. If it runs out, or a net has too many cycles to list (50,000),
the plan says so in its notes. In the second case a greedy cover takes over,
tearing the stream in the most cycles until none is left.

**Order.** Within a block, with its tears cut, the units go in topological
order, the earliest in the flowsheet first.

**Cost.** Planning is linear in the units but for the nets' own work (M14
step 2, on a 1,050-unit flowsheet): a unit in no loop is its own block at
once, Johnson's search keeps to its net's nodes (a node outside can't lead
back, so the cycles and their order are the same), and the stream and scope
names are found by maps. Each had been a pass over the whole graph for
every unit. Step 17 found the nets' own work still a pass over the whole
graph for each net (150 recycles in 1,050 units: 15 ms of a 100 ms check):
each net is now planned on a graph of its own, its units numbered in the
flowsheet's order and the streams between them in theirs (`Graph.local`),
with a unit fed from outside the net marked fed. Every step above keeps
to that order, so its tears, cycles and units' order are the same; 3 ms.

## Converging the tears

Each tear has the variables x = (n₁ … n_c, P, h), with h molar (M4's D6). A
pass runs a block's units once from x, and gives g(x), the tears' new values.
The solution is a fixed point, g(x) = x. A tear is rebuilt from x by a PH
flash, starting from its last T, unless x is the pass's own answer, which
needs no flash.

**Convergence** (D7). Every variable must move by at most tol = 1e-9 of its
scale in a pass:

    |g_i − x_i| ≤ tol · { F for a flow, P for P, RT for h }

with F the tear's total flow, or for an empty tear, what enters the block. h
is against RT because h itself can be near zero. Each pass's largest moves,
tear by tear, are the history.

**The first values.** A tear starts from its estimate. Without one, what
enters the block is mixed as a mixer would, and a tear whose unit has another
inlet starts empty, in that mixture's state, so the first pass is once-through.
Any other starts as the mixture itself.

**Stand-ins** (M16). A recycle's first passes have in them what its answer hasn't: a
feed warmed by its own product meets an empty hot side, then one not hot enough yet. An
exchanger refuses either, so v0.13.0 solved no such loop. While a block's tears still
move, a unit that refuses its inlets may name another to be calculated in its place
(`StandsIn`). An exchanger's:

- lets its streams past each other, each as it came, where a side is empty or the hot is no
  hotter than the cold;
- otherwise exchanges nearly all its inlets have, to a least approach of a hundredth of
  the difference between them.

Newton takes the tangents of whichever was calculated. Tears that close with a unit
still stood in for are refused, in that unit's own words: it can't do as it's asked at
the answer either. A column has no stand-in. Refused on a pass whose tear began empty,
it says so, and that an estimate of the tear may reach an answer.

**Direct substitution:** x ← g(x). On a loop of gain λ the error falls by λ a
pass, so it takes about ln(tol)/ln(λ) passes.

**Bounded Wegstein.** Variable by variable, from the last two passes,

    s = (g(x) − g(x₀)) / (x − x₀),    q = s / (s − 1),    x ← q·x + (1 − q)·g(x)

with q held to [−5, 0], so that it only ever accelerates. For a linear loop of
gain s that's exact. Held at q = −5, it leaves −5 + 6s of the error. It's
applied every other pass, from the third: the first pass starts from a guess,
so a slope through it says nothing about the loop, and taking one nearly
doubled the passes on a nonlinear loop.

A loop that lets very little out has a gain near 1, where the bound leaves
Wegstein slow: an ammonia loop purging 3% needed 115 passes. So halfway
through its passes, the rate its largest move fell at over the second half of
those,

    ρ = (max move now / max move then)^(1/passes between)

is carried on to the last pass allowed, and if that wouldn't meet tol the rest
go to Newton, from where Wegstein stopped ("Solving everything at once", below), and
if Newton fails, to Broyden (M13's D9; before it, Broyden alone). A loop is judged on
twenty passes or more: allowed fewer than 40, it's left to Wegstein.

**Newton** (M13) is `method = "newton"`, from the start: the ammonia loop's 52 passes at a
tolerance of 10⁻¹² are 5.

**Broyden.** One pass, for the same reason, and then Broyden's "good" method
on all a block's tear variables together, in unknowns scaled by the flow into
the block, P and RT, with residuals (g − x) over the scales above. With
J₀ = −I its first step is a direct one. With s the step and y the change in
the residual, the inverse Jacobian updates as

    H ← H + (s − H y) (sᵀ H) / (sᵀ H y)

**A loop that's kinder than it looks.** Where a recycle is a drum's liquid
brought back to the drum's own T and P, as in the reference flowsheet, adding
it changes nothing about the equilibrium. The liquid just grows, the loop is
affine with a gain of the split fraction, and Wegstein's one secant lands on the
answer in 4 passes. Put the cooler on a duty, so that T moves with the recycle,
and it takes 14.

**Balances** (D8). A unit must close to 1e-10 of its flow and of F·RT on the
inlets it was calculated from. The whole can't close better than the tears
allow, and it must close to exactly that: the gap between the last pass's start
and end, in each tear's flows and enthalpy flow, plus rounding. Component by
component that's gapᵢ = Σ over the tears of |gᵢ − xᵢ|. Where something reacts,
the balance is of the elements, and an element's row, Σ cᵢnᵢ, can be open by
every component it counts, Σ |cᵢ|·gapᵢ: hydrogen's by both H₂'s gap and NH₃'s.
A solution that doesn't close to that is an error, never a result.

## Varying a number

A study, a spec or an optimiser varies a number the file gives a feed or a
unit, by its key (M8's D4): `unit.cooler.outlet_T`, `feed.f.T`,
`feed.f.molar_flows.methane`, `unit.split.fractions[0]`. Nothing is set on
a unit: the value replaces the file's in its tree, and the feed or unit is
made again by its own maker, which checks it as it checks the file.

**Readings.** A `Section` notes every number its maker reads, with its key,
its SI value and the dimension it was read as, M4's named one where there
is one (a temperature, or a temperature difference). A key can be varied
only if its maker read it as a number: so `27 degC` is 300.15 K, as the
maker had it, and `type`, `in`, or a conversion that's an expression in T
are refused, with the keys that can be.

**Writing.** A new value goes into the tree as a pure number, or as
`value.str()` with the dimension's SI unit (K, Pa, mol/s, W, J/mol, or base
units such as kg/m^3), each of scale 1. V's shortest decimal reads back to
the same double (200,000 random doubles, measured), so the maker reads the
value given to the bit, and `with` checks that it did. Only the tables and
lists on the key's path are copied, and the rest of the file is shared.

**What it costs** (gcc `-prod`, `tools/remake_bench.v`): 8 to 80 µs for a
unit, against 0.3 µs to 8 ms for its own calculation, and 0.3 to 0.6 ms for
a feed, which is a flash.

## Specs

A spec varies an input within its bounds until an equation holds (M8's D5):

    r = (lhs − rhs) / s,    s = max(|lhs|, |rhs|, s₀),    |r| ≤ tol

where s₀ is the block's own scale for the equation's dimension: the flow
into the block for a flow, F·R·T_max for a power, R·T_max for a molar
enthalpy, 1 for a pure number, and 0 otherwise, a temperature or pressure
being far from zero. So a target of 0 W is met to tol of F·RT.

**Planning.** A spec is a link from each unit that makes what its equation
reads to the unit it varies, or the units the feed it varies enters, as if
a stream joined them. Tarjan's components then put both in one block, and
the link is torn already: the spec's value is the block's unknown, and the
tears are the fewest streams that break the cycles left. A spec none of
whose links closes a loop is refused, since nothing it reads depends on
what it varies. A link that doesn't close one still orders the blocks, its
reading made before its block.

**One spec, no tears: Brent** (1973) within the bounds, each evaluation the
spec's unit remade and the block calculated once. The bracket is the bounds
if r changes sign between them; else nine values between, evenly spaced; and
a target no pair brackets is refused with what the values reached ("gas.F
goes from 41.99 to 76.65 mol/s, never 200 mol/s"). A value Brent asks for
again is the sampled one, not calculated again.

**Several specs, or tears: Broyden** (1965) on the tears' scaled variables
and the specs' values together, each evaluation one pass, its residuals the
tears' changes and each spec's r. The specs' first Jacobian J is a pass's,
each value stepped by 1e-4 of its bounds' width from the tears' start, and
a spec's value is

    v = v₀ + m·u,    m = −J⁻¹,

so that the first step in u, with Broyden's H₀ = −I, is Newton's on the
specs, as it's direct substitution on the tears. A value is held within
its bounds. Held at a bound three evaluations running, the target is likely
out of reach: Broyden is stopped, and the spec is tried again nested, the
specs' values outside (Brent for one, Broyden for more) around the tears
converged from where the last evaluation left them. Specs whose J is
singular can't be met together from there, and are refused.

**Newton** (M13), where the file asks for it, takes both kinds of block, a spec alone too,
the specs' values and the tears its unknowns together. If it fails the block is solved from
the start as above.

**The answer** is a solution like any other, every balance checked (M4's
D8), and each spec checked again from the solution's streams and units:
|r| ≤ tol, and the value within its bounds.

## Closed loops

A fridge's refrigerant or a steam cycle's water goes round and round with nothing fed to
it (M16's D5 to D7, `flowsheet/loops.v` and `closed.v`). The balances alone can't say how
much, so the file does, at one of its streams: `[loop.NAME]`, its flows n*.

**What counts as closed.** The flowsheet's graph has a node for each unit, or for each
side of one whose sides don't mix: `Paths`, which the heat exchanger has, says which
outlets each inlet's material reaches. A strongly connected part of that graph with no
feed and no stream coming in is a closed net. One with a product is refused, since what
goes round would run out by it; so is one with no `[loop]`, though from format 9 it loads.

**The unknowns** are the pressure P and molar enthalpy h of the loop's stream, n* being
given. The stream is torn, and keeps the nc + 2 places a tear has among Newton's
variables, so that nothing else moves; its flows' equations are

    f_i = 0,  with  ∂f_i/∂x_i = −1  and  x_i = n*_i

and P's and h's are any tear's, (g(x) − x)/scale. Newton (above) closes them with the
block's other tears and its specs. A block with a closed loop is always Newton's: passing
values round and round has nothing to settle to where every unit changes what it's given by
so much.

**The first guess** is traced back round the loop from its stream: the first unit met that
gives a pressure, plus what the units after it add; the first that gives a temperature or a
vapour fraction. A `[loop]`'s own T and P go before it. After those come the bubble and dew
points at that pressure and 300, 400, 250 and 600 K, each tried only if the last didn't
close. If none does, what's reported is what the first came to, since a wild one may ask a
pump to take steam. A Python unit that raises stops it at once, as anywhere.

**The answer is checked,** besides every unit's balance:

- What comes back is what left. For each compound, |gᵢ − n*ᵢ| is at most what the block's
  other tears leave open in it, plus 1e-10 of their flows for each unit.
- Heat and work add up to nothing. Σ over the loop's units of their energy streams, or of
  an exchanger's F·h gained on the loop's side, is within what its tears' energy and its
  units' own balances were closed to.
- Something holds its pressure and its temperature. This is the loop's own equations'
  to say, not the kinds of its units: a fridge with both duties given closes, since the
  compressor's work, which must be the difference, depends on the suction's enthalpy; hot
  water round a pump, whose work hardly does, doesn't.

**How firmly it's held.** With J the scaled matrix of Newton's step and E the columns of the
loops' P and h,

    G = Eᵀ·J⁻¹·E

is the inverse of what those variables do to their own equations with all else following
(J's Schur complement onto them). So the least that moving them together by 1 does is

    least = 1/σ_max(G)

σ_max by power iteration on GᵀG, whose vector's largest part says which loop, and whether
it's the pressure or the temperature that's open. It's 0.8 to 1 in a fridge, 0.28 in the one
with both duties given, and 0 where every unit only changes the pressure by so much. Where J
is singular its diagonal is moved by 1e-9 of its largest entry first. Hot water with both
heats given has 2.5e-5: rounding would choose its answer. Below 1e-4 a loop is refused, with
what would settle it; and one Newton couldn't close says so in place of Newton's own reason
where the last step found it below 1e-2.

**With specs,** Newton meets them as it closes the loop. It can't start where the target
doesn't move, a chiller's suction still wet for one, so the spec's value is then looked for
with the loop closed at each: a quarter of the way at a time from the file's value to each
bound, each closed from the last. Part of a range may have no answer, too little propane to
cool the gas, so between a value whose loop closes and one whose doesn't, the gap is halved,
ten times at most, till the target is bracketed; then it's Brent's.

**Its derivatives** are any recycle's (below), n* moving with the input: the loop's flow
rows have ∂n*/∂p in place of ∂g/∂p.

## Warm starts

A point of a study starts from its neighbour's solution (M8's D6), and its
answer is checked as a cold one is. What it carries was measured (M8 step
5), and is what pays:

- **Units** that can, through `Warm`: the CSTR's Newton from its last
  outlet, falling back to the inlet and continuation; an energy balance's
  T bracketed out from its last T by steps of 5 K that double, where cold
  it starts from the inlet's by 50 K; the PFR's first step.
- **Specs,** from their last values. One spec alone is met or bracketed
  near there first, by secant steps out from it, each at most four times
  the last, the first as large as the last two points' change, before the
  cold search over its bounds.
- **Tears,** with direct substitution, Newton, and in a block with specs.
  Wegstein's and Broyden's own starts beat a neighbour's tears.

With two points behind it, a tear's flows, P and h and a spec's value
start from the secant through them,

    x = b + r·(b − a),    r = (this step)/(the last step),

where both steps are along one input in one direction; a flow is held at
zero, and a tear is a PH flash from b's T. Methods' own state, Broyden's
inverse Jacobian or Wegstein's slopes, isn't carried: it took more passes.

A column (M7) is `Warm`: Naphtali–Sandholm from its last answer's x and
u, where it has the same variables, and D7's strategy where that fails. It
`Resumes` too: in a recycle each pass starts it from its own answer in the
pass before, which no M4 unit or reactor does, so their answers keep their
bits.

## Models per unit

M7's D16: a file's `[model.NAME]` are models of their own beside `[model]`,
each a unit's by its `model`, every model with the file's components. A
stream's H is in the model of the unit that made it, and a feed's in that
of the unit that takes it. Where a stream enters a unit of another model,
each pass flashes it again at its T and P in the unit's model before the
unit calculates, and keeps its jump,

    ΔH = F (h_to(T, P, n) − h_from(T, P, n)),

the two models' residual enthalpies' difference, since they share the
ideal gas. A unit's own balance is on its inlets as it took them, in its
model; the whole flowsheet's energy balance counts each jump as heat in. A
tear is flashed in the model of the unit that makes it. With `[model]`
alone nothing crosses, and every answer keeps its bits.

## Studies

A study (M8's D7, D9) solves a grid of one or two inputs' values, each
point remade from the file (D4), and evaluates its outputs there (D3, D9).

**Order.** Along the first input's values; with two, along each row of the
second's, alternating direction, so that each point's neighbour is the last
solved. Points go in chunks of 8, or as the file says: each chunk's first
point is cold and the rest warm, so the answers don't depend on how chunks
are shared out (D8's workers, step 7).

**Each point** is solved, solved with an output that has no value (its
reason kept, D9), or failed (its reason kept). The study goes on past a
failure, and the next point starts cold. Evenly spaced values are
from + (to − from)·i/(n − 1), the last set to `to` exactly.

**Workers** (D8): threads, made with `spawn`, share the loaded file, which
nothing changes, and take whole chunks from a queue as they come free. A
chunk starts cold, so its points are the same bits whichever thread solves
them, and in whichever order the chunks are taken. `reflux study` runs as
many as the processors, `NUMBER_OF_PROCESSORS` on Windows and
`sysconf(_SC_NPROCESSORS_ONLN)` elsewhere, or `--workers`.

## Sensitivities

A study's point gives the derivative of each output f with respect to each input v it's
asked for (M8's D10). It's exact (M13's D11), from the point's own solution, by the
implicit function theorem ("Sensitivities from the same system", below), and only a
unit with no derivatives of its own is differenced, alone.

**By differences of whole solves,** as all of them were until M13, is what's left where a
unit's derivatives fail. Nothing about a unit's equations is needed, and specs are met
again at each step.

    h = 10⁻⁴·|v|,    D(s) = (f(v + s) − f(v − s)) / (2s),
    f′ ≈ D(h/2) + (D(h/2) − D(h))/3                      (Richardson)

The step balances the difference's truncation, h²f‴/6, against the solves'
noise over h, ε·f/h, at ε^(1/3) for ε = 10⁻¹² (the solves' tolerance, from
the point's own solution). Each difference is over the steps the doubles
actually are, (v + s) − (v − s), not 2s. The error's estimate has two
parts:

    e = |D(h/2) − D(h)| + |Δ⁴|/h,
    Δ⁴ = f(v − h) − 4f(v − h/2) + 6f(v) − 4f(v + h/2) + f(v + h)

The first is three times D(h/2)'s truncation error, which the extrapolation
removes to O(h⁴). The second measures the solves' noise: Δ⁴'s truncation is
(h/2)⁴f⁗, so what's left is noise, about √70 times one solve's, and the
extrapolation carries about 1.9 times one solve's over h. A spec met at
10⁻¹² of its scale, or a unit's own tolerance (a PFR's rtol, which isn't
tightened), shows there. An input at 0 has no scale for a step, and is
refused with that reason; an output with no value at the point has no
derivative there, which says so. Where a stream's phases change on one side of v and
not on the other, the differences are the other side's alone, by the optimiser's
one-sided form (below), and say so: about v they'd average the two. Likewise from above
where an output turns a corner at v for any other reason, two streams at one pressure
say. The turn f(v + s) − 2f(v) + f(v − s) is s·(the change of slope) at a corner and s²·f″
where it's smooth, so over h/2 it's a half of what it is over h, or a quarter: a corner is
told from a curve at three eighths, where it's over 10⁻⁸ of f.

**What the estimate can't see:** a solve started from the point's own
solution stops where its tears move by the tolerance, which leaves an error
in proportion to how far it started, and so to the step. That's a bias
linear in the step: it cancels from both parts of the estimate, and only
the tolerance bounds it, to about ε/10⁻⁴ of the derivative, 10⁻⁸ at
ε = 10⁻¹². At a study's 10⁻⁹ it would be 10⁻⁵, which is why the tolerance
is tightened (M8 step 8 found it, by a mistake planted there).

## The optimiser

`numeric.sqp` (M8's D12) minimises f(x) subject to equalities c(x) = 0,
inequalities c(x) ≥ 0 and bounds l ≤ x ≤ u, by Han and Powell's sequential
quadratic programming as Nocedal and Wright give it (*Numerical
Optimization*, ch. 18). The problem is an interface, `Constrained`: its values,
then its gradients at the same x, so that a flowsheet differentiates from
the solve it just made.

**The QP.** At each iterate the step d solves

    minimise ½·dᵀBd + ∇fᵀd
    subject to c + ∇c·d = 0 (equalities), ≥ 0 (inequalities),
               l − x ≤ d ≤ u − x

and its multipliers λ̂ (the constraints'), μ̂ (the bounds') are the next
estimates. `numeric.qp` solves it by Goldfarb and Idnani's dual active-set
method (Math. Programming 27, 1983): from the unconstrained minimum −B⁻¹∇f,
it adds each equality not met and then the most violated inequality, by its
distance s/‖row‖. Adding row p moves d along z and the active multipliers
along −r, where

    B·z + N·r = nₚ,   Nᵀ·z = 0,

N the active rows. The step is the smaller of t₂ = −sₚ/(zᵀnₚ), which meets
p, and t₁, the least uⱼ/rⱼ over active inequalities with rⱼ > 0, which takes
one to zero and drops it. z = 0 with no t₁ proves p can't be met: the QP has
no point. The problems are small, so z and r come from the whole system,
factorised at each step.
z is taken as zero where zᵀnₚ ≤ 10⁻¹²·nₚᵀB⁻¹nₚ, its size with nothing
active.

**A QP with no point.** A linearisation can have no point though the
problem has; then the QP is relaxed, as Powell's and Schittkowski's codes
do: a variable δ ∈ [0, 1] scales each equality and violated inequality,

    ∇cᵢ·d + (1 − δ)·cᵢ = 0 or ≥ 0,   at a cost ½·ρδ²,  ρ = 10⁴·max(1, maxᵢ Bᵢᵢ),

and δ = 1, d = 0 always meets every row. A δ that comes out 1 means no step
lowers the constraints' violation, and the problem is refused: it may have
no feasible point near x. So is one whose relaxed QP fails too, which only
a badly conditioned one does.

**The answer.** x is returned once, with λ̂ and μ̂ from the QP at x:

    max |cᵢ| (equalities), max(−cᵢ) (inequalities)   ≤ tol
    ‖∇f − Σλᵢ∇cᵢ − μ_l + μ_u‖∞                         ≤ tol·max(1, ‖∇f‖∞)
    λᵢ (inequalities), μ_l, μ_u                       ≥ −tol·max(1, ‖∇f‖∞)
    |λᵢcᵢ|, μ_l·(x − l), μ_u·(u − x)                    ≤ tol·max(1, ‖∇f‖∞), the bounds' × max(1, |x|)

tol is absolute on c, so the caller scales its constraints; 10⁻⁸ by default.

**The step.** α·d is accepted by backtracking on the ℓ1 merit function

    φ(x) = f(x) + Σ νᵢ·vᵢ(x),   vᵢ = |cᵢ| (equalities), max(0, −cᵢ) (inequalities),
    φ(x + αd) ≤ φ(x) + 10⁻⁴·α·Dφ,   Dφ = ∇fᵀd − (1 − δ)·Σ νᵢvᵢ,

with Powell's weights νᵢ = max(|λ̂ᵢ|, (νᵢ + |λ̂ᵢ|)/2), at least |λ̂ᵢ|, which
makes Dφ ≤ −dᵀBd < 0. Each shorter α is the quadratic's minimum through
φ(0), Dφ and φ(α), kept within [α/10, α/2]; a step where the problem can't
be evaluated is halved. Every iterate is clamped into the bounds, which the
QP's d already keeps it within, so the problem is never evaluated outside
them.

**B.** The Lagrangian's Hessian, from the identity, by BFGS on
s = x₊ − x and y = ∇L(x₊, λ̂) − ∇L(x, λ̂), the bounds' part linear and so
cancelling, with Powell's damping:

    θ = 1 if sᵀy ≥ 0.2·sᵀBs, else 0.8·sᵀBs/(sᵀBs − sᵀy),
    r = θy + (1 − θ)Bs,   B ← B − BssᵀB/(sᵀBs) + rrᵀ/(sᵀr),

which keeps B positive definite. The first update scales the identity by
yᵀy/sᵀy (Shanno and Phua) where sᵀy > 0.

## Optimising a flowsheet

An `[optimize.NAME]` (M8's D13) is `numeric.sqp` on the flowsheet's
inputs, every evaluation a converged solve at 10⁻¹², specs and all,
started from the last evaluation's solution (D6); its first evaluation, at
the start, is cold. The problem the SQP sees is scaled:

    u = (x − lo)/(hi − lo) ∈ [0, 1],
    f = ±F/s_F,   s_F = maxₖ |∂F/∂uₖ| at the start (|F| there, or 1, if that's 0),
    c = (lhs − rhs)/sᵢ for = and ≥,  (rhs − lhs)/sᵢ for ≤,
    sᵢ = max(|lhs|, |rhs|) at the start, or 1 in SI if both are 0,

with − to maximise. The objective's gradient so starts at about 1, and
`optimize_tol`, 10⁻⁶, is the SQP's tol: well above the gradients' noise,
about 10⁻⁸ of their scale. The equalities go first, as the SQP takes them.

**Gradients** are the sensitivities (above) of the objective and of each constraint's two
sides, exact and from the evaluation's own solve (M13's D12). Where one has to come from
differences of the whole flowsheet, it's with a step of 10⁻⁴ of the largest
value the input's bounds allow, max(|x|, |lo|, |hi|), so that an input at
0 has one, and at most a quarter of its range. Where a bound is within the
step, they're one-sided, at x + σ·h·k/4, k = 0 to 4, σ = ±1 into the range:

    D(s) = (f(x + σs) − f(x))/(σs),
    R₁ = 2·D(h/2) − D(h) = f′ − h²f‴/12,   R₂ = 2·D(h/4) − D(h/2) = f′ − h²f‴/48,
    f′ ≈ R₂,   e = 4/3·|R₁ − R₂| + |Δ⁴|/h,

the first part R₁'s truncation, four times R₂'s, since 4/3·|R₁ − R₂| alone
would be R₂'s estimate with no margin. R₂ carries about 10ε/h of the
solves' noise, twice R₁'s.

`--workers` takes the inputs differenced so at once, each from the point's solution, so
the bits are the same.

**The multipliers,** unscaled, are how fast the optimum's objective
improves (falls when minimised, rises when maximised) as each is relaxed,
per unit of its own:

    an inequality:   λᵢ·s_F/sᵢ   (≥ 0)
    an equality:    −λᵢ·s_F/sᵢ   (as its right side grows, either sign)
    a bound:         μ·s_F/(hi − lo)

so that, by the envelope theorem, a bound's is ∂F/∂x at the optimum, and
a constraint's ∂F/∂x over its sides' ∂/∂x there, for one input.

## Least squares

`numeric.least_squares` (M8's D14) minimises ½‖r(θ)‖² by Levenberg and
Marquardt's method as Moré gives it (Lecture Notes in Mathematics 630,
1978), over the interface `Residuals`: r and its Jacobian J at θ.

**The step** minimises the linear model with a damping term,

    ‖J·δ + r‖² + μ·‖D·δ‖²,   by Householder QR on [J; √μ·D]·δ = [−r; 0],

so JᵀJ is never formed and its squared conditioning never paid. Dₖ is the
largest norm of column k of J seen so far, which makes the steps
independent of the parameters' scales; μ starts at 10⁻³.

**Taking it.** With ρ the residuals' fall over the model's,
‖r‖² − ‖r + J·δ‖², a step is taken where ρ > 0, and then
μ ← μ·max(1/3, 1 − (2ρ − 1)³); otherwise μ ← μ·ν, ν doubling each refusal
and back to 2 at each step taken (Nielsen). Where the model predicts a fall
below 10⁻¹⁰·‖r‖², Σr²'s rounding, tens of ε of it, can't resolve it and ρ
is noise: there a step is taken if the gradient test falls. Without that, a
fit near its minimum stalls, every step refused, before the test can be met
(M8 step 11's coverage test found it, in 1 data set of 400; the gcc check
found a window of 8ε·‖r‖² on the actual fall too narrow).

**The answer.** θ is returned once the gradient test holds,

    maxₖ |Jₖᵀr| / (‖Jₖ‖·‖r‖) ≤ gtol = 10⁻¹⁰,

the largest cosine between r and a column of J, zero at a minimum whatever
the scales; or r is zero. (JᵀJ)⁻¹ comes from the QR of J with its columns
scaled to unit length, J·S⁻¹ = Q·R:

    (JᵀJ)⁻¹ = S⁻¹·R⁻¹·R⁻ᵀ·S⁻¹,

and a diagonal entry of R below 10⁻¹⁰ of the largest is a parameter the data
don't determine, refused by its index.

**An exact fit** has no cosines to test, r being rounding, so a problem whose
residuals can all reach zero gives `atol` too (M13's D13): θ is also returned once

    ‖Q₁ᵀr‖ ≤ atol,

the length of r's part in J's columns, by the QR of the scaled J, a column that's
a combination of the others left out. That's the fall left in ‖r‖ if J held; and
where each residual is over its standard deviation, no parameter is then further
from the minimum than atol of its own standard error.

**Bounds** (M13's D13) keep every θ tried within them, as Kanzow, Yamashita and
Fukushima's constrained method does (*J. Comput. Appl. Math.* 172, 2004): the
step minimises the same model within the box l − θ ≤ δ ≤ u − θ, by Stark and
Parker's active-set method (*Computational Statistics* 10, 1995). From δ = 0
with every entry free, those free are solved for by QR; one that would pass its
bound stops there, and the rest are solved again; when none does, the stopped
entry whose bound holds δ back most is freed, and it's done when there's none.
Between one freeing and the next ‖J·δ + r‖ falls, so no set of stops comes twice, and
100·(n + 1) of them is a failure, not a loop. The
tests leave out a parameter on a bound it would cross. A problem with no bounds
takes the unbounded step, and keeps its bits.

**What the data don't determine** is said by name: R's column k, solved by back
substitution on the columns before it, is a combination of those whose
coefficients are above 10⁻⁶, or of none where the parameter does nothing.

**Leverages.** hᵢ is the i-th diagonal entry of J·(JᵀJ)⁻¹·Jᵀ, and 1 − hᵢ the rest
of 1. With Q₁ J's columns' space and Q₂ what's outside it,

    hᵢ = ‖Q₁ᵀeᵢ‖²,   1 − hᵢ = ‖Q₂ᵀeᵢ‖²,

each a sum of squares, so that neither loses its digits near 0, where the
difference from 1 would.

**χ²,** for a sum of squares' limit, is P(X ≤ x) = P(ν/2, x/2), the regularized
incomplete gamma function, by its series below x/2 = ν/2 + 1 and by the
continued fraction of 1 − P above (Numerical Recipes §6.2), and its quantile by
bisection. With ν = 1 it's the square of a normal error's two-sided limit.

**Student's t,** for the intervals, is the root of its CDF by bisection to
the doubles' resolution,

    P(T ≤ t) = 1 − ½·I_x(ν/2, ½),   x = ν/(ν + t²),   1 − x = t²/(ν + t²),

with the regularized incomplete beta I by its continued fraction (Lentz's
method, Numerical Recipes §6.4) and its front factor's
ln(Γ(a + b)/(Γ(a)Γ(b))) by Stirling's series with log1p where a is large:
the difference of two numbers near 6·10⁶ at ν = 10⁶ otherwise. It's good to
1.2·10⁻¹⁴ of t at ν ≤ 1000, and 3.2·10⁻¹² at 10⁶.

## Reconciling a flowsheet

A `[reconcile.NAME]` (M13's D13) has m readings yᵢ, each with its error σᵢ, one
standard deviation, and n inputs θ that may move within limits. With fᵢ(θ) what the
flowsheet has where instrument i reads, it finds

    min over θ of  Σᵢ rᵢ²,   rᵢ = (fᵢ(θ) − yᵢ)/σᵢ,

by the least squares above. Every evaluation is a converged solve at 10⁻¹², its
specs met, started from the last, so the reconciled flowsheet closes its balances
as any solved one does. J = ∂rᵢ/∂θₖ is exact, by the derivatives above, and
differenced only where a unit has none. It's done at the gradient test, or at
atol = 10⁻⁸ + 10⁻¹¹·maxᵢ|yᵢ|/σᵢ, the second term the solves' own rounding over the
finest error.

**How well each is known.** The errors are given, not estimated from the residuals
as a fit's are, so there's no s² and no Student's t. With J at the answer, over the
inputs no limit holds, and C = (JᵀJ)⁻¹,

    seₖ = √Cₖₖ,   θₖ ± 1.96·seₖ,
    se(fᵢ) = σᵢ·√hᵢ,

hᵢ reading i's leverage. An input at a limit has no interval.

**Whether chance explains the differences.** If the instruments are honest, Σr² is χ²
with ν = m − n degrees of freedom, n the inputs no limit holds, and it's held to
the 0.95 quantile. Each rᵢ has a variance of 1 − hᵢ, so each difference in its own
standard errors is

    zᵢ = rᵢ/√(1 − hᵢ),

which isn't defined where 1 − hᵢ is 0 (below 10⁻⁶): nothing but the reading itself
says what it should be. The k that are defined share one 5% between them,

    |zᵢ| ≤ z*,   P(|Z| ≤ z*) = 0.95^(1/k),

Mah and Tamhane's test (*AIChE J.* 28, 1982). It's exact for independent zᵢ and a
little cautious for these, which aren't: on a bypass with six meters honest
instruments raise it 4.5 times in 100, the sum of squares 5.0, and one or the
other 6.3. Of those past z* only the furthest is named, since one bad reading
pulls the others; where several are level with it to a part in 10⁶, as three
meters round one balance always are, all are named.

**One left out** has both its own error and the answer's. With g its derivatives by the
inputs,

    z = (f − y)/√(σ² + gᵀ·C·g).

All of this takes the flowsheet as straight over the readings' errors, as a fit's
intervals do.

## Fitting

A `[fit.NAME]` (M8's D14, D15) is least squares on weighted residuals,
measurement less model over its error σ (σ = w·|measured| for a relative
weight w), and the file's form of each parameter at the end:

    s² = Σrᵢ²/(n − p),   C = s²·M·(JᵀJ)⁻¹·Mᵀ,   seₖ = √Cₖₖ,
    θₖ ± t₀.₉₇₅(n − p)·seₖ,   ρₖₗ = Cₖₗ/(seₖ·seₗ),

M = ∂(the file's form)/∂(θ as fitted), the delta method, which is exact for
the linearised covariance (Bates and Watts, *Nonlinear Regression Analysis
and Its Applications*, 1988).

**Rate constants.** The kinetics are built again with the fitted numbers as
variables in the rates' context, after T and P, so the tape's reverse sweep
gives ∂r/∂θ exactly. Where an Arrhenius constant's A and Eₐ are both
fitted, and it isn't centred already, it's fitted centred on the data's
mean T, T̄:

    k = k_ref·exp(−Eₐ/R·(1/T − 1/T̄)),   A = k_ref·exp(Eₐ/(R·T̄)),
    ∂A/∂k_ref = exp(Eₐ/(R·T̄)),   ∂A/∂Eₐ = A/(R·T̄),

which takes most of A's and Eₐ's correlation out of the solve: in the file's
form, the ethylene fit's k1.A and k1.Ea correlate at 0.996. A van 't Hoff
constant's A and ΔH are centred alike. Each row's state is the ideal gas, pᵢ = yᵢP, fᵢ = pᵢ,
cᵢ = pᵢ/RT, as rate data from a differential reactor are.

**kᵢⱼ** come from bubble points: at each row's T and liquid x, the model's
bubble pressure and vapour composition (`flash.bubble_p`) less the
measured P and y, each over its error. J is by central differences,
kᵢⱼ ± 10⁻⁶, good to about 10⁻⁷: kᵢⱼ is of order 0.01 and a bubble point's
rounding about 10⁻¹².

**An activity model's pairs** (M6's D16) come from bubble points the same
way, on the γ–φ fluid with the fitted pairs in place of its own. A pair's
energy Aᵢⱼ, J/mol, is NRTL's τᵢⱼ = Aᵢⱼ/RT or UNIQUAC's τᵢⱼ = exp(−Aᵢⱼ/RT), R
the SI's exact value, and NRTL's α a number; each evaluation builds the
model again from those expressions. Its start is the model's own pair at
T₀ = 298.15 K,

    A = τ(T₀)·R·T₀ (NRTL),   A = −R·T₀·ln τ(T₀) (UNIQUAC),   α = α(T₀),

which a bank's pair, A₁₂ cal/mol over DECHEMA's R, gives at any T. J is by
central differences of an energy ± 10⁻⁴·max(|A|, 2500 J/mol) and α ± 10⁻⁴:
the bubble points' rounding, 10⁻¹², over the step is then about 10⁻⁸ of J,
and the difference's truncation about as much, which moves the answer by
as little of its standard error and stops no convergence where the data
determine the parameters. With steps of 10⁻⁶ the rounding kept NRTL's α
and both energies from the gradient test. Where they don't (α with both
energies on one isobaric binary), whether the test is met or Levenberg–
Marquardt stops at the rounding, saying so, is the platform's. The pairs fitted are written back as
`[[model.pairs]]`, each fitted energy as `"A J/mol / (R*T)"` (UNIQUAC's in
an `exp`).

**The point test** (M6's criterion 8) checks a binary's VLE data for
Gibbs–Duhem consistency, as Fredenslund, Gmehling and Rasmussen give Van
Ness, Byer and Gibbs' test (*Vapor–Liquid Equilibria Using UNIFAC*, 1977).
Gᴱ is a Legendre series, fitted to the bubble pressures alone by Barker's
method, the vapour the ideal gas:

    g = Gᴱ/RT = x₁x₂ Σₖ aₖ Lₖ(z),   z = x₁ − x₂,   k = 0 … 3,
    ln γ₁ = g + x₂ g′,   ln γ₂ = g − x₁ g′,   g′ = dg/dx₁,
    g′ = Σₖ aₖ [(x₂ − x₁) Lₖ(z) + 2x₁x₂ Lₖ′(z)],
    P_model = x₁γ₁P₁ˢᵃᵗ + x₂γ₂P₂ˢᵃᵗ,   rᵢ = (P_model − P)/P,

Lₖ by Bonnet's recursion, kLₖ = (2k − 1)zLₖ₋₁ − (k − 1)Lₖ₋₂, and
Lₖ′ = Lₖ₋₂′ + (2k − 1)Lₖ₋₁, each point at its own T for isobaric data, Gᴱ's
T-dependence over the set neglected. Then y₁ = x₁γ₁P₁ˢᵃᵗ/P_model, and the
data are consistent where the mean |y₁ − y₁,measured| ≤ 0.01. ln γ is
linear in the aₖ, so J is exact. Barker's fit can have two minima where the
data cover part of the range, so it starts from a = 0 and from the Gᴱ the
measured vapour implies, gᵢ = x₁ ln(y₁P/x₁P₁ˢᵃᵗ) + x₂ ln(y₂P/x₂P₂ˢᵃᵗ)
fitted linearly, and keeps the lower Σr².

## Activity models

M6's liquid models ([activity](../activity/model.v), D2 in
[m6-plan.md](m6-plan.md)) give each component's activity coefficient γᵢ at
a temperature and mole fractions, and nothing of phases: the γ–φ liquid is
built on them. A model holds nothing about an evaluation, so threads share
one, each with its own `Work`, which keeps what depends on T alone (each
τ, and UNIFAC's ψ and pure-group terms) until T moves, as M8's D11 keeps a
rate's K. A T the model refuses leaves nothing kept, since a refusal can
come with some of that T's parameters written.

**An evaluation answers or refuses,** with an `ActivityError` that names
what's wrong:
- **The composition:** each xᵢ ≥ 0 and finite, and |Σxᵢ − 1| ≤ 1e-12, which
  is far above normalising's rounding. All zero has no answer, and
  UNIQUAC's, UNIFAC's and Wilson's formulas give an unnormalised x a wrong,
  finite one (UNIQUAC's ln(rᵢ/R̄) moves by −ln Σxᵢ).
- **A parameter that's divided by or whose log is taken,** NRTL's G =
  exp(−ατ), τ in UNIQUAC, Λ, ψ: at least the smallest normal double,
  2.2250738585072014e-308, with finite T-derivatives. A subnormal one has
  lost digits, so its ln γ would be finite and wrong, and at 0 it's NaN.
- **The answer:** whatever was asked for, ln γ, its T-derivatives or dn, is
  finite, in every component.

**The models,** each with τᵢᵢ = 0 (NRTL) or 1 (UNIQUAC, Wilson's Λᵢᵢ):

- **Wilson** (1964): ln γᵢ = 1 − ln Sᵢ − Σₖ xₖΛₖᵢ/Sₖ, with Sᵢ = Σⱼ xⱼΛᵢⱼ.
- **NRTL** (Renon and Prausnitz, 1968): ln γᵢ = Aᵢ/Bᵢ + Σⱼ (xⱼGᵢⱼ/Bⱼ)(τᵢⱼ −
  Aⱼ/Bⱼ), with Aⱼ = Σₖ xₖτₖⱼGₖⱼ, Bⱼ = Σₖ xₖGₖⱼ and Gᵢⱼ = exp(−αᵢⱼτᵢⱼ),
  αᵢⱼ = αⱼᵢ.
- **UNIQUAC** (Abrams and Prausnitz, 1975), in DECHEMA's form, q in both
  terms and a coordination number of 10:

      ln γᵢ = ln(rᵢ/R̄) + 5qᵢ ln((qᵢ/Q̄)/(rᵢ/R̄)) + lᵢ − (rᵢ/R̄)Σⱼ xⱼlⱼ
              + qᵢ(1 − ln Sᵢ − Σⱼ θⱼτᵢⱼ/Sⱼ),

  R̄ = Σ xⱼrⱼ, Q̄ = Σ xⱼqⱼ, θⱼ = xⱼqⱼ/Q̄, Sᵢ = Σⱼ θⱼτⱼᵢ and lᵢ = 5(rᵢ − qᵢ) −
  (rᵢ − 1). ln(rᵢ/R̄) is ln(Φᵢ/xᵢ), written so that an absent component's
  xᵢ = 0 divides nothing.
- **UNIFAC**, each component i a set of subgroups k counted νₖ⁽ⁱ⁾, with rᵢ =
  Σₖ νₖ⁽ⁱ⁾Rₖ and qᵢ = Σₖ νₖ⁽ⁱ⁾Qₖ:

      ln γᵢ = ln γᵢᶜ + Σₖ νₖ⁽ⁱ⁾(ln Γₖ − ln Γₖ⁽ⁱ⁾),
      ln Γₖ = Qₖ(1 − ln Σₘ Θₘψₘₖ − Σₘ Θₘψₖₘ/Σₙ Θₙψₙₘ),
      Θₘ = QₘXₘ/Σₙ QₙXₙ,   Xₘ = Σᵢ νₘ⁽ⁱ⁾xᵢ / Σᵢ Σₙ νₙ⁽ⁱ⁾xᵢ,
      ψₘₙ = exp(−(aₘₙ + bₘₙT + cₘₙT²)/T),
      ln γᵢᶜ = 1 − Vᵢ′ + ln Vᵢ′ − 5qᵢ(1 − Vᵢ/Fᵢ + ln(Vᵢ/Fᵢ)),
      Vᵢ = rᵢ/Σⱼ xⱼrⱼ,   Fᵢ = qᵢ/Σⱼ xⱼqⱼ,

  ln Γₖ⁽ⁱ⁾ being ln Γₖ in pure i. In the original and LLE forms Vᵢ′ = Vᵢ and
  b = c = 0; in Dortmund's, Vᵢ′ = rᵢ^(3/4)/Σⱼ xⱼrⱼ^(3/4). ψ is taken between
  main groups, 1 within one. Each ln Γₖ⁽ⁱ⁾ is computed by the mixture's own
  arithmetic on xᵢ = 1, so that a pure component's γ is exactly 1.

**The derivatives, by forward differentiation.** Each formula is written
once, generic over f64 and `numeric.Jet`: a value with its first two
derivatives along one direction, whose arithmetic carries them,

    (ab)′ = a′b + ab′,   (ab)″ = a″b + 2a′b′ + ab″,
    (a/b)′ = (a′ − qb′)/b,   (a/b)″ = (a″ − 2q′b′ − qb″)/b,   q = a/b,
    f(a)′ = f′(a)a′,   f(a)″ = f″(a)a′² + f′(a)a″.

A logarithm's f″ = −k/a² (k = 1, or 1/ln 10 for log₁₀) overflows for a
below about 1e-154, where the derivative itself needn't. There, and only
there, its second derivative is taken in its other form,

    (k ln a)″ = k·(a″/a − (a′/a)²).

The f64 instance gives ln γ; the jet's value is the same bits.
- **In T,** the parameters as jets in T, each τ's own derivatives from
  `expr`'s jet pass over its tree (below), and x constant: ∂ln γᵢ/∂T and
  ∂²ln γᵢ/∂T² at constant composition.
- **In composition,** one pass for each xⱼ seeded, the parameters constant:
  ∂ᵢⱼ, the formula's derivative with the x's taken as independent. Since
  xₖ = nₖ/n, ∂xₖ/∂nⱼ = (δₖⱼ − xₖ)/n, so whatever the formula does off the
  simplex,

      n·∂ln γᵢ/∂nⱼ = ∂ᵢⱼ − Σₖ xₖ∂ᵢₖ.

  Gibbs–Duhem makes Σᵢ xᵢ·n∂ln γᵢ/∂nⱼ = 0, and n∂ln γᵢ/∂nⱼ is symmetric, n
  times the Hessian of nGᴱ/RT; the tests check both from scratch.

**The excess properties,** per mole, with R as `thermo.r_gas`:

    Gᴱ = RT Σ xᵢ ln γᵢ,   Hᴱ = −RT² Σ xᵢ ∂ln γᵢ/∂T,   Sᴱ = (Hᴱ − Gᴱ)/T,
    Cpᴱ = ∂Hᴱ/∂T = −RT(2Σ xᵢ ∂ln γᵢ/∂T + TΣ xᵢ ∂²ln γᵢ/∂T²).

`thermo.r_gas` is `quantity.molar_gas_constant`, reflux's one R: N_A·k_B =
8.31446261815324 J/(mol·K), exactly, as `expr`'s `R`, the kinetics' and the
Python `thermo`'s are. Until 0.6.0 `thermo.r_gas` and `activity.r_gas` were
8.314462618, the exact value rounded, 1.84e-11 below it, so a Gibbs reactor
or a PFR mixed two R's. ln γ doesn't involve R.

**Parameters** are expressions in T, dimensionless, parsed by `expr` (D7):
any paper's form goes in as printed. Their T-derivatives come from the jet
pass: `Expr.jet` evaluates the tree with each node on jets, its value
`eval`'s bits (a whole power by repeated multiplication, as `raise`), so a
τ's τ′ and τ″ are exact. ChemSep's banks give A in cal/mol and state no R.
Each is written with DECHEMA's, 1.98721 cal/(mol·K), the calorie cancelling.
That's confirmed for NRTL's bank (M6 step 0), and inferred for UNIQUAC's and
Wilson's, as is Wilson's form, until M6's step 12:

| Model | ChemSep's bank, written as | |
|---|---|---|
| NRTL | τᵢⱼ = `Aᵢⱼ K / (1.98721*T)`, α as printed | 352 lines, 329 pairs |
| UNIQUAC | τᵢⱼ = `exp(Aᵢⱼ K / (-1.98721*T))` | 291 lines, 273 pairs |
| Wilson | Λᵢⱼ = `Vⱼ / Vᵢ * exp(Aᵢⱼ K / (-1.98721*T))`, V each compound's Wilson volume | 366 lines, 362 pairs |

A line names its pair either way round; A₁₂ is its first compound's with the
second, turned to the model's order. A pair listed twice takes its first
listing. A pair the bank doesn't list is refused by name, unless the caller
lets it have no energy of interaction. With NRTL's τ = 0 or Wilson's Λ = 1
that pair is ideal, γ = 1 in their binary. UNIQUAC's τ = 1 removes only the
residual term: the combinatorial one, in r and q, stays, so the pair is
reported as having no residual interaction, not as ideal.

**UNIFAC's tables** are ChemSep's base files with their extensions
([components/activity.v](../components/activity.v)): main groups and their
parameters' rows, then subgroups. ChemSep numbers C=C as subgroup 9, as the
1987 *Properties of Gases and Liquids* did, so its 10 to 70 are the
published 9 to 69. Where a file contradicts itself the reader repairs it,
by the file's own evidence, and reports it:
- **A subgroup** whose main group's name is another main group's in the
  list, and neither name begins the other (so not a spelling, as Morph for
  Morpholine), takes that main group: furfural's LLE subgroup, which
  pointed to DMFA, and AC-CN's and AC-Br's, swapped.
- **A parameter row** whose name isn't its number's: an a row takes its
  names' pair when its numbers' pair is listed by another row too, or a
  number isn't in the list; a b or c row takes whichever pair the a rows
  have. Dortmund's c rows copy a name from the row above, and the numbers
  stand there.
- **A number** the list hasn't, named nothing it names, is a new main
  group, named by its rows.

And where the published table (DDBST's public pages) shows a typo,
`unifac_corrections` sets the published value, applied only where the file
still holds the shipped one: the original table's 9 parameters and 2
subgroups, the LLE table's 2 subgroups, and Dortmund's quaternary C, whose Q
is 0, with six ionic-liquid subgroups. [data-quality.md](data-quality.md)
lists every repair, and each table against `thermo`'s copy.

## The γ–φ liquid

A γ–φ fluid ([thermo/gamma_phi.v](../thermo/gamma_phi.v), M6's D4 to D6) is
a phase model whose liquid comes from an activity model and each
component's vapour pressure and liquid density, and whose vapour is the
ideal gas or an equation of state's. It has no F(T, V, n) behind its
liquid, so the flash takes it as it takes a cubic, and the TV and UV
flashes and the reactors refuse it. `Database.gamma_phi(names, options)`
([components/gamma_phi.v](../components/gamma_phi.v)) builds one from
ChemSep's banks, tables and component files.

**A solvent's fugacity** is xᵢγᵢPᵢˢᵃᵗφᵢˢᵃᵗ exp(Vᵢᴸ(P − Pᵢˢᵃᵗ)/RT), so

    ln φᵢᴸ = ln γᵢ(x′) + ln Pᵢˢᵃᵗ + ln φᵢˢᵃᵗ + Vᵢᴸ(P − Pᵢˢᵃᵗ)/RT − ln P,

- **γ** from the activity model over the solvents alone, at x′, their own
  mole fractions, x′ᵢ = xᵢ/s with s = Σ xⱼ over the solvents;
- **Pˢᵃᵗ and Vᴸ** from the component's own correlations, Vᴸ = 1/ρᴸ, the
  liquid incompressible over the Poynting integral;
- **φˢᵃᵗ** the vapour model's φ of the pure component at the correlation's
  Pˢᵃᵗ, on its vapour root, and 1 for the ideal gas;
- **Poynting's term** on by default, and off if asked, as Aspen's NRTL is.

**A Henry's-law solute's** is xᵢHᵢ,mix, so ln φᵢᴸ = ln Hᵢ,mix − ln P, with

    ln Hᵢ,mix = Σⱼ xⱼ ln Hᵢⱼ / Σⱼ xⱼ,

the sums over the solvents that have constants for it, an absent one
weighing nothing, which is `thermo`'s 'solvents_with_parameters' mode. Each
Hᵢⱼ, in Pa, is in one of two forms:
- **IAPWS's, for a gas in water** that its guideline covers (G7-04;
  Fernández-Prini, Alvarez and Harvey, 2003; 14 gases), with A, B and C
  from its Table 2:

      ln(kH/p*) = A/Tr + B·τ^0.355/Tr + C·Tr^−0.41·e^τ,   Tr = T/Tc, τ = 1 − Tr,
      ln(p*/pc) = (Tc/T)·Σ aᵢτ^bᵢ,

  on water's critical point (647.096 K, 22.064 MPa), p* being Wagner and
  Pruss's vapour pressure (IAPWS, 1992), whose six aᵢ and bᵢ the guideline
  gives. It takes the place of ChemSep's row (D6 as amended after step 6):
  ChemSep's hydrogen is 5.95 times it at 298 K and its neon 4.5e32 times
  (data-quality.md). Equation 121 can't hold it, so it's this form, on jets.
- **ChemSep's equation 121,** ln H = A + B/T + C ln T + D·Tᴱ, for every
  other gas and solvent.

A solute is outside the activity model, so its γ* is 1 (the
unsymmetric convention with no correction), it adds no volume, and it has
no Poynting term. ChemSep's banks pair water, the one solvent with
constants, with none of the gases, and its UNIFAC tables have no group for
hydrogen, CO, CO₂, nitrogen, oxygen or the noble gases, so there is no γ∞
to correct by for those (the light hydrocarbons, made of UNIFAC's own
groups, could take theirs from it, a later piece), and no gas's volume at
infinite dilution. (`thermo`
gives a solute the symmetric γ from the whole model, and Poynting on any
volume it's given; the two agree on an ideal solvent, which is how they're
compared.) ChemSep's bank has 41 gases, all in water, and IAPWS 14, all
but sulfur hexafluoride among them.

**Which compounds are solutes:** those named, and any with a constant in
another compound present whose Tc is below the lowest T at which a
compound that can only be a solvent has a vapour pressure: wherever the
liquid can be had, such a gas is above its critical point. A fluid where no
T is inside every solvent's correlations is refused when it's built, naming
the solvent above its critical point there.

**The liquid's volume** is Σ nᵢVᵢᴸ over the solvents, with no excess volume
(D4), and (∂V/∂T)_P = Σ nᵢ dVᵢᴸ/dT. It is incompressible, so (∂P/∂V)_T is
−∞, and it has no Cv and no speed of sound: NaN, as the seam allows.

**Which phase is which.** `phase(T, P, n, root)` gives the liquid, the
vapour model's vapour (the ideal gas, or a cubic's vapour root), or the one
of lower Σ nᵢ ln φᵢ, which is G less the ideal gas's at the same (T, P, n).
A state's label and derivatives come from the model that made it: a
liquid's volume is Σ nᵢVᵢᴸ to the bit, and a vapour whose volume ever
equalled it would be refused.

**Its derivatives**, all exact but φˢᵃᵗ's second:
- **In T,** through jets (`numeric.Jet`, as the activity models use):
  `tdep.Correlation.jet` gives each vapour pressure and density with its
  first two T-derivatives, for the forms a γ–φ liquid is made of (10, 16,
  101, 105 and 106); the activity model gives ∂ln γ/∂T and ∂²ln γ/∂T², and
  each ln Hᵢⱼ is a jet.
- **φˢᵃᵗ's:** d ln φˢᵃᵗ/dT = ∂ln φ/∂T + ∂ln φ/∂P·dPˢᵃᵗ/dT exactly, at
  (T, Pˢᵃᵗ(T)), and its second by Richardson's extrapolation of central
  differences of the first, steps h = 10⁻⁴T and h/2,
  (4D(h/2) − D(h))/3: an equation of state has no third derivatives of F.
- **In P:** ∂ln φᵢ/∂P = −1/P + Vᵢᴸ/RT, the second term for a solvent with
  Poynting's term only.
- **In n:** a solvent's n·∂ln φᵢ/∂nⱼ is the activity model's over x′,
  divided by s, and 0 in a solute's amount; a solute's is
  (ln Hᵢⱼ − ln Hᵢ,mix)/Σₖ xₖ in a solvent j with a constant, the sum over
  those, and 0 otherwise.

**Calorics from the fugacities** (D5), with R as `thermo.r_gas`:

    Hʳ = −RT² Σ nᵢ ∂ln φᵢ/∂T,   Gʳ = RT Σ nᵢ ln φᵢ,   Sʳ = (Hʳ − Gʳ)/T,
    Cpʳ = ∂Hʳ/∂T = −RT(2Σ nᵢ ∂ln φᵢ/∂T + T Σ nᵢ ∂²ln φᵢ/∂T²).

So a pure liquid's heat of vaporisation is Clapeyron's, T·ΔV·dPˢᵃᵗ/dT on
its own Pˢᵃᵗ and both phases' volumes, and the mixture's Hᴱ is the activity
model's: no ΔHvap correlation enters.

**Why φˢᵃᵗ at the correlation's Pˢᵃᵗ.** Only there is a pure liquid's
fugacity its vapour's at its own vapour pressure: at Pˢᵃᵗ, xγ = 1 and the
Poynting term vanishes, so f = Pˢᵃᵗφ(Pˢᵃᵗ), the vapour's. `thermo` takes
φˢᵃᵗ at the equation of state's own Pˢᵃᵗ instead, which moves a pure
liquid's ln f off its vapour's by the difference of the two ln φ's: up to
3.3e-4 for methanol and water and 9.0e-4 for ethanol under PR, from 300 to
355 K. The tests move `thermo`'s answers onto reflux's φˢᵃᵗ before
comparing.

**What it refuses**, with its reason (D4): a T outside a solvent's vapour
pressure or density range, or a solute's Henry's-law range, for the liquid
and for the phase of lower G alike, never the vapour in the liquid's place;
a liquid of solutes alone; a solute with a constant in none of the solvents
present; and a T where the vapour model has no vapour root at Pˢᵃᵗ, so no
φˢᵃᵗ. A flash reports a refused phase as `no_volume_root`, the kind that
says the model has no such phase there.

**Kept until T moves** (D4): each solvent's ln Pˢᵃᵗ, Vᴸ and ln φˢᵃᵗ, each
ln Hᵢⱼ as jets, and the activity model's own `Work`, in a `GammaWork` that a
model's `scoped()` copy holds (the seam's workspace, above). A model without
one makes its own for each call, with the same bits. A refusal leaves
nothing kept.

## Reports

The report (M4's D11) is the solution in SI, with what a reader works out from
it written beside it ([report-format.md](report-format.md)). For a stream with
molar flows nᵢ, the flash's composition zᵢ (which an empty stream keeps) and
molar masses Mᵢ:

| | |
|---|---|
| mass flows | mᵢ = nᵢMᵢ, and ṁ = Σ mᵢ |
| mass fractions | wᵢ = zᵢMᵢ / Σⱼ zⱼMⱼ |
| volume flow | F·v, at the stream's T and P |
| each phase | its own state, which is one mole of it: x, h, s and v |

Report format 4 (M6's D13) adds how the fluid was built: an equation of
state's kᵢⱼ for every pair, or a γ–φ fluid's activity model, vapour and
solutes, each binary pair's parameters as the expressions the model
evaluates, and each pair's source, a bank's line with its DECHEMA reference,
the file, or none listed.

A unit's balance is the one `solve` checks (D8), on the inlets it was
calculated from: its worst component against its flow F, and its energy
against F·RT at its hottest inlet,

    maxᵢ |Σ_in nᵢ − Σ_out nᵢ| / F,    |Σ_in F h + Σ q − Σ_out F h| / (F·R·T_max)

and 0 for a unit with nothing coming in. The whole flowsheet's is the same
over its feeds and products, with T the feeds' mean weighted by flow.

**Numbers for reading** are rounded to n significant figures by
`math.round`, half away from zero, and printed as integers, so tcc and gcc
print the same. With e = ⌊log₁₀|x|⌋,

    m = round(|x| · 10^(n−1−e)),    and if m = 10ⁿ, e + 1 and again

For n − 1 − e below 0 it divides by 10^(e−n+1), which is exact, rather than
multiply by 10^(n−1−e), which isn't: 846064.9999999999 × 0.1 rounds to the
tie 84606.5, and up, where the quotient by 10 is below it. A log₁₀ that rounds
up just short of a power of ten needs nothing: m rounds up to 10ⁿ⁻¹ with it.

## The C API

M10a's library ([capi/](../capi), declared by
[capi/reflux.h](../capi/reflux.h)) is the one place reflux meets another
language, so its conventions are the same for every function (M10a's D2):

- **A result code,** 0 or negative for a failure of the whole call, with the
  reason written into a buffer the caller passes, NUL-terminated and cut at
  the start of a UTF-8 character. A per-point status comes in step 4.
- **Fixed widths:** `int32_t`, `int64_t`, `double` and pointers. Every array is
  allocated by the caller, so no memory of V's reaches it but handles.
- **Handles** are `int64_t` ids into a registry, a map behind a lock, from a
  counter that never repeats. An id at or below the counter that the map
  lacks was freed; any other isn't a handle. The registry is also what keeps
  an object alive: the collector can't see the caller's references.
- **Threads:** every function registers the calling thread with the collector
  for the length of the call, and unregisters it after, so a thread the
  collector never knew (Python's) can allocate and collect. The library
  starts itself on its first call, which mustn't race, so one call comes
  first, from one thread: the Python package makes it at import.
- **The first call's thread** is where the collector starts, and the
  collector keeps it registered as its main thread. On Linux a registered
  thread that has ended makes the next collection abort, so the library
  unregisters it at the end of that call, unless it's the process's first
  thread, which lives as long as the process. Then it registers per call,
  like any other. Windows drops an exited thread itself.
- **Exports** are exactly the header's functions: a `.def` file on Windows and
  a linker version script on Linux, both written from the header by
  [tools/python.vsh](../tools/python.vsh). Windows' has one name more, V's own
  table `_v_interface_exports`, which V puts in every library it builds there
  and nothing here reads. On Windows the header is compiled
  with the module, so a declaration that disagrees with the code fails the
  build. That's also why the header has no `const`: V can't write it, so
  the definitions it generates take `char *`, and a `const char *` in the
  header would conflict.
- **Text** goes in as NUL-terminated UTF-8, checked, and comes out into the
  caller's buffer with the room it takes in `*needed`. Text that doesn't fit
  is `REFLUX_TOO_SMALL`, with nothing written, and the Python package asks
  again with the room it was told. What comes out is in formats already
  documented: a compound is its component file
  ([data-format.md](data-format.md)), the index is `index.toml`'s format, and
  a fluid's setup is TOML written by `components.Setup.to_toml`. Floats are
  V's shortest round-trip form, so they read back exactly.
- **Codes** say whose the failure is: `REFLUX_BAD_ARGUMENT` for anything the
  caller could get wrong, checked before the V API is called; `REFLUX_BAD_HANDLE`
  for an id that isn't a live handle of its kind (a fluid's where a database's
  belongs, say); `REFLUX_NOT_FOUND` for a compound lookup, whose reason names
  the closest; and `REFLUX_DATA_ERROR` for what the data can't do, which is
  what's left of `components`' failures once the arguments are checked.
- **Many points in a call.** A function over points takes their number n,
  and each per-point input with a count of 1 or n, so a scalar or one
  composition needn't be repeated. The Python package passes an array that's
  already of the points' shape, C-contiguous `float64`, as it is, and
  broadcasts the rest by NumPy's rules. Outputs are property-major,
  `out[k·n + i]`, so each property's values are contiguous: a NumPy array of
  the points' shape with no copy.
- **A status per point** (`REFLUX_POINT_*`, whose flash kinds follow
  `flash.Failure`'s order). A point without an answer gets NaN, and
  `REFLUX_NO_PHASE` for its label, and leaves the others as they would be
  alone. `err` holds the first failed point's reason, so a point's reason is
  the same call made for it alone (M10a's D7).
- **A point's inputs are checked first:** finite, with T and P above zero and
  z not negative nor all zero. thermo's own check is `t <= 0.0`, which NaN
  and ∞ pass.
- **Properties per mole** are the V API's extensive ones divided by Σz, so a
  V program doing the same gets the same bits (criterion 3). A compound's
  vapour pressure is the fluid's cubic for it alone, with its own α, or a
  pure fluid's own model, or IF97's region 4 through `thermo.Saturates`; a
  γ–φ fluid has none of its own, and the call is refused. An incompressible
  phase ((∂P/∂V)_T = −∞, a γ–φ liquid) has no Cv and so no speed of sound
  (the seam's NaN): those two are NaN at a point that is otherwise answered,
  where any other value that isn't finite leaves the point without one.
- **Fluids beyond the cubics** (ABI 2, M10b's D9): IAPWS-95 and IF97 water
  by equation, and `reflux_fluid_gamma_phi`, a γ–φ fluid as a file's
  `[model]` builds it (`components.Database.gamma_phi`): its liquid model,
  its vapour (the ideal gas or a cubic, with its bank's kᵢⱼ or none),
  Poynting, Henry's-law solutes, whether a pair the bank lacks is ideal, and
  pairs given as expressions, each read by `activity.plain` before
  `components` sees it, so a bad one is `REFLUX_BAD_ARGUMENT`. Its setup is
  `GammaPhiSetup.to_toml`, each compound's `solute` in place of an α and
  each solvent pair's parameters with their source. TV and UV need F(T, V,
  n), which IF97 and a γ–φ fluid lack: the call is refused as a whole.
- **One flash function, one layout** (M10a's D6). `reflux_flash` takes a
  spec saying what a point's two values are, (T, P) for the PT flash. It
  writes the whole's β, T, P, H, S and V per mole of feed, and each phase's
  fraction, V, H, S and composition in the place of its label: the
  liquid's (0), the vapour's (1), then since ABI 2 the second liquid's (2),
  which M6's D9 names liquid2, the denser of two liquids by mass. Each phase
  takes its label's place, the others NaN, so the vapour's composition is
  always the same column of the arrays. In ABI 1 the layout had two places,
  and two liquids or three phases were `REFLUX_POINT_MORE_PHASES` (M6's D14
  as settled in its step 7); now that status is a fourth phase or a third
  liquid alone. The whole's H, S and V are its phases', summed in the
  flash's order, as `flowsheet.Stream` sums them.
- **Held to the V API bit for bit.** `tools/capi_reference.v` computes a
  reference set of states with `components`, `thermo` and `flash` alone, as
  the header documents each point, and the Python tests compare the
  library's answers with it to the bit. Both are built by one compiler with
  one set of flags, because bits differ between compilers and maths
  libraries (M10a's D12). The flags include `-ffp-contract=off`. Where the
  target has FMA, gcc fuses a·b + c into one rounding wherever its inlining
  lets it, and the library (`-shared`, without LTO) and the reference (with
  it) would differ. Ubuntu's CI found it (M10a's exit review).
- **The specs** are PT, PH, PS, TV, UV, and the vapour-fraction flashes TVF
  and PVF, whose β of 0 or 1 makes a bubble or dew point. Each checks its own
  two values before the feed. A vapour-fraction flash gives both phases,
  even one with no moles, whose composition is the incipient phase's.

### Flowsheets through the C API

M10b's flowsheets cross as text (its D2): a file's text in, loaded by
`flowsheet.load_text` with the command line's unit types, and the command
line's reports out, JSON. No unit, stream or spec has a C type, so every
unit type, key and check the file has, a caller has, and the file's format,
which is versioned, is the only thing to keep in step.

- **A handle** holds a `Loaded`, its last two solutions and the inputs set
  since it was loaded (D4). A warm solve starts from them as a study's next
  point does (M8's D6): from the last solution alone, or along the line
  through the last two where the same inputs moved. A handle is used by one
  thread at a time: a busy flag, set and cleared under the registry's lock,
  makes a second thread's call `REFLUX_BUSY`, never a race.
- **Inputs by key** (D6) are `Loaded.input` and `Loaded.with`, which remake a
  feed or unit by its maker to the bit (M8's D4); a structural change is a
  new load.
- **The stream table without the report** (step 12, D5 as amended): a
  report is the one struct every result comes from, but it carries every
  unit's results, and a PFR's its profile, 182 kB for the reformer's 472
  steps, made, copied and parsed at every solve of a loop.
  `reflux_flowsheet_streams` gives the last solution's streams as doubles,
  a row a stream in the report's order: its 9 values (T, P, β, the molar,
  mass and volume flows, H, S, V), its molar and mass flows and mole and
  mass fractions by compound, then each place's 7 values (fraction, H, S,
  V, μ, λ, σ) and composition, liquid, vapour, liquid2 as a flash's, NaN
  for an absent phase or a null. They're `Loaded.stream_reports`, the
  report's own entries, so the same doubles; `reflux_flowsheet_layout`
  gives the compounds and the streams' names and ends, which no solve
  changes. The package's `solve(report=False)` reads both into the same
  `Streams`, slices of one array.
- **Studies, optimisations and fits** run inside the library, on its
  workers, as the command line runs them (D7); a study given as text is read
  against the loaded flowsheet by the file's own study reader.
- **Held to the command line bit for bit** (step 10). `tools/python.vsh
  test` builds `reflux` itself with the library's compiler and flags, and
  the Python tests run it as a process: every golden flowsheet's report,
  read from its file and built in Python, a study's on 1, 2 and 4 workers,
  an optimisation's, a fit's, a refused file's and a failed solve's, and the
  exit script's solve and sweep, each byte for byte as `reflux … --json`
  writes it (a report from Python names no file, so the exit script's are
  compared with the file's name left out). The command line, not a copy of
  what `main.v` does, so that its own path, `main.v`'s options and makers
  included, is what's held.

### Units written in Python

A `python` unit (file format 7, M10b's D8) is a black box with streams in
and out, the roadmap's G7: its work is a class's, outside reflux, and reflux
does everything around it.

- **`flowsheet.ExternalUnit`** runs a class through the `Classes` interface,
  which a load is given (`LoadParams.classes`). The command line gives none,
  so a file with such a unit is refused at its `type`, saying why. Its
  parameters are numbers or quantities of any dimension, given to the class
  in SI and inputs like any other's, so a study varies them.
- **The class gives each outlet's molar flows and two values of its state,**
  T and P or P and H, and optionally a duty and warnings. reflux checks each
  value (flows finite and not negative, T and P above zero, H and the duty
  finite) and flashes the outlet as the heater flashes its own: PT, or PH
  from the inlet's T, on the inlet's composition where its flows are that
  inlet's bit for bit, else on its flows normalised (D8 as amended). A unit
  doing a heater's work is then the heater's flowsheet to the bit.
- **Its duty** is the one given, or the energy balance's: for one inlet
  and one outlet with the same flows the heater's own F·(h_out − h_in),
  else ΣF·H out less ΣF·H in. The solver checks its balances as any unit's,
  a duty given included, and on its elements where it says it reacts
  (`kinetics.element_rows`, the reactors' rows).
- **A failure** is the unit's, `unit_failed`: the class's own (a Python
  traceback, from `calculate`'s frame down) or what it gave that can't be
  used, saying what. Report format 7 is format 6 with that kind (D11).
- **Through the C API** the class is one callback, `reflux_unit_fn`, and a
  context for each class, given at load. Each inlet is a row in
  `reflux_flash`'s layout (its flows, β, T, P, H, S and V, then each place's
  fraction, V, H, S and composition, NaN for a phase it hasn't); the
  outlets come back as `nc + 2` numbers and a spec each, the duty NaN unless
  given, and up to 16 KiB of text. An uncaught ctypes exception returns
  garbage (step 0), so the library takes nothing it's given on trust: a spec
  of neither kind, text that isn't UTF-8 (its last byte is made a NUL
  first), and every value above are refused with their reasons. The
  callback is held in a struct with a method, never a closure.
- **In Python,** `reflux.Unit`'s one callback, `_dispatch`, finds the class
  by its context, makes an instance per unit name, and never lets an
  exception cross into the library. A study's workers call it from V's
  threads, each registered with the collector, one at a time in Python.

### Where the data comes from

A **data root** is a directory with `components/`, a file per compound, and
`vendor/chemsep/`, ChemSep's kᵢⱼ banks (`pr.ipd`, `srk.ipd`) and
Mathias–Copeman constants (`mc-PR.lib`). `components.open(root, extra)` opens
one, with directories of the caller's own compounds after its own, and the
`Database` it returns keeps its root's `vendor/chemsep/`, so a fluid's kᵢⱼ and
α come from the same copy of the data as its compounds (M10a's D9). The
default root, `components.data_root()`, is the first there is of three (M15's
D14):

1. `$REFLUX_DATA`, if that's set.
2. The `data` folder beside the program, if it's a data root. A downloaded
   reflux has one, so it works from wherever it's unpacked, and so does a
   symbolic link to it.
3. The source tree's `data/`, whose path V fills in when it compiles
   (`@VMODROOT`). So a library or a binary built from the source tree finds the
   data wherever it's moved to, as long as the tree stays.

The Python package looks inside itself in place of the second: a wheel has a data
root in `reflux/data/`, and the package opens it and passes the library its
handle.

A copy of the data can go anywhere with `REFLUX_DATA` pointing at it. Before
M10a, that named the compounds' directory alone, and the kᵢⱼ always came from
the source tree.

## Columns

M7 ([columns/](../columns/stage.v)): the shortcut column (D4); the
equilibrium-stage column's equations (D5), bordered by its duties, ratios
and specs, their exact Jacobian and its block LU (D6); Naphtali–Sandholm
and Russell's inside-out method with D7's strategy, from D8's start; specs
as equations over the column's names (D10); and the check every answer
must pass (D9).

### The shortcut column

On relative volatilities αᵢ (over the heavy key), the feed's flows fᵢ, its
liquid fraction q, and the keys' distillate flows d_LK and d_HK
([shortcut.v](../columns/shortcut.v)):

- **Fenske:** N_min = ln[(d_LK/b_LK)(b_HK/d_HK)] / ln α_LK,HK.
- **The split at total reflux:** with r = (d_HK/b_HK)(αᵢ/α_HK)^N_min,
  dᵢ = fᵢr/(1 + r) and bᵢ = fᵢ/(1 + r), both directly, so a trace's small
  one keeps its digits (Seader, Henley and Roper, (9-15), (9-16)).
- **Underwood:** the roots θ of Σᵢ αᵢzᵢ/(αᵢ − θ) = 1 − q, one between each
  adjacent pair of the distributing components' α's; then
  Σᵢ αᵢdᵢ/(αᵢ − θₖ) = V_min for each root, linear in V_min and the
  distributing non-keys' dᵢ, solved by LU; R_min = V_min/D − 1. The first
  equation's left side rises from −∞ to +∞ between adjacent poles, so each
  root is unique; its bracket's ends are found by halving from the
  interval's middle towards each pole, since a trace's root lies within its
  z of the pole, and Brent finishes it.
- **Which non-keys distribute:** the keys and anything between them do.
  The next non-key out on the light side is tried, one more root and its d
  unknown, and kept while its d comes out strictly between 0 and its feed;
  then the heavy side. One that doesn't distribute leaves wholly in its
  product, and none beyond it on that side is tried.
- **Gilliland, by Molokanov et al. (1972):** X = (R − R_min)/(R + 1),
  Y = 1 − exp[(1 + 54.4X)/(11 + 117.2X)·(X − 1)/√X] (as −expm1, so Y keeps
  its digits as X → 1), N = (N_min + Y)/(1 − Y). N counts equilibrium stages,
  a partial reboiler's among them, a total condenser's not.
- **Kirkbride:** N_R/N_S = [(z_HK/z_LK)(x_LK,B/x_HK,D)²(B/D)]^0.206 on the
  total-reflux split, N_R + N_S = N; the feed stage in D3's numbering is
  round(N_R) + 1, plus 1 below a total condenser.

On a fluid (`shortcut`):

- **The α's** are the geometric mean of the top's and the bottom's: the
  distillate's bubble point (its dew point from a partial condenser) and
  the bottoms' bubble point, each K = exp(ln φᵢᴸ − ln φᵢⱽ) from the two
  phases, so a trace has its K. They start at the feed's bubble point and
  are iterated with Fenske's N_min and split until the distillate's flows
  move by less than 1e-13 of the feed (100 iterations at most).
- **q** = (h_dew − h_F)/(h_dew − h_bub), the feed's molar enthalpy against
  its own composition's dew and bubble points at the column's pressure.
- **The duties:** the condenser condenses (R + 1)D (R·D for a partial
  condenser) of vapour of the distillate's composition, from its dew point
  to its bubble point; the reboiler closes D·h_D + B·h_B − F·h_F − Q_c.
- **Refused,** with why: keys not two components of the feed, or out of
  order; recoveries not 0 < hk < lk < 1; R/R_min not above 1, or R not
  above R_min; R_min not positive; two components of one α.

### The stage and its equations

A Config ([stage.v](../columns/stage.v)) is the column as a file says it:
stages numbered from the top (a condenser stage 1, a reboiler the last),
its condenser (total, partial, partial with both distillates, or none) and
reboiler (partial or none), feeds whole on their stages with their total
enthalpy, side draws of either phase at a rate, as a fraction of the
phase leaving, or free (its ratio then fixed by a spec), heaters, a
pressure profile (the top stage's, below any condenser; then a drop per
stage or the bottom's, linear; the condenser's own), a total condenser's
subcooling (to a T, or a margin below its bubble point), and its specs. A
feed below its stage's pressure is taken at its enthalpy, with a warning.
A component in no feed has no variables (D5).

**Variables** (D5): each stage's vapour and liquid flows of each component
fed, vᵢⱼ and lᵢⱼ (mol/s), and its Tⱼ: 2C + 1 a stage. lᵢⱼ flows to stage
j + 1 (the bottoms from the last), vᵢⱼ to stage j − 1 (the overhead from
the first); a draw leaves besides.

**The border** (D6 as amended in step 4): its unknowns u are the
condenser's duty, the reboiler's, a total or mixed condenser's s (its
liquid distillate's ratio to the reflux), and each free draw's ratio; its
rows G are a total condenser's energy balance and the specs. So a spec may
name any stage, and every block is regular. The degrees of freedom are
u's size less one for a total condenser: one for a condenser, one for a
reboiler, one more for a mixed condenser, one for each free draw.

**Rows,** stage j's in its own block ([mesh.v](../columns/mesh.v)):

    Mᵢⱼ = aⱼlᵢⱼ + bⱼvᵢⱼ − lᵢ,ⱼ₋₁ − vᵢ,ⱼ₊₁ − fᵢⱼ                  (÷ F)
    Eᵢⱼ = ln(vᵢⱼ/Vⱼ) + ln φᵢⱼⱽ − ln(lᵢⱼ/Lⱼ) − ln φᵢⱼᴸ
    Hⱼ  = aⱼH̃ᴸⱼ + bⱼHⱽⱼ − H̃ᴸⱼ₋₁ − Hⱽⱼ₊₁ − H_Fⱼ − Qⱼ           (÷ F·10⁴ J/mol)

- aⱼ = 1 + U/Lⱼ for a liquid draw at a rate U, 1 + its ratio by fraction,
  1 + r for a free draw's ratio r or a condenser's s in the border; bⱼ
  likewise for a vapour draw.
- A total condenser's vapour is incipient, b = 0, its scale set by the row
  V₀ − L₀ = 0 in its block's H place, so its E rows make its liquid its
  bubble point; its energy balance is the border's first row.
- H̃ᴸ is the liquid as it leaves: a total condenser's at its subcooled T.
- Qⱼ is the stage's heaters' and, on the condenser or reboiler, its duty
  from the border.
- **The Jacobian is exact** through the phase seam: ∂Eᵢⱼ/∂vₖⱼ =
  δᵢₖ/vᵢⱼ − 1/Vⱼ + (n∂ln φᵢ/∂nₖ)ⱽ/Vⱼ, likewise for l with the signs turned,
  ∂Eᵢⱼ/∂Tⱼ = ∂ln φᵢⱽ/∂T − ∂ln φᵢᴸ/∂T; ∂H/∂Tⱼ = Cp of each phase leaving
  (times ∂T_out/∂T, 0 for a subcooling to a given T), ∂H/∂lₖⱼ = aⱼh̄ₖ +
  H̃ᴸ∂aⱼ/∂lₖ, with each partial molar enthalpy h̄ₖ = hₖⁱᵍ(T) −
  RT²(∂ln φₖ/∂T)_P,n; ∂Mᵢⱼ/∂r = lᵢⱼ (vᵢⱼ) and ∂Hⱼ/∂r = H̃ᴸⱼ (Hⱽⱼ) for a
  ratio in the border, ∂Hⱼ/∂Q = −1. Stage j's rows touch only stages
  j − 1, j and j + 1, so A is block tridiagonal (D6); B, C and D are the
  border's columns and rows.

### Specs

Each spec is an `expr` equation over the column's names
([specs.v](../columns/specs.v), D10 as amended in step 6), all compiled
onto one tape:

- `reflux_ratio` = L₀/D, D every top product (the vapour's V₀ and the
  liquid distillate's s·L₀); `boilup_ratio` = V_N/L_N; `condenser.duty`
  and `reboiler.duty`, the border's;
- each product's `.F`, `.T`, `.n[c]` and `.x[c]`: the distillate s·l₀ at
  T_out, the vapour v₀, the bottoms l_N, a draw rᵢ·f or U·fᵢ/F_phase of its
  stage's phase. A product's composition is its stage's phase's, so no
  ratio or rate enters it;
- `feeds.F` and `feeds.n[c]`, constants; and `stageK.T`.

A spec's row is (lhs − rhs)/scale, the scale by its units: a flow's F, a
power's F·10⁴ J/mol, a temperature's 100 K, else 1. Its derivatives are
the tape's in each name, chained through each name's own in z = [x, u].

Before anything is solved, what the specs fix outright (a name equal to a number) and
the draws' own rates are held to the feeds, F = Σ feeds.F and fᵢ their component i
(M16, `within_feeds`). Refused, each to 1e-9 of its flow: products asked for at more
than F in all, or at all of F where another product must have some; component i asked
for at more than fᵢ; a mole fraction above 1; and a product's F·xᵢ above fᵢ.

### Naphtali–Sandholm

[newton.v](../columns/newton.v) (D7). Each iteration evaluates F and G and
their Jacobian, then solves

    A·Δx + B·Δu = −F,   C·Δx + D·Δu = −G

by the Schur complement: X = A⁻¹B and y = A⁻¹F from A's one block
factorisation, (D − C·X)·Δu = −G + C·y (a dense system of the border's
size), and Δx = −y − X·Δu. A's rows are each scaled by their largest
entry, F's and B's with them, so that a trace's 1/lᵢ in its E row doesn't
make a block fail the LU's pivot test; B's and D's columns by each border
unknown's size (a duty by max(|Q|, F·10⁴ J/mol), a ratio by itself).

The step is solved first with each flow's column of A and C scaled by the
flow (step 12), so that it is solved for each flow relative to itself:
unscaled, its rounding is relative to the largest flows, and a trace's step
can be many times the trace (5.7e-42 mol/s given 1.4e-26 in the sweep),
which its E row's logarithm can't follow. Where that step can't be solved
(a block singular to working precision) or doesn't descend, the step is
solved again unscaled.

The step is scaled whole so that no T moves more than 10 K. Each flow the
step takes below a tenth of itself falls instead to x·max(0.01,
0.1·e^(r + 0.9)), r = α·Δx/x its step in ln x to first order (D7 as
amended in step 12): continuous with the step at a tenth, so that two
flows asked to vanish together keep their logs' difference, a trace's E
row's correction; never below a hundredth an iteration. Each ratio is held
to at least a tenth of its value. A backtracking line search asks
|(F, G)|₂ to fall by 1e-4 of the step's fraction, until every row is within
1e-6 of its terms' size (below), where the step is taken whole. It's
converged when every row is within 1e-12 of its terms' size: a stage's M
and H rows (and a total condenser's scale row and energy balance) over
max(1, the flows through it over F), its E rows over max(1, (4.94e-324/m)/ε)
with m the smaller of the component's two flows on the stage (a denormal
flow's log is rounded to its last bit, not ε), a spec over max(1, its
larger side over its scale). Then the check (below) must pass.

### The start

[start.v](../columns/start.v) (D8). A spec that fixes one name outright
(`bottoms.F = 55 mol/s`, either way round) gives its value; the file's
estimates come first.

- **With a condenser and a reboiler:** D from an estimate, a D or B spec,
  two specs that fix it by a balance on one component (a mole fraction
  in a product with the same component's flow in that product, F = n/x,
  or in the other, F = (fed − n)/x; a spec fixes a name where its one side
  is that name alone and its other has none but the feeds', taken as
  known), or the components whose K at the feeds' bubble point is above 1
  (a column with only its top and bottoms takes the balance); the
  reflux ratio from an estimate, a spec, a boil-up ratio, or 2. The
  products' compositions are a sharp split by K, keeping 1e-4 of each
  component's share of the feed. Each stage's liquid is linear between
  them at its bubble point, its vapour the bubble point's; a stage whose
  liquid has no bubble point (it would split, say) takes T linear between
  its nearest neighbours that have one, or the nearest's at an end, and its
  vapour by K there. A boil-up ratio gives R as (rb·B + the feeds' vapour)/D
  − 1, at least 0.2. The flows are
  constant molar overflow from L₀ = R·D down and from the boil-up up, with
  each feed split by its q and each draw. This is the products' start
  (`StartKind.products`).
- **The linear-T start** (`StartKind.linear_t`, D8 as amended in step 12),
  for the same columns, made from the products' start: T linear from the
  top product's bubble point (its dew point at a partial condenser, midway
  between the two at a mixed one) to the bottoms' bubble point, or between
  the file's estimates, as Seader, Henley and Roper start the bubble-point
  method (3rd ed., §10.3.2, p. 382); K at each stage's T and the products'
  start's phases there; each component's balances at constant K, one
  tridiagonal system each, at the same flows. A wide-boiling column's
  stages are mostly near one product, its T jumping within a stage or two
  of the other end, where the products' start, its liquids linear between
  the products', puts most stages near the lighter's bubble point.
- **Otherwise:** T linear between the topmost and bottommost feeds' T (by
  their PH flashes); the flows by constant molar overflow; each
  component's balances at constant K, Sᵢⱼ = KᵢⱼVⱼ/Lⱼ, one tridiagonal
  system each, by Thomas. With one end (a reboiled absorber, a refluxed
  stripper), the bubble-point method's passes follow: each stage's T its
  liquid's bubble point, K again, the balances again, five balances at
  most, until no T moves 0.1 K.
- A free draw's ratio starts at its spec's flow over its phase's (if a
  spec fixes its flow) or 0.1. A feed the flash can't take is a vapour at
  the T of its enthalpy.
- The duties are the energy balances at the start.

### Inside-out

[inside_out.v](../columns/inside_out.v), Russell (1983), D7 as amended in
step 5.

- **The simple models,** fitted at each stage's T* from the phase model:
  ln Kᵢⱼ = ln αᵢⱼ + ln K_b,j with ln K_b = Aⱼ − Bⱼ/T. The base's slope is
  Russell's: with tᵢ = ∂ln Kᵢ/∂(1/T) = −T²(∂ln φᵢᴸ/∂T − ∂ln φᵢⱽ/∂T) and
  wᵢ = yᵢtᵢ/Σyₖtₖ, B = −Σwᵢtᵢ. The base's value cancels between α and A
  (each simple ln Kᵢ is ln Kᵢ(T*) − B(1/T − 1/T*) whatever it is), so it
  is 0 at T*: ln αᵢ = ln Kᵢ(T*), A = B/T*. Each phase's molar enthalpy is
  Σzᵢ[hᵢⁱᵍ(T*) + Cpᵢⁱᵍ(T*)(T − T*)] + c + d(T − T*), with c its departure
  from the ideal gas at T* and d its Cp's. A Σyt of nearly 0 (K not moving
  with T) is refused.
- **The inner loop:** unknowns ln S_b,j (each stage a vapour leaves) and the
  log of each ratio a phase leaves by (s, each free draw's, each rate
  draw's). Then for each component −lⱼ₋₁ + (aⱼ + bⱼSᵢⱼ)lⱼ − Sᵢ,ⱼ₊₁lⱼ₊₁ = fᵢⱼ
  with Sᵢⱼ = αᵢⱼS_b,j, an M-matrix (its inverse is positive), by Thomas;
  vᵢⱼ = Sᵢⱼlᵢⱼ; each Tⱼ = Bⱼ/(Aⱼ + ln Σαᵢⱼxᵢⱼ), its liquid's bubble point;
  a total condenser's incipient vapour L₀·αx/Σαx. The equations: each energy
  balance without a duty, over F·10⁴ J/mol times max(1, the flows through
  its stage over F); each spec over its scale; each rate draw's rLⱼ − U,
  over F. A condenser's or reboiler's duty is its
  energy balance. Solved by `numeric.newton` on forward differences
  (steps of 1e-7 in the logs), to 1e-10.
- **The outer loop** fits the models again at the inner answer; it stops
  when the old models agree with the new fit there, each ln Kᵢⱼ and each
  phase's molar enthalpy over RT, to 1e-2 (30 fits at most). Its answer, x
  and u, is Naphtali–Sandholm's start.
- **The strategy** (`solve`): from D8's products' start, inside-out, then
  Naphtali–Sandholm from its answer; if either fails, Naphtali–Sandholm
  from the start, the reason kept; if that fails too, continuation in the
  stages (below). Where all of that fails for a column with a condenser
  and a reboiler, the same again from the linear-T start (its shorter
  columns from that start alone), the method naming it and the first
  start's failure kept as the fallback (D7 as amended in step 12): neither
  start's chain solves every column the other's does (step 12's sweep:
  7 one way, 58 the other), and the products' first keeps every answer it
  gave before. `method` forces Naphtali–Sandholm alone, or inside-out with
  no fallback; `start` and `second_start` choose the starts, for
  comparisons. A column with one end alone has no second start, and is taken from an easier
  specification instead, last of all (below).

### Continuation in the stages

[continuation.v](../columns/continuation.v) (D7 as amended in step 12). The
fixed stages are the top, the bottom and every stage a feed enters, a draw
leaves or a heater heats. The shorter column keeps them and halves each
run between two of them (⌊run/2⌋ stages, spread evenly), its feeds, draws
and heaters renumbered, a pressure drop turned into the bottom's pressure.
It's solved by `solve` itself, so it may be shorter again, down to its fixed
stages. Its answer is stretched back: each kept stage's variables to its
own stage, each stage the shorter lacks, in a run between fixed stages, a
copy of the run's interior stage whose liquid composition differs least
(Σ|Δxᵢ|) from the next stage's, where a long column is pinched; the border
unchanged. Naphtali–Sandholm then runs from it. A spec naming a stage
(stageK.T) can't move with it, so such a column isn't shortened.

### Continuation in a specification

A reboiled absorber's start knows nothing of what its liquid takes up on the way down. Asked for a
flow of bottoms, Newton wanders from it. Asked for a boil-up ratio, a duty or a purity, it
finds its way from the same start. So where nothing else solves a column with a reboiler or a
condenser alone, `from_an_easier_spec` ([continuation.v](../columns/continuation.v), M16's step
10) solves it with `boilup_ratio = 1`, or `reflux_ratio = 2`, in place of its one specification.
At that answer its own, l = r, is off by g = l − r. Naphtali–Sandholm then solves

    l − r = g·(1 − λ)

for λ from 0 to 1, each from the last one's answer. It tries the whole way first. A step that
takes over 15 iterations is halved, down to 1/64, and one that's met is followed by one twice as
long, 24 tried in all. The answer at λ = 1 is the specification's own, and passes the same check
as any other. A failure says how far it got: `from boilup_ratio = 1, its spec was met 62 % of
the way`. Seader, Henley and Roper's Example 10.8 is solved so, and so is any flow of
bottoms from 600 to 1000 lbmol/h there. Every column solved before this way was added has the
same answer to the bit.

### Trays that aren't perfect

A tray's Murphree efficiency η (M16's D12) is how far its vapour gets from the one that rises into
it towards the one in balance with its liquid:

    yᵢⱼ = ηⱼKᵢⱼxᵢⱼ + (1 − ηⱼ)yᵢ,ⱼ₊₁

K is at the tray's own two compositions, as Naphtali and Sandholm take it, which is what ChemSep
does too. The condenser and the reboiler are always at 100%. Into the bottom stage of a column with
no reboiler rises its feeds' own vapour, flashed at its pressure. An E row with η < 1 is

    Eᵢⱼ = ln(vᵢⱼ/Vⱼ) − ln(ηⱼKᵢⱼxᵢⱼ + (1 − ηⱼ)yᵢ,ⱼ₊₁)

whose derivatives reach the stage below as well, which is still block tridiagonal. A row at 100% is
the one it always was, to the bit. The compositions add up to 1 on every tray, so its liquid is at
its bubble point all the same, and the check works out each tray's η from scratch.

**Solving one.** Inside-out rests on every vapour being in balance with its liquid, which these
aren't. So the column is solved with perfect trays first, by everything above. Then
`from_perfect_trays` brings the efficiencies in by Newton, η(λ) = 1 − λ(1 − η), the whole way at once
where it can and in steps where it can't, halved and doubled as a specification's are. Trays of 5%
take 21 iterations where 70% ones take 3 to 6. What only real trays could meet, a distillate poorer
than perfect ones can make say, is left to Newton from the column's own start.

### Block-tridiagonal LU

`numeric.BlockLU` ([block_tridiagonal.v](../numeric/block_tridiagonal.v)),
D6: the matrix form of Thomas's algorithm, D₀ = B₀, Dⱼ = Bⱼ − AⱼWⱼ₋₁,
Wⱼ = Dⱼ⁻¹Cⱼ, each Dⱼ by LU with partial pivoting within it; forward,
yⱼ = Dⱼ⁻¹(bⱼ − Aⱼyⱼ₋₁), back, xⱼ = yⱼ − Wⱼxⱼ₊₁. Blocks may differ in
size. A pivot no larger than sⱼ·ε·max|Dⱼ| is a `BlockSingularError` naming
the block; `growth` is max|U| over the matrix's largest entry. Its storage
is made once, and a factor or solve after allocates nothing.

### The check

D9's check ([check.v](../columns/check.v)), on every answer, from scratch:
the model called afresh, the balances worked out by their own code, not the
residual's.

- Each stage's component balances over the flows through it, and the
  column's (feeds less every product) over its feeds, to 1e-10.
- Each stage's energy balance, with the answer's duties on the condenser
  and reboiler, over Σ|H| of the streams through it, to 1e-10.
- Each stage's ln fᵢⱽ − ln fᵢᴸ, to 1e-10 times max(1, (4.94e-324/m)/ε),
  m the smaller of the two flows (a denormal flow's log is rounded to its
  last bit).
- Each spec by its tree from the answer (not the tape), over
  max(its scale, |rhs|), to 1e-10.
- Each variable positive and finite, each border unknown finite, each
  ratio positive.
- Each stage's vapour and liquid distinct: one composition (to 1e-8) and
  one molar volume (to 1e-8 of it) is one phase twice, a trivial solution.
- Each stage's liquid stable by `flash.stability`: one that would split is
  refused, three-phase stages being later.

A refusal is a `CheckError` naming the stage (0 for the column) and why.

### In a flowsheet

A column is a unit (D14, [unit.v](../columns/unit.v)): its inlets are its
feeds, each on its stage, a feed's H its stream's F·h at its own P; its
outlets are its products, each the state of its stage's phase at that
phase's composition, one mole (a total condenser's distillate at its
subcooled T); its energy streams are its condenser's and reboiler's duties
and each heater's. Its maker lays the column out with stand-in feeds, so
that a stage out of range, a draw on the condenser, or a spec that doesn't
count, bind or match in units is refused at its table, before a fluid or
a feed exists. A spec whose right side is a number with its unit is a
reading, `unit.NAME.specs[k]`, which a study or a flowsheet's spec varies
by rewriting that side. A shortcut column (D4) is a unit too: one feed,
its distillate at its bubble point (its dew point from a partial
condenser) and its bottoms at theirs, by Fenske's distribution at the
design's stages, and the two duties.

### The extractor

An extractor's stage (M16's D14, [extractor.v](../columns/extractor.v)) is a column's with a
second liquid where the vapour was. The feed enters stage 1 and falls as the raffinate r, the
solvent enters stage N and rises as the extract e, and with no condenser, reboiler or draws the
rows above become

    Mᵢⱼ = rᵢⱼ + eᵢⱼ − rᵢ,ⱼ₋₁ − eᵢ,ⱼ₊₁ − fᵢⱼ
    Eᵢⱼ = ln φᵢ(eⱼ) + ln(eᵢⱼ/Eⱼ) − ln φᵢ(rⱼ) − ln(rᵢⱼ/Rⱼ), both φ a liquid's

and Hⱼ the same balance on two liquids' enthalpies, or Tⱼ/T − 1 where every stage is held at T.
What holds it there is the heat Σh out − Σh in, stage by stage. So the Jacobian, its solution, the
check from scratch and the derivatives are a column's (`Config.up`, `Config.held`).

**The extract is the liquid more like the solvent,** never the lighter or the denser. A liquid's
mole fractions x have Σ(sᵢ − fᵢ)xᵢ, s the solvent's and f the feed's, and of the two the extract's
is the greater. An answer with any stage the other way round is refused.

**When there's an answer.** One stage's is the two liquids that the feed and solvent make, all
mixed at T or with no heat added. Where they make one liquid, no number of stages has an answer
either. Take an answer, and change its solvent until the last stage's raffinate has just gone. The balance
over the whole then leaves e₁ equal to everything fed, in amount, composition and heat. e₁ is in
balance with stage 1's raffinate, so everything fed lies at the edge of the two liquids' region, and
together they'd have one liquid left as well. The same goes for the first stage's extract. So the
flash of everything is asked first, and what it refuses names the stage that would be left with
one liquid: the last where the solvent dissolves the feed, and the first where the feed dissolves the
solvent.

Two liquids together aren't enough for more than one stage, though. The first stage gathers what's
taken out, and with too little solvent its two liquids grow alike until they're one, at a plait
point, while the whole still has two. The answer passes through that point: with less solvent the
same equations hold with stage 1's liquids the wrong way round. So it ends there, and what's
refused names the stage and how much solvent that is.

**Solving it.** Every stage starts as those two liquids. Newton's step then holds each flow to a
factor of five of itself, with no line search, since the rows of liquids this far from ideal grow on the
way: with a column's line search one case took 48 steps where this takes 12. It may take 30 steps
and five more a stage: a strong solvent leaves the last stage a part in 1e50 of what it takes out.

Close to the edge that isn't enough. The stages are then solved with 2, 4, 8 or 16 times their
solvent, the first of these that Newton can do, and followed back in steps of the solvent's
logarithm, each from the line through the logarithms of the last two answers. The first step is the
whole way, one that Newton can't do in eight iterations is halved, and a hundred is the most. (Doubling a step after an
easy one, and holding the line's guess to a factor of five, took a quarter more iterations on the
cases below.) An answer with a stage whose liquids are alike
(what's between them under 1e-4 of what's between the solvent and the feed) counts as failing: it's
the trivial one, which Newton finds easily here. That's done at the T everything comes to together,
and the heat balance comes last. Where the steps shrink to 1e-4 with a stage's liquids within 1% of
alike, that stage is where they'd mix.

Of 175 seeded cases next to the edge of two liquids, on three systems and up to 19 stages, 137 are
solved from the first start, 17 are led to their answer in up to 23 steps, and 21 are refused for a
stage that would mix. Each of the 21 has an answer with 1% more solvent than it names, and none with
1% less.

**The check** is a column's, and a stage is also refused where its two liquids are one (every mole
fraction within 1e-6), where it isn't at the T it's held at, and where either liquid would boil or
split again.

What the solvent takes is the extract's share of each component that comes mostly with the feed, and
what is lost of it the raffinate's share of each that comes mostly with the solvent. On a recycle's first
passes, while there's no solvent or too little of it, the feed and the solvent leave as they came, and
an answer never has that in it (`flowsheet/stand.v`).

## The units' derivatives (M13)

Newton on a recycle, a specification, a sensitivity and an optimum's gradient
all ask the same thing of a unit: how its outlets move when its inlets or its own
numbers do. `flowsheet.Differentiable` answers it exactly, beside `calculate`.

**What moves** is m columns: a tear's flows, an input a study varies. Each stream
carries how it moves with every column, its `Tangent`: each flow, P and the total
enthalpy F·h. A unit turns its inlets' tangents and its own inputs' into its
outlets' and its energy streams', which is the chain rule taken forwards, one unit
at a time. By F·h mixing and splitting are linear, and an empty stream has a
tangent too. Nothing is solved again: a unit is differentiated at the answer it
has.

**Edges** (D7). A derivative follows the phases a stream has. Where one is just
appearing the derivative is one side's, and the unit says so in its `notes`, if
it's asked (`Moving.edges`): the test can cost a stability analysis, which a
Newton step doesn't need. Two inlets tied for a mixer's lowest pressure are an
edge of the same kind.

### A flash's

One square system serves every flash (`flash/derivs.v`), by the implicit function
theorem. Its unknowns are each phase's amounts nᵢₖ, T and ln P. Its rows:

    ln fᵢₖ − ln fᵢ₁ = 0           for each later phase k and component i
    Σₖ nᵢₖ = nᵢ                   for each component
    two of T, P, H, S, V, U, β    what the flash was given

At the answer they hold, so for A its matrix and b the moves of what it was given,
A·∂(n, T, ln P) = b. One factorisation serves every column. Then each phase's

    ∂H = Cp·∂T + (V − T·∂V/∂T)·∂P + Σ h̄ᵢ·∂nᵢ
    ∂S = Cp/T·∂T − ∂V/∂T·∂P + Σ s̄ᵢ·∂nᵢ
    ∂V = ∂V/∂T·∂T + ∂V/∂P·∂P + Σ v̄ᵢ·∂nᵢ

with h̄ᵢ = h°ᵢ − RT²·∂ln φᵢ/∂T and v̄ᵢ = RT(∂ln φᵢ/∂P + 1/P). Four cases aren't
that:

- **A component that isn't there** has ln fᵢ = −∞. Its row is instead how a first
  trace is shared, nᵢₖ·φᵢₖ/nₖ equal in every phase. Its entropy's slope is
  infinite, so an S held refuses it.
- **A bubble or a dew point** held (β = 0 or 1) has a phase of no moles. The system
  is solved for a mole of it whose fractions move, outside the balances.
- **A pure compound boiling** on a model with its own saturation line (IF97) has
  that line's slope for its row, in place of equal fugacities.
- **A γ–φ liquid without Poynting's term** has a volume its ln φ doesn't feel, so
  its H and S don't move with P (`thermo.OwnVolumes`).

The rows are for a mole of feed, each over its largest entry, so a small stream's
are no worse conditioned than a large one's.

### Each unit's

| Unit | Its outlets' derivatives |
|---|---|
| Mixer | the inlets' added, at the outlet's P or the lowest inlet's |
| Splitter | ∂(f·n) = f·∂n + n·∂f, each fraction taken over their sum |
| Valve | the inlet's flows and enthalpy, at the outlet's P |
| Heater | ∂H plus the duty's; or the outlet's flash, T or β held, and the duty from it |
| Pump | ∂(H₁ + V₁·ΔP/η) |
| Compressor, expander | ∂(H₁ + s·(H₂ₛ − H₁)), s = 1/η or η |
| Drum, decanter | the flash's, phase by phase |
| Component separator | each outlet's flash at the given T and P |

The isentropic enthalpy needs no flash's derivatives. dH = T·dS + V·dP + Σ μᵢ·dnᵢ
holds whatever the phases, so with S and n the same at both ends

    ∂H₂ₛ = V₂·∂P₂ + Σ μᵢ₂·∂nᵢ + (T₂/T₁)·(∂H₁ − V₁·∂P₁ − Σ μᵢ₁·∂nᵢ).

RT·ln zᵢ is in both μᵢ and cancels, so μᵢ is taken without it,
gᵢ = h°ᵢ − T·s°ᵢ + RT·ln(P/(p°·Σₖ βₖ/φᵢₖ)), and a component that isn't there has
one. H at a given S, P and n has the same slopes on both sides of a phase's edge,
so a machine has none to note.

**An empty inlet.** What a unit does to it is in proportion to its flow, so its
derivative by a flow that begins is what the unit makes of a stream of that
composition. A column that would fill one flow and drain another is refused.

### The heat exchanger's

Its outlets are its inlets with Q moved, so only ∂Q is to find. A duty gives it, and
an outlet's T gives it by that outlet's enthalpy. An approach or a UA is held by an
equation in Q and the inlets, g(Q, x) = g*, so ∂Q = (∂g* − ∂g/∂x·∂x)/(∂g/∂Q), over
the same points of the two curves that Q was found on. A step of the duty stays at
its fraction; a side's bubble or dew point moves along the duty with that side's
enthalpy there. Each point's two temperatures move by a PH flash's derivatives.

For UA = Σ ΔQ/M, M the log mean of the ends' differences a and b, L = ln(a/b):

    ∂M/∂a = (1 − M/a)/L = Σ (−L)ⁿ/(n + 2)!,     ∂M/∂b the same in −L,

by the series where |L| ≤ ½, since the closed form loses its digits there.

### A column's, and the shortcut's

At a column's answer every row of the bordered MESH system (F, G) is 0 and stays 0,
so with J the Jacobian Naphtali–Sandholm solves with,

    J·(∂x, ∂u) = −∂(F, G),

∂(F, G) the rows' own derivative by a feed, a pressure, a draw, a heater, a
subcooling or a spec's number. One factorisation, by the same block LU and Schur
complement, serves every column of it. An estimate's derivative is 0: it only starts
the solver. A component in no feed has no variables in the column, so where a
recycle asks after one, the column is laid out with a trace of it, 10⁻⁶⁰ of a
stage's flow, by v/l = K·V/L. That changes no other entry's bits.

A Newton step's unknowns are each a change over the flow itself (above). Where a component's feed
moves and there's little of it, under a thousandth of everything fed, its unknowns are scaled up by
everything fed over its own feed. Otherwise a trace's are 10⁶⁰, and what it does to the others is 10⁻⁶⁰
of their rows. Its own E row has ∂ln K by the others in it, of the size of 1 where the liquid is far
from ideal, so the elimination can take that row for a pivot, and the trace's part of the rest is lost
in rounding. v0.13.0 had it so, and said 7·10⁴³ for how a column of methanol and water answers to its
first propanol, −1.18 mol/mol.

An extractor's derivatives are a column's, on its own rows, and by the T it's held at too.

The shortcut's are its own equations', in order: the distillate's flows by the
Fenske split, whose α's move with both products' bubble and dew points; θ and the
distributing components by Underwood's two; R by its factor; and the duties. A
component absent from its feed has no θ of its own yet, so there it's differenced.

### The reactors'

Each says how the flows it makes move with its inlet's, with P and with T. Its
thermal mode does the rest: T given, or

    ∂T = (∂H₀ + ∂q − H_P·∂P − Σ h̄ᵢ·∂nᵢ)/(Cp + Σ h̄ᵢ·∂nᵢ/∂T),

and an adiabatic reactor's enthalpy is its inlet's exactly.

- **Conversion:** each step in turn, linear in the flows, X(T)'s slope by
  `Expr.jet`.
- **Gibbs and equilibrium:** the answer's own conditions, linear in xⱼ = ∂nⱼ/nⱼ and
  the potentials πₖ, so that a species at 10⁻³⁰ mol is as well conditioned as any:

      xⱼ + Σₗ (n·∂ln φⱼ/∂nₗ − 1)(nₗ/n)·xₗ − Σₖ cₖⱼ·∂πₖ
          = h̄ⱼ/(RT²)·∂T − (∂ln φⱼ/∂P + 1/P)·∂P,       Σⱼ cₖⱼnⱼxⱼ = Σⱼ cₖⱼ·∂n₀ⱼ.

  An element the feed has none of appears in species whose split isn't linear at
  first, so there the reactor is differenced.
- **CSTR:** in how far each reaction has gone, ξ, which keeps the elements to the
  bit: ∂n = ∂n₀ + νᵀ·∂ξ and (I − V·r_n·νᵀ)·∂ξ = V·(r_n·∂n₀ + r_T·∂T + r_P·∂P) + r·∂V.
- **PFR:** the same along the tube,

      d∂ξ/dV = r_n·∂n + r_T·∂T + r_P·∂P,

  with ∂P's own equation where Ergun's drop is on. It's linear, so Radau IIA's
  three stages solve each step of the profile at once, at order 5, whatever the
  stiffness. Between two steps' ends the state is the cubic through both and their
  slopes. T is no variable of its own: the enthalpy at V is the inlet's plus the
  heat so far, whatever has reacted, so ∂T follows as above and no second
  derivative of the model is needed.

The rates' slopes here are whole. The ones a PFR's or a CSTR's own solver uses hold φ
and Z still (M9's D5), which serves an iteration and would leave a derivative up to
9·10⁻⁵ off in a gas at 1 atm, further in a denser one. A rate on fugacities moves by r_ln φᵢ·∂ln φᵢ, and one on
concentrations by −Σ r_ln cᵢ·∂ln Z, with ∂ln Z from the phase's volume.

### A unit differenced alone

A Python unit has no derivatives of its own, and some units have none at one answer
(`NotExact`). Only that unit is calculated again, on its inlets as they were or a
step away, by M8's differences ("Sensitivities", above), so its noise is its own and
not a recycle's. The step is 10⁻⁴ of the inlet's own size: the whole stream's flow, P
and F·RT. Each derivative keeps its error's estimate, which adds what the unit's own
tolerance may hide, 3·10⁻¹⁰·F/h, and `differenced` names what came so. Where a step
to one side changes the outlets' phases, or can't be calculated, the difference keeps
to the other,

    D₁ = 2·D(h/2) − D(h),   D₂ = 2·D(h/4) − D(h/2),   f′ ≈ D₂,   e = 4/3·|D₁ − D₂| + noise,

and says which. An inlet of one phase stays that phase, since a drum's liquid is
at its bubble point and one side of any step would boil it.

`Loaded.unit_tangents` puts the two together for a unit of a file: each input it's
given by the unit where the unit takes it exactly (`exact_inputs`), and by differences
of that unit otherwise. A run through time takes two solves a difference and no estimate
(`Moving.once`).

## Solving everything at once (M13)

The sketch that stood here had one sparse system in every stream's variables, with
each unit's residuals beside its `calculate`. M13 doesn't need it (its D2). Newton
works on the tears and the specifications alone, the units still calculated in order,
so the system is 3 to 8 unknowns for a tear and one for a spec, dense, and the phases
stay the flash's business.

**The equations.** With x the block's tears, each one's flows, P and molar H, v its
specs' values, and g(x, v) what the tears come back as after one pass,

    f = [ (g(x, v) − x)/s ;  r(x, v) ],     J = ∂f/∂(x, v),     J·δ = f,     (x, v) ← (x, v) − δ,

s the flow entering the block, the tear's P and RT, and r each spec's residual
("Specs", above). v's unknowns are over the range the spec allows, and v is held in it.
J comes from the units' derivatives by the chain rule (`carry.v`): each tear's
variables and each spec's input are a column of their own, seeded where they enter and
taken through the units in the pass's order. A spec's row is its equation's gradient,
from its tape, times how each variable it names moves. A stream entering a unit of
another model is flashed again at its T and P, so what crosses is those two's tangents.

**A step** is halved, ten times at most, while a unit refuses it or it leaves the largest
|f| over twice what it was. Twice, because a step round a phase's edge can raise the
residual once before the next lowers it. Six steps that don't halve the least so far end
it. A cold start takes one pass first, since an empty tear's derivatives say nothing of
the loop.

**The tears' states.** A PH flash meets the enthalpy it's asked for to 10⁻¹⁰ of RT, off the
same way each time. Newton is right to far more than that, and would close on the
difference and stay there, so each tear's T is put right by the error over its Cp.

**A recycle that dries up** has no flow to say what its state is, so its tear takes the one
it last came back in, and the step after closes it.

**When it fails** (D10), the block is solved from the start as it is by default, and
`solved_by` in the report says what finished it. By default Wegstein hands a loop it's too
slow for to Newton, from where it stopped, and if Newton fails too, Broyden goes on from
there with the passes left.

**A recycle's own pressure** (`raise.v`). A mixer's outlet is at the lowest of its inlets'
pressures. Where a recycle comes back at the pressure it left at, P ← min(P_feed, P) closes
at any P up to P_feed: there's a line of answers, and the one meant is the highest, the
feed's. A solve that begins with an empty recycle ends there, since an empty inlet sets no
pressure. One that begins with a stream in it, from a neighbour's answer, a spec's last
try or an inner loop's guess, can stay below. So a pass that leaves a mixer
led by a stream the block makes, below another of its inlets, is probed: the tears are
raised by 10⁻⁶ of their pressure and the block calculated once more. If they come back
raised by as much, nothing in the loop sets its pressure, and they're raised until another
inlet of a mixer they lead is level with them. If they come back as they were, a valve or
a pump's outlet sets it, and it's left. Newton sees the same thing as a singular J. The
probe costs a pass, taken only where a recycle does come back lowest.

**The whole flowsheet's balance** has what the tears left open (M4's D8), and the energy
each unit was found to be off by, each within its own 10⁻¹⁰. A loop purging a
thousandth carries a thousand times its feed, so its units' errors are far more than the
feed's rounding. The moles have no such allowance: a unit keeps those to rounding.

### Sensitivities from the same system

At a solution f(x, v; p) = 0 stays so as an input p moves, whatever solved it, so

    d(x, v)/dp = −J⁻¹·∂f/∂p,        dy/dp = ∂y/∂p + ∂y/∂(x, v)·d(x, v)/dp,

y anything an expression reads. `Loaded.slopes` takes the inputs' columns and the block's
through its units together, solves for the block's by one factored J, and keeps the inputs'
alone for the next block. Nothing is solved again, and the answer is as close as the
solution is: 10⁻¹² for a unit in one pass, and the tolerance for a recycle.

**From differences.** Where a unit was differenced alone, each of its derivatives has an
error's estimate e. What that does to y is found exactly: the unit's outcome is
disturbed, a column for each place in it, and carried through every block as an input is,

    e_y = Σ_d |∂y/∂d|·( e_d,p + Σ_q e_d,q·|dx_q/dp| ).

**At an edge** (D7), a unit's note says its derivative is one side's, and it's given with
the derivatives of all that comes after that unit, by every input that moves it, a
derivative of 0 included.

**Two inlets at one pressure** are an edge of their own: raise one and the mixer stays at the
other, lower it and the mixer follows. A recycle back at its feed's pressure is always at
one, and there the two move together, so the derivative is the same on both sides. The
one that sets the pressure is taken as the one that answers least to the tears, the
feed. Where an input moves one and not the other, as one of two feeds' P does, there's no
one answer, and two such mixers one after another could each choose a side the other
doesn't. Those are left to the differences, taken from above.

### A Python unit's own derivatives

A class may have a `jacobian` beside its `calculate` (D15): J, how what `calculate` gave
moves with what it was given, each inlet's flows, T, P and molar H and each parameter
moving alone. The class needn't know how those move together in the flowsheet. reflux
does, so for a column j of what moves,

    d(out)/dj = Σ_k ( Σᵢ J_{Fᵢₖ}·dFᵢₖ/dj + J_{Tₖ}·dTₖ/dj + J_{Pₖ}·dPₖ/dj + J_{hₖ}·dhₖ/dj ) + Σ_p J_p·dp/dj,

dTₖ from the inlet's flash (above, "A flash's"), dhₖ = (d(F·h) − h·dF)/F. An outlet given at
T and P has its enthalpy from its own flash's derivatives, one given at P and h has
d(F·h) = F·dh + h·dF, and a duty `calculate` left to the balance is Σ_out d(F·h) − Σ_in d(F·h).

**It's checked once for each unit in a load,** against the differences of "A unit
differenced alone", by each inlet's flows, P and F·h and by each parameter but one at 0,
which has no size to step by. An entry r of the outlets by column c, whose size is s_c (the
whole's flow, the inlet's P, F·R·T, the parameter's own value), has to have

    |J_rc − Δ_rc|·s_c ≤ 10⁻³·max_c |Δ_rc|·s_c + 10·e_rc·s_c,

e the difference's own error, and the furthest off is named: of the flows first, then of the
pressures, the enthalpies and the duty, since a mistake in one shows in those after it. An
outlet's pressure that nothing moves has differences of 0 with no error of their own, so its
max is at least 10⁻⁶·P. A derivative worked out roughly passes, then, and one with a term
missing doesn't. At a phase's edge, or where `calculate` can't be stepped, there's nothing
to hold it to, and it's checked at the next answer.

A wrong one is the unit's failure under Newton's method, which nothing else would put
right. A study has its answer already, so it differences the unit, as it would without a
`jacobian`, and says so in the derivative's note.

## Runs through time (M13)

A `[dynamic.NAME]` is an initial value problem, y' = f(t, y), y what the vessels hold
and where the controllers stand. RODAS4 integrates it (above, "Integrators"), on an
exact Jacobian, with no algebraic equations left in the system: a vessel's T, P and
phases are found from what it holds at every evaluation.

### What a vessel is

A drum or a full reactor holds an amount of each component, nᵢ, and, unless it's kept at
a T, an energy E (D17). Its volume V is fixed. The two that are held besides n are

    U and V        a vessel with a duty, its pressure free
    T and V        kept at a T, its pressure free
    H and P        with a duty, at a pressure: a tank, a drum or a reactor held at its P
    T and P        both kept

and its state is the flash at them, from the state an instant before
(`FlashResult.holding`): Newton on each phase's own amounts, T and ln P, on the rows
that differentiate a flash's answer (above, "A flash's"). T and P alone wouldn't do as
unknowns: a pure compound boiling, or a mixture in one more phase than its compounds,
has many contents at one T and P. Every answer's phases are held to the tangent plane.

Where one phase was, or is all that's left, and Newton fails from it, it starts again
from a vapour and a liquid with about half of everything each. Component i has
cKᵢ/(1 + cKᵢ) of itself in the vapour, Kᵢ Wilson's at the state before and c the one
value that gives the vapour half the moles, by bisection on ln c. As K goes as 1/P, that
split is in balance at P/c, so it starts there unless P is held (M16). Two halves of
one composition, as it began from until then, are one phase twice where the model has
one volume for it: a singular matrix, and an answer that hung on its rounding.

    dnᵢ/dt = Σ_in Fᵢ − Σ_out Fᵢ + V·Σⱼ νᵢⱼrⱼ
    dU/dt  = Σ_in F·h − Σ_out F·h + Q                 with V held
    dH/dt  = Σ_in F·h − Σ_out F·h + Q + V·dP/dt       with P held, V what it holds

The energy carried is E − Σ nᵢ·hᵢ°, hᵢ° each component's own enthalpy in the first
vessel at its start, so that what's integrated isn't mostly heats of formation; and each
state is over its own size at the start (an amount over all the vessel holds, an energy
over that times R·T), so that one tolerance suits them all.

**Its level** is of a cylinder, upright or lying, of diameter D and length r·D,
V = π·r·D³/4. Upright, the liquid's share of the volume is h/D/r. Lying, with
φ = 2·arccos(1 − 2h/D),

    share = (φ − sin φ)/2π,

solved for h by Newton within a bracket, and d(level)/d(share) = π/(8·√(l(1 − l))) at
the level l = h/D.

**Running out.** An outlet draws its own phase: a drum's vapour, its liquid. Over the
last 10⁻⁴ of the vessel's volume that phase's flow is multiplied by u²(3 − 2u),
u = share/10⁻⁴, so it stops smoothly at nothing, and the run says when.

### What sets a flow

What leaves a vessel follows from what it holds, so every feed and every vessel's outlet
begins a path, and one thing on it sets its flow (D20): the feed itself, unless a valve
does; a flow the outlet is given; a valve with an opening; or the vessel, held at its P
(or, full, at its volume). What lies along a path is calculated in turn, each unit from
what enters it, as in a steady solve. Units with no vessel hold nothing (D19).

**A valve** follows IEC 60534-2-1 (2011), in kg/s, K = Kv·φ(x)/10 with Kv in m³/s of
water at 1 bar, ρ₁ and P₁ its inlet's:

    a gas      w = K·Y·√(x·P₁·ρ₁),   x = min((P₁ − P₂)/P₁, F_γ·x_T),
               Y = 1 − x/(3·F_γ·x_T),   F_γ = γ/1.4
    a liquid   w = K·√(ρ₁·ΔP),       ΔP = min(P₁ − P₂, F_L²·(P₁ − F_F·P_v)),
               F_F = 0.96 − 0.28·√(P_v/P_c)

γ is the ideal gas's at T₁. P_v is the liquid's bubble pressure at T₁ (P₁ itself for a
liquid with its own vapour), and P_c Σxᵢ·Pcᵢ. At its most a valve is choked and P₂ no longer
matters. A gas and a liquid together pass as each would alone, 1/w = Σ f_k/w_k with f the
mass fractions, an approximation the standard doesn't give. An outlet's liquid has its
own weight over it, P₁ + ρgh. √ΔP, whose slope has no limit at 0, is ΔP/(ΔP² + 1)^¼ in
Pa: 10⁻⁹ of it at 0.2 bar. Nothing flows back.

φ is the opening for a linear valve, and (50^x − 1)/49 for an equal-percentage one,
which shuts at 0 where 50^(x−1) wouldn't. A valve without a Kv takes the one that passes the
steady flow at the steady state.

**What's on the way to a valve** changes what reaches it, so the path's flow w is where the valve
passes what's sent, passed(w) = w. Newton finds it where every unit on the way has derivatives. A
pipe or a Python unit has none but by differences, several solves of it for each thing that moves. So
there w is found by secants on what's passed alone, to 10⁻¹⁰, the first slope being the last one
found. Then, only where the integrator wants the Jacobian, the units are differenced once, with
their flow one of the things that move, and dw = ∂passed/(1 − ∂passed/∂w). Such differences are two
solves each, v ± h, with no estimate of their error: a run's steps are judged by their own (M16's
step 12).

**A vessel held at its pressure** lets out what keeps it there. Of the path's flow w,
dP/dt is linear, so

    w = (dP/dt with nothing let out + (P − P_set)/10 s) / (what a mole a second takes off dP/dt),

at least 0; the second term brings back what the integrator's own error leaves. A full
reactor's volume is held so by its outlet.

### Controllers

The ISA standard's PID, with its reading y and its output u each over its own range:

    u = u₀ ± K·(e + (1/Tᵢ)·∫e dt − T_d·dy_f/dt),   e = r − y,
    dy_f/dt = 10·(y − y_f)/T_d.

It's + for `reverse`, − for `direct`. u₀ is the file's value, and the integral starts at −e, so
a run starts with no jump whatever the error is. At an end of what it may move, the
integral is drawn back by the part cut off, over Tᵢ, so it doesn't wind up. A reading of
what a vessel holds is heard at once. Any other, which may depend on the flows the
controller itself sets, is heard through a lag, dy/dt = (reading − y)/(1 s).

### Steps, changes and balances

A run is integrated in stretches, each ending where something changes, starts to, or
stops, so no step crosses a corner. What's kept at the times asked for is each step's
Hermite cubic, its flash made again there, so asking for more times changes no step. A
time at which something changes at once is kept twice, just before and just after: a valve
shut there passes its flow in the first and nothing in the second.

What each component and the energy brought in, took out and gained of heat are
integrated beside the states, by the same steps. At the end, held − held at the start
must be what came less what went, to max(10⁻⁹, 100·tol) of all that was held or passed,
of each component, or of each element where something reacts. A run that doesn't close is
an error. RODAS4 preserves a linear balance, so what's checked is that no flow left one
vessel without reaching the next.

A run that can't go on, a tank overflowing or its liquid boiling, a stirred reactor's
contents splitting, keeps what it had and says when and why.

### What it's held to

- **A tank draining** through a valve by its own weight, √h = √h₀ − K√g·t/(2A), to
  6·10⁻⁷, √ΔP's softening; one lying down, by its volume, to 2·10⁻⁸.
- **A vessel filled** with an ideal gas of constant heat capacity, with no heat:
  T = (n₀T₀ + γ·n_in·T_in)/n, to 8·10⁻⁸.
- **A stirred reactor starting up** at one T, first order:
  C = C∞ + (C₀ − C∞)·e^−(1/τ + k)t, to 7·10⁻⁷, the gas's departure from ideal.
- **A PID on a tank's level**, linear: its answer by the matrix exponential, to 3·10⁻⁹.
- **Four examples** of Gonçalves, Castier and Araújo (*Braz. J. Chem. Eng.* 24, 277,
  2007), a vessel filled, cooled, drained and heated, through its phases coming and going.
- **The steady solver**: a run from its answer doesn't move, and one that settles ends
  at the answer for what the file became.
- **DWSIM 9**, whose differences `dynamics/dwsim_test.v` takes one at a time.

## Equations of state beyond the cubics (M12)

The `eos` module holds M12's models: Lee–Kesler–Plöcker, Wertheim's
association, CPA and PC-SAFT. Nothing imports it until bundle E (M12's D2).
`thermo.Model` and `thermo.PhaseModel` are unchanged (D3): CPA and PC-SAFT
are `Model`s, LKP is a `PhaseModel`.

### Lee–Kesler–Plöcker

Lee and Kesler's two fluids (AIChE J. 21, 510, 1975) are modified
Benedict–Webb–Rubin equations in Tr = T/Tc and the reduced ideal volume
Vr = Pc·v/(R·Tc) (`bwr.v`):

    Z  = 1 + B/Vr + C/Vr² + D/Vr⁵ + c₄/(Tr³Vr²)·(β + γ/Vr²)·exp(−γ/Vr²),
    αʳ = B/Vr + C/(2Vr²) + D/(5Vr⁵) + c₄/(2γTr³)·[β + 1 − (β + 1 + γ/Vr²)·exp(−γ/Vr²)],

with B = b₁ − b₂/Tr − b₃/Tr² − b₄/Tr³, C = c₁ − c₂/Tr + c₃/Tr³ and
D = d₁ + d₂/Tr, Table 1's constants (the simple fluid's d₁ is 0.155488e-4,
which Plöcker et al.'s Table A-I misprints). At a root, with Pr fixed,

    g = αʳ + Z − 1 − ln Z,    g_p = (Z − 1)/Pr,    g_t = α_t − (Z − 1)/Tr,

g being Gʳ/RT. The model is Lee and Kesler's own form (D5): each fluid
takes its own root at the mixture's (Tr, Pr), and

    Gʳ/RT = n·[g⁽⁰⁾ + (ω_m/ω_r)·(g⁽ʳ⁾ − g⁽⁰⁾)],    ω_r = 0.3978,

so Z, Hʳ = −RTc·Tr²·g_t and Sʳ = −R(Tr·g_t + g) are the paper's
interpolated ones, and ln φᵢ = ∂(n·g)/∂nᵢ at T and P, through the
pseudo-critical point's derivatives. Plöcker, Knapp and Prausnitz's rules
(1978):

    v_c,i  = (0.2905 − 0.085ωᵢ)·R·Tc,i/Pc,i,
    v_c,ij = (v_c,i^⅓ + v_c,j^⅓)³/8,       T_c,ij = kᵢⱼ·√(Tc,i·Tc,j),
    v_c,m  = ΣΣ xᵢxⱼ·v_c,ij,               T_c,m = ΣΣ xᵢxⱼ·v_c,ij^¼·T_c,ij / v_c,m^¼,
    ω_m    = Σ xᵢωᵢ,                        P_c,m = (0.2905 − 0.085ω_m)·R·T_c,m/v_c,m.

The liquid takes both fluids' liquid roots, the vapour both vapour roots,
and the stable phase the lower Gʳ of the two. Where one fluid hasn't the
branch asked for, both take the other branch's, never one of each: ω_m/ω_r
above 1 extrapolates a liquid's Z and a vapour's below zero (D5 as amended
in step 5). Each fluid's own root is taken only where no branch holds
both, and a Z that isn't positive is refused. Each root is found by a walk
on its own branch, the liquid's from Vr's lower bound (its step kept within
half the way back to it, or it can leap the spinodal near Tc) and the
vapour's from the ideal gas, each refused where its branch has no root. It
has no F(T, V), so TV and UV refuse it, as they do IF97; below 0.3 Tc,m it
has no state (Lee and Kesler's tables start there).

### One gradient, swept (M16)

CPA and PC-SAFT are written in two pieces each (M16's D3). M12 evaluated F whole, on
hyper-duals, at every volume, though all but V stood still.

- **What depends on T and n alone is computed once** (`CpaMix`, `SaftMix`): CPA's A, B and
  strengths Kᵢⱼ; PC-SAFT's diameters, the sums Σnᵢmᵢdᵢᵏ, m²εᵏσ³'s and Kᵢⱼ. A volume
  function holds them, and gives F with its two slopes in u = 1/V by the chain rule in one
  variable: every ζₖ, and CPA's B/V, is proportional to u, so that

      F_V = −u²·F_u,    F_VV = u³·(2F_u + u·F_uu).

- **∂F/∂T and ∂F/∂nᵢ are by hand** (`cpa_gradient`, `saft_gradient`), through what F is made
  of. PC-SAFT's goes by its slopes gₖ = ∂F/∂ζₖ and gₘ = ∂F/∂m̄, with c = (π/6)·N_A·10⁻³⁰/V:

      ∂F/∂nᵢ = c·mᵢ·(g₀ + dᵢg₁ + dᵢ²g₂ + dᵢ³g₃) + gₘ(mᵢ − m̄)/N + 2(F_W₁·y₁ᵢ + F_W₂·y₂ᵢ) − (mᵢ − 1)·ln gᵢᵢ + Σ_g∈i mᵍ·ln Xᵍ,
      ∂F/∂T  = Σᵢ nᵢmᵢc·dᵢ′·(g₁ + 2dᵢg₂ + 3dᵢ²g₃) + F_W₁·W₁′ + F_W₂·W₂′ + (what dᵢ′ and Kᵢⱼ′ do to gᵢⱼ·Kᵢⱼ),

  W₁ and W₂ being ΣΣnᵢnⱼmᵢmⱼ(εᵢⱼ/kT)ᵏσᵢⱼ³ for k = 1 and 2, and yₖᵢ = ½·∂Wₖ/∂nᵢ. CPA's goes
  by its slopes in N, B and α = A/(RT).
- **The second derivatives are that gradient's own** (`gradient.v`). It's written once,
  generic over a number and a `numeric.Jet`, and a sweep of it along V, T and each nᵢ gives
  them all: nc + 2 sweeps, where hyper-duals took (nc + 2)(nc + 3)/2 evaluations of F.

The hyper-duals (`hd.v`; Fike and Alonso, AIAA 2011-886),

    a = re + e1·ε₁ + e2·ε₂ + e12·ε₁ε₂,    ε₁² = ε₂² = 0,

give f(x + h₁ε₁ + h₂ε₂) = f + h₁f′ε₁ + h₂f′ε₂ + h₁h₂f″ε₁ε₂ exactly. M12's form of both
models on them stays in `hyper.v`, where nothing is differentiated by hand, as the tests'
second opinion on every derivative.

### Association

Wertheim's first-order term (D4) in Michelsen and Hendriks' form (Fluid
Phase Equilib. 180, 165, 2001), shared by CPA and PC-SAFT
(`association.v`). A component has nᴬ donors, nᴮ acceptors (which bond only
with each other) and nᶜ sites that bond with each other (1A); a group g is
one kind on one component, with mᵍ sites and a fraction Xᵍ not bonded. With
the strengths Δᵢⱼ (m³/mol),

    Q(X) = Σ_g nᵍmᵍ(ln Xᵍ − Xᵍ + 1) − 1/(2V)·Σ_g Σ_h c_gh·nᵍnʰmᵍmʰ·XᵍXʰ·Δᵍʰ.

Its stationary point is the mass action law,
Xᵍ = 1/(1 + Σ_h c_gh·(nʰ/V)·mʰXʰΔᵍʰ), and its value there is
Fᵃˢˢᵒᶜ = Σ_g nᵍmᵍ(ln Xᵍ − Xᵍ/2 + ½). Since Q_X = 0 there, F's first
derivatives are Q's at fixed X, and its second are

    F_θφ = Q_θφ + Q_θX·X_φ,    X_φ = −Q_XX⁻¹·Q_Xφ:

the gradient at fixed X, swept along φ with X moving by X_φ, gives them (M16). In ∂F/∂nᵢ the
parts of Q in nᵢ itself come to Σ_g∈i mᵍ·ln Xᵍ, by the mass action law.

X is solved at each volume in ln X (M16's D3). With δᵍʰ = c_gh·Δᵍʰ/V and Sᵍ = Σ_h nʰmʰXʰδᵍʰ,
each step yᵍ = δXᵍ/Xᵍ is

    (1 + Sᵍ)·yᵍ + Σ_h nʰmʰXʰδᵍʰ·yʰ = 1/Xᵍ − 1 − Sᵍ,

Newton's on Q but for 1 + Sᵍ in place of 1/Xᵍ on its diagonal, as Michelsen's (Ind. Eng.
Chem. Res. 45, 8449, 2006). The two are one number at the answer, so it converges
quadratically still, and every row's diagonal outweighs the rest of the row by 1, whatever X
is. So the matrix is factored without pivoting, and an absent component's groups need no case
of their own: they come to the mass action law at the others' X. X_φ/X is one more
right-hand side, −Σ_h Xʰ·∂(nʰmʰδᵍʰ)/∂φ.

The first volume starts from X = 1 with five steps of substitution, and each one after
it from the last volume's X. Each step keeps 0 < X ≤ 1. It stops two steps after one of
1e-10, or once steps below 1e-6 stop contracting, and the answer must meet the mass
action law to 1e-9 or it's refused. In a strong 2B or 4C fluid rounding leaves X
uncertain by ε·√(ρΔ): Q's curvature along X_A − X_B is that much smaller.

The strengths are Kᵢⱼ(T)·gᵢⱼ: the model gives the contact value g and a
size sᵢⱼ, and Kᵢⱼ = sᵢⱼ·βᵢⱼ·(exp(εᵢⱼ/T) − 1), ε as ε/R in K, by CR-1
(εᵢⱼ = (εᵢ + εⱼ)/2, βᵢⱼ = √(βᵢβⱼ)), ECR (Kᵢⱼ = √(KᵢᵢKⱼⱼ)), or a pair's own
ε(T) and β(T) (solvation, or acceptor-only sites, D7).

### CPA

Kontogeorgis et al.'s simplified CPA ("Ten years with CPA", Ind. Eng. Chem.
Res. 45, 2006), D8 (`cpa.v`):

    F = −N·ln(1 − B/V) − A/(RTB)·ln(1 + B/V) + Fᵃˢˢᵒᶜ,
    A = ΣΣ nᵢnⱼ√(aᵢaⱼ)(1 − kᵢⱼ(T)),    aᵢ = a₀ᵢ(1 + c₁ᵢ(1 − √(T/Tcᵢ)))²,    B = Σnᵢbᵢ,
    g = 1/(1 − 1.9·B/(4V)),    sᵢⱼ = (bᵢ + bⱼ)/2.

`min_volume` is B. The parameters are the papers' Table 4 (b in L/mol, a₀
in bar·L²/mol², ε in bar·L/mol, β×10³) and, for an inert compound, Table
A2's Tcm, Pcm and m: a₀ = 0.42748 R²Tcm²/Pcm, b = 0.08664 R·Tcm/Pcm,
c₁ = m, its α on Tcm in place of Tc. No state below 0.15 of the mole-fraction mean Tc (D6's floor, by
the root scan in `cpa_test.v`).

### PC-SAFT

Gross and Sadowski's (Ind. Eng. Chem. Res. 40, 1244, 2001; 41, 5510, 2002),
D7 (`pcsaft.v`). With ρ = N·N_A·10⁻³⁰/V in Å⁻³ and xᵢ = nᵢ/N,

    F = N(a_hc + a_disp) + Fᵃˢˢᵒᶜ,
    dᵢ = σᵢ(1 − 0.12·exp(−3εᵢ/kT)),    ζₖ = (π/6)ρ·Σxᵢmᵢdᵢᵏ,    η = ζ₃,
    a_hs = [3ζ₁ζ₂/(1 − ζ₃) + ζ₂³/(ζ₃(1 − ζ₃)²) + (ζ₂³/ζ₃² − ζ₀)·ln(1 − ζ₃)]/ζ₀,
    gᵢⱼ = 1/(1 − ζ₃) + Dᵢⱼ·3ζ₂/(1 − ζ₃)² + Dᵢⱼ²·2ζ₂²/(1 − ζ₃)³,    Dᵢⱼ = dᵢdⱼ/(dᵢ + dⱼ),
    a_hc = m̄·a_hs − Σxᵢ(mᵢ − 1)·ln gᵢᵢ,    m̄ = Σxᵢmᵢ,
    a_disp = −2πρ·I₁·m²εσ³ − πρ·m̄·C₁·I₂·m²ε²σ³,
    m²εᵏσ³ = ΣΣ xᵢxⱼmᵢmⱼ(εᵢⱼ/kT)ᵏσᵢⱼ³,    σᵢⱼ = (σᵢ + σⱼ)/2,    εᵢⱼ = √(εᵢεⱼ)(1 − kᵢⱼ(T)),
    I₁ = Σₖ aₖ(m̄)ηᵏ,  I₂ = Σₖ bₖ(m̄)ηᵏ,  aₖ(m̄) = a₀ₖ + (m̄ − 1)/m̄·a₁ₖ + (m̄ − 1)(m̄ − 2)/m̄²·a₂ₖ,
    C₁ = 1/(1 + m̄(8η − 2η²)/(1 − η)⁴ + (1 − m̄)(20η − 27η² + 12η³ − 2η⁴)/((1 − η)(2 − η))²),

with Table 1's universal constants as printed (FeOS carries Gross's code's,
the same to 13 or 14 digits, which move F by up to 1e-9 in a liquid). N·ρ
times a sum over xᵢxⱼ is (N_A·10⁻³⁰/V)·ΣΣnᵢnⱼ…, so the code sums mole
numbers and never forms x. The association's contact value is gᵢⱼ and its
size N_A·10⁻³⁰·(σᵢσⱼ)^(3/2), with κ for β and εᴬᴮ/k for ε: CR-1 is then
Wolbach and Sandler's rule, εᴬᴮᵢⱼ = (εᴬᴮᵢ + εᴬᴮⱼ)/2 and
κᵢⱼ = √(κᵢκⱼ)·(2√(σᵢσⱼ)/(σᵢ + σⱼ))³ folded into the size. `min_volume` puts
η at close packing, π/(3√2), with σ for d: d < σ, so the model's own η stays
below it there and F is finite. No state below 0.35 of the mole-fraction mean
Tc (D6's floor: below it, in the solid, the solvers can miss the stable
root, up to 0.33 Tc for nitric acid; `spike/m12/pcsaft_floor.v` over every
compound reflux will carry).

## EoS/Gᴱ mixing rules (M12)

The `mixing` module (M12's D10 and D11, `ge_cubic.v`, `residual.v`) is a
cubic whose a and b mix by an activity model's Gᴱ: one model for polar
liquids and supercritical gases together. Nothing imports it until bundle E
(D2). `GeCubic` is a `thermo.Model` over a `thermo.Cubic`'s pure aᵢ(T) (its
Ωa and α functions) and bᵢ, and an `activity.Model`; the cubic's own kᵢⱼ
must be 0, and `thermo.Cubic` is untouched. With Q = n²a/RT and B = n·b,

    F = −n·ln(1 − B/V) − Q·f(V, B),    f = ln((V + δ₁B)/(V + δ₂B)) / (B(δ₁ − δ₂)),

f's van der Waals limit 1/(V + δB), and αᵢ = aᵢ/(bᵢRT), gᴱ = Σxᵢ ln γᵢ at
x = n/n.

- **HV, MHV1, MHV2 and PSRK:** B = Σnᵢbᵢ and Q = B·n·α, where α solves

      h(α) = Σxᵢh(αᵢ) + gᴱ + L·Σxᵢ ln(b/bᵢ),    h(α) = q₁α + q₂α²,

  taken as α = −2φ/(−q₁ + √(q₁² + 4q₂φ)), φ the right side (the root that
  is αᵢ for a pure i, with no cancellation since q₁ < 0; no root, refused,
  where the square root's argument is negative).
  - Huron and Vidal (1979): q₁ = −Λ, q₂ = 0, L = 0, with
    Λ = ln((1 + δ₁)/(1 + δ₂))/(δ₁ − δ₂) (ln 2 for SRK, 0.6232 for PR, 1 for
    van der Waals): the equation of state's Gᴱ at infinite pressure is gᴱ.
  - Michelsen's MHV1 (1990): L = 1, q₁ −0.593 for SRK and RK, −0.53 for
    PR, −0.85 for van der Waals; q₂ = 0.
  - Dahl and Michelsen's MHV2 (1990): q₁ −0.478, q₂ −0.0047 for SRK; on
    another cubic both must be given.
  - PSRK (Holderbaum and Gmehling 1991, D11): MHV1 on SRK with
    q₁ = A₁ = −0.64663 as printed, Mathias–Copeman α, and UNIFAC on PSRK's
    table with the original combinatorial term. A₁ is ln(u/(u + 1)) at
    u = 1.1 rounded to five figures; thermo carries it unrounded,
    −0.6466271649…, which moves a·α by up to 5.6e-7 of itself.

  α's derivatives come from φ's by dα/dφ = 1/h′(α) and
  d²α/dφ² = −h″/h′³ = −2q₂/h′³; φ's from R = n·φ, whose
  ∂R/∂nᵢ = h(αᵢ) + ln γᵢ + L(ln(b/bᵢ) + bᵢ/b − 1) and
  ∂²R/∂nᵢ∂nⱼ = ∂ln γᵢ/∂nⱼ + L(bᵢ/B + bⱼ/B − 1/n − n·bᵢbⱼ/B²), with
  φᵢ = (Rᵢ − φ)/n and φᵢⱼ = (Rᵢⱼ − φᵢ − φⱼ)/n. Then W = nα gives
  Qᵢ = bᵢW + BWᵢ and the rest by the product rule.
- **Wong and Sandler (1992):** the second virial coefficient stays
  quadratic, b − a/RT = ΣΣxᵢxⱼ(b − a/RT)ᵢⱼ with
  (b − a/RT)ᵢⱼ = (cᵢ + cⱼ)(1 − kᵢⱼ(T))/2, cᵢ = bᵢ(1 − αᵢ), and
  α = Σxᵢαᵢ + gᴱ/C, C = −Λ. So W = n·α, D = ΣΣnᵢnⱼ(b − a/RT)ᵢⱼ,
  B = D/(n − W) and Q = B·W, B's derivatives by the quotient's
  (Bᵢ = (Dᵢ − B·Eᵢ)/E, E = n − W, and so on). kᵢⱼ is an expression in T
  (D9). B depends on T, which `thermo.Model.min_volume(n)` has no place for,
  so `GeCubic` implements the optional `thermo.CovolumeAt`,
  `min_volume_at(t, n)` = B(T, n) (M12's D3, as amended in step 12), which
  the volume solvers, the phase label and the TV flash take through
  `thermo.min_volume_at` in place of `min_volume(n)`; where B has none (NaN)
  there's no state.

F's derivatives are the chain rule through B(T, n) and Q(T, n) on the
cubic's g = ln(1 − B/V) and f, with f_B = −(f + V·f_V)/B and
f_BB = −(2f_B + V·f_BV)/B by homogeneity (`residual.v` has each row). Every
derivative is exact, ln γ's T-derivatives from `activity.eval`'s jets and
its composition derivatives from its `dn` (n·∂ln γᵢ/∂nⱼ). A state the
activity model refuses, an α with no root, or a B that isn't positive gives
NaNs, which the volume solvers and flashes refuse.

## Continuation, critical points and phase diagrams (M12)

### Parameter files

M12 step 12: `data/parameters/` (`components/eos.v`), each value with its
unit or source, read in SI by `quantity.unit`: a unit with an offset or a
gauge is refused, and every number must be finite.
- CPA's ε is read as an energy per mole and taken as ε/R (K); β as printed.
- PC-SAFT's site counts are whole; a compound Esper et al. fitted with a
  dipole is refused, since reflux's PC-SAFT has no polar term (D7).
- LKP's kᵢⱼ is Plöcker's on Tc, Tcᵢⱼ = (TcᵢTcⱼ)^½·kᵢⱼ, 1 for a pair his
  table lacks; a pair is found whichever compound the table names first.
- PSRK's groups are a compound's molecule group if it has one (CO₂, H₂,
  N₂ and the rest), else its ChemSep UNIFAC groups mapped to PSRK's, the
  counts of two that map to one added. Its α is Mathias and Copeman's
  from the component file, else Soave's for SRK, noted.
- A caller's pair replaces the file's: a kᵢⱼ, and for CPA and PC-SAFT a
  cross association, ε and β together.

### Continuation

`numeric.continuation` (M12's D12) follows a curve F(x) = 0, F of n
equations in n + 1 unknowns, given as an interface (`Curve`: `eval` gives F
and its n × (n + 1) Jacobian, `accept` a reason to stop at a point). It's
Michelsen's (1980) local parametrisation: each point is found by Newton on

    [J; e_kᵀ] Δx = −[F; 0],

with x_k held at the predictor's value, k the predictor tangent's largest
component, the variable changing fastest. A point's unit tangent solves
[J; e_kᵀ] t = e_{n+1} (another k where that system is singular, or where
t_k is under a thousandth of t's largest), oriented along the last one.

- **The predictor:** the cubic Hermite polynomial through the last two
  points and their tangents, the chord between them its interval,
  extrapolated to a chord h past the last; on the first step the tangent
  alone, x + h·t.
- **The step:** a point is refused, and h halved, where Newton fails, where
  the tangent turns more than 60° in one step (t·t′ < 0.5), where the
  chord is more than 2h, or where the point is more than four times the
  predictor's target from where the predictor put it. Else the next h is
  the chord times the smaller of Newton's factor (2 under the target of 3
  iterations, 1.25 at it, then 1, 0.7, 0.5) and the predictor's,
  (target/error)^(1/4) (1/2 after the first step), kept within 0.2 and 2
  chords and under the largest step.
- **Events:** `locate` finds where an event g(x, t) changes sign between
  two points by the Illinois method in the variable changing most between
  them, each trial corrected onto the curve from the Hermite polynomial
  with that variable held, to that variable's rounding.
- **Inside a step** (M12 step 16): `between` is the point a fraction u of
  the way between two consecutive points, the Hermite polynomial there
  corrected with the variable changing most held at the polynomial's
  value, its tangent oriented as the first point's. An event that changes
  sign twice inside one step shows only there.

### Critical points

`envelope.critical_points` (D13) finds a composition's critical points on
a `thermo.Model`, by Heidemann and Khalil's criteria in Michelsen's
tangent-plane form at (T, V). Over the components present (zᵢ > 0),

    B̃ᵢⱼ = δᵢⱼ + √(zᵢzⱼ) Fᵢⱼ,     Fᵢⱼ = ∂²F/∂nᵢ∂nⱼ at (T, V, z),

the spinodal is λ₁(B̃) = 0, λ₁ its smallest eigenvalue (Jacobi rotations),
and with its vector u, Δnᵢ = √zᵢ·uᵢ, the critical point is where

    C = −Σ Δnᵢ³/zᵢ² + d/ds [Δnᵀ F_nn(T, V, z + sΔn) Δn] at s = 0

is zero too, the derivative by central differences at h and h/2 with
Richardson's extrapolation, h a thousandth of the smallest zᵢ/|Δnᵢ|.

- The spinodal is traced by continuation in (ln T, ln V), its Jacobian by
  central differences of λ₁, from every sign change of λ₁ along an
  isotherm (240 points in ln V from 1.01 to 10⁵ times the model's smallest
  volume, then bisection) at 0.45, 0.6, 0.75 and 0.9 times Σzᵢ·Tcᵢ, both
  ways, a start already on a traced branch skipped. A trace stops below
  0.9 times its start's T, above 5Σzᵢ·Tcᵢ, or with V outside the scan.
- Where C changes sign along the trace, the point is located, and kept if
  |C| is within 1e-8 of Σ|Δnᵢ³|/zᵢ² there (C jumps where two eigenvalues
  cross, which isn't a critical point). Each is marked stable or not by a
  stability test of z at its (T, P), an incipient phase with tm above
  −1e-9 counted as none.
- Then inside the steps (M12 step 16): at each traced point where
  |C|/Σ|Δnᵢ³|/zᵢ² is least among its two neighbours, C of one sign on all
  three, the two steps beside it are sampled at their eighths (`between`),
  and each sign change there located and judged alike. A zero and a jump,
  or two zeros, can lie inside one step with C of one sign at its ends:
  near a binary's largest x₁ on a critical curve that folds, where its two
  critical points meet (methane–n-decane's at x₁ 0.90, found missing
  against ThermoC's crit2). The trace's own sign changes go first, so what
  they find keeps its place and bits.
- A branch met only by crossing another near the covolume can be missed:
  only the scanned isotherms' branches are traced (methane–H₂S's third
  point at 9,300 bar on SRK is found or not by the trace's steps).

### Envelopes

`envelope.envelope` (D14) traces a line of constant vapour fraction β
through a mixture's P–T plane, on any `thermo.PhaseModel`, by Michelsen's
(1980) method: the unknowns ln Kᵢ, ln T and ln P, the equations

    gᵢ = ln Kᵢ + ln φᵢ(T, P, y) − ln φᵢ(T, P, x),    Σ(yᵢ − xᵢ) = 0,

xᵢ = zᵢ/(1 − β + βKᵢ), yᵢ = Kᵢxᵢ, their Jacobian from the model's ln φ
derivatives (∂xⱼ/∂ln Kⱼ = −βKⱼxⱼ/dⱼ, ∂yⱼ/∂ln Kⱼ = (1 − β)yⱼ/dⱼ,
dⱼ = 1 − β + βKⱼ), traced from flash's dew point (β = 1), bubble point
(β = 0) or vapour-fraction point at p_start with P rising.

- **Roots:** x takes the liquid root and y the vapour's until the ln K of
  the component with the largest |ln K| at the start changes sign, the
  critical point, and the other way after.
- **The critical point:** where that ln K changes sign between two points,
  the line is corrected with it held at ±δ (to 1e-14), and the Hermite
  polynomial between those two points gives T and P where it's zero. The
  trivial solution, every K one at any T and P, meets the line there, so
  the corrections grow ill-conditioned as δ shrinks while the polynomial's
  error grows with δ: δ = 0.005 (then 0.01, 0.0025, 0.02 if a correction
  fails). On PR it is 1.2e-9 from Heidemann and Khalil's for
  methane–ethane, 2.5e-8 for a seven-component gas.
  An end within δ of the crossing leaves the polynomial no ±δ on its
  side, and the correction then starts from the end itself, which can
  leave the line (M12 step 14: PC-SAFT's natural gas, a point 0.0009
  past it). So where every δ fails, each is tried again from that end
  moved along its tangent to ±δ, x + h·t with h = (±δ − x_ref)/t_ref:
  7.1e-9 from Heidemann and Khalil's in T there, PR's 7.3e-9.
- **The cricondenbar and cricondentherm:** located where the tangent's ln P
  (ln T) component goes from positive to negative, the greatest kept.
- **Metastable points:** each point's feed is tested for stability at its
  T and P; an incipient phase with tm below −1e-8 marks the point
  metastable, on the equations but inside another phase's region.
- The line ends back below p_start with P falling, below t_min, above
  p_max, or where continuation can go no further.

### Saturation lines

`envelope.saturation_pressure` and `saturation_line` are a pure fluid's
on a `thermo.Model`, from F alone, in (ln Vᴸ, ln Vⱽ) for one mole:

    e₁ = b(1/Vᴸ − F_V(Vᴸ) − 1/Vⱽ + F_V(Vⱽ)) = b(Pᴸ − Pⱽ)/RT,
    e₂ = F_n(Vᴸ) − F_n(Vⱽ) + ln(Vⱽ/Vᴸ) = ln fᴸ − ln fⱽ,

b the model's smallest volume. At a T below 0.85 of the model's own
critical point (`critical_points`), Newton starts from the liquid's root
at 1 Pa and the vapour at its fugacity, Vⱽ = RT/fᴸ, refusing where that
Vⱽ is beyond e⁷⁰⁰ (Psat below the smallest double). Above it, it starts
from the √ law through the answer at 0.85 Tc and the critical point,
(ln Vᴸ + ln Vⱽ)/2 linear in T and (ln Vⱽ − ln Vᴸ)/2 as √(Tc − T), halving
the step in T where Newton fails. An answer has its volumes apart (ln
ratio over 1e-7).

The line is e₁ and e₂ with ln T free, traced by continuation from t0 to
where ln(Vⱽ/Vᴸ) is a thousandth (located), then the critical point itself.

### Binary diagrams

`envelope.pxy` and `txy` (D15) trace a binary's bubble line at T or P on
any `thermo.PhaseModel`, in x₁, ln K₁, ln K₂ and ln P (or ln T):

    ln Kᵢ + ln φᵢⱽ(T, P, y) − ln φᵢᴸ(T, P, x) = 0,    y₁ + y₂ = 1,

x = (x₁, 1 − x₁), yᵢ = Kᵢxᵢ; ∂gᵢ/∂x₁ = Σⱼ φⱽᵢⱼ(∂yⱼ/∂x₁)/Σy −
(φᴸᵢ₁ − φᴸᵢ₂), φᵢⱼ = n∂ln φᵢ/∂nⱼ, ∂y/∂x₁ = (K₁, −K₂). It starts at the
second component pure (flash's saturation point, the first's ln K at
infinite dilution) and runs toward x₁ = 1, where it's corrected to x₁ = 1
exactly.

- **Azeotropes:** where ln K₁ changes sign, the point is located and
  finished by flash's `azeotrope_p` or `azeotrope_t`. By Gibbs and
  Konovalov, P rises with x₁ where y₁ > x₁, so ln K₁ falling through zero
  as x₁ rises is a maximum of P (minimum boiling).
- **A critical point:** where the crossing can't be located or flash finds
  no two phases there, the trace has met the trivial solution: it stops.
- **A split:** each point's liquid is tested for stability; a second liquid
  (tm below −1e-8) stops the trace, and the boundary is bracketed by
  bisection in x₁ to 1e-9.
- A branch that stops short of the other component is followed by one
  from the first component pure, where it has a saturation point.

## The service (M14)

`reflux serve` is the application's engine: JSON-RPC 2.0 over stdio (D4),
the editor's methods LSP's own. Requests are read by `os.fd_read` as they
come (V's line readers hold a line back), one a line, or framed by
`Content-Length` with `--lsp`; a message over 64 MiB is refused once and
skipped, and reading goes on after anything malformed. On Windows stdin and
stdout are put in binary mode, so the bytes counted are the bytes sent.

**Positions.** A document is its text, its version and its lines' starts. A
position is a line and a character counted in UTF-16 units, LSP's default,
or in bytes if the client offers `utf-8` at `initialize`; a position past
a line's end is its end, a CR not counted, and an offset inside a code point
is that code point's start.

**Spans.** A scanner gives every table header, key, value, array element and
comment its byte range, and each top-level entry its whole lines, so that an
edit can keep every other byte (D5). It reads what V's TOML parser reads,
V's leniencies included (a comma before an array's first element, or after
a newline inside one), and its scalars start and end where V's do on all
717 TOML files in the repository and on the fuzz's (criterion 4). V refuses
some files the scanner reads, for their content (a key given twice, a
number like 01); the scanner refuses none that V reads.

**Diagnostics.** At each open and change the text is scanned and loaded as
`reflux solve` would load it, and the first refusal is placed by its key:
`FlowsheetError.key` names the value, `place` the rune within an
expression's text where `expr` stopped, so the mark falls on the word
there, escapes counted as one rune. A missing key is marked at its table's
header, the key named in the message. V's own syntax errors give no line
but a twenty-byte excerpt around the token (v-for-go.md), found in the text.

**Kept flashes.** A load flashes every feed, which on a 1,050-unit
flowsheet with 150 feeds was most of its time. The service keeps each open
document's feeds' flashes (`flowsheet.Flashes`) between its checks, each
found again by its model, its specification and its flows to the bit, so a
kept stream is the stream a flash would give; they're forgotten when what
builds the fluids reads differently (the format, the directory, any table
but those that build none) and, after a load that succeeds, when no feed
used them. A keystroke on the 1,050-unit file is answered in 74–84 ms
through the pipe (gcc -O2), against step 0's target of 150 ms; opening it,
the component data read once a session, in 268 ms. The data is read when
the client says it's `initialized`, while its window shows its start, so
a first check doesn't wait 80 to 120 ms for it (M14 step 17).

**What each key was read as.** Every `Section` reader records the key it
reads and what it read it as (`flowsheet.Reads`): text, a choice from a
list (with its words, `Section.word`), a stream on a port, a species, a
number, a quantity with its dimension, an expression, an equation, a
chemical equation, a key of the file (a spec's `vary`), a table, a value by
component, a list. A load given `LoadParams.reads` fills it, and a load that
stops keeps what it read before; a load given none records nothing, so the
command line, studies and the C API pay nothing for it. `Reads` indexes its
list as it records, a key's last read winning (a port is read as a list,
then as streams). The service keeps, per open document, its last check's
reads and its last clean check's, two pointers (`Known`): a key's read is
this check's, or else the last clean one's, so a file mid-edit keeps its
colours below the error, and a keystroke copies no map.

**Tokens.** Semantic tokens come from what a value was read as (D11). A key
read is a property and a value by component's keys are species. A stream's,
species' and choice's value is one token; a quantity is a number and a unit;
a chemical equation's words are coefficients, species and operators; an
expression's tokens are `expr`'s own (`expr.tokens`): its parser, run with
recording on and with unknown names taken as variables, marks each number,
unit, operator, name, constant, definition, function, family and member as
it reads it. So `in` after a value is the keyword and the unit after it is
read on a scale (the modifier `reading`), while `[in]` and `2 in` are
inches: the parser alone knows which. A failed parse keeps the tokens before
its error. An expression's runes map to the document's bytes through its
escapes, and LSP's encoding cuts a token at each line break.

**Keys a unit reads.** Completion offers the keys a unit type reads, which
only its maker knows. `flowsheet.unit_keys` runs the maker on stand-ins
(`Section.probe`): `has` answers whether a key is in the present set and
records that it was asked; each reader returns a stand-in of its kind
(300 K, 101325 Pa, a half, the first component); `one_of` and `word` take
the probe's pick. It searches breadth-first: from no key present, each key
asked about gets a run with it added, each run tried with each pick of its
choices, up to 400 runs, and gathers every key read, with its kind,
dimension, its words where it's a choice's, and the choice it's one of. What
a probe can't build (a column's
ports, named by its feeds and draws) the loaded unit itself gives.

**Hover, completion, names.** Hover shows a quantity in SI and the
session's unit set (SI; engineering: °C, bar, kmol/h, kW; field: °F, psi,
lbmol/h, Btu/h; D12), each rounded to six significant figures by
`math.round`; a unit's dimension and scale; a reading's formula, x =
(v − post)/scale − pre; a constant's exact value; a stream's ends; a
compound's CAS number and source. Completion, after `in`, offers only the
units of the name before it (T, P or a flowsheet variable). A name is
defined once: a stream at its feed, or else at the outlet that makes it; a
unit and a reaction at their headers; a definition at its key. The outline
groups the tables as the model tree does: basis, flowsheet, analysis,
settings.

**Basis queries.** `reflux/compounds` searches the data root's compounds by
name, alias, formula or CAS number (whole matches, then starting, then
holding the query), each with the models that have its parameters and from
where: PR and SRK by its critical constants, the UNIFAC variants by
ChemSep's groups, PSRK by its table, PC-SAFT and CPA by their files (or why
not), IAPWS for water. `reflux/model` is the report's `model` section as
the last load built it, with each pair of the file's components and the
source of its parameters, or none. `reflux/reaction` reads an equation over
a document's components, or the ones named, and gives its coefficients and
`kinetics`' ΔH°, ΔS°, ΔG° and ln K at a T, or why it doesn't balance and the
balanced equation.

**Edits.** `reflux/edit` takes a list of operations and answers with text
edits on the document as the client has it (D5), so every byte outside them
stays and the editor's one undo takes them back. Each operation reads the
spans of the text as the ones before it left it and edits that text; each
of its edits is folded into the request's edits on the original, merged
with any it meets, so they stay sorted and apart. The operations: `add` a
table with its values (JSON as TOML: a string quoted, a whole number as an
integer, a double in JSON's shortest form, an object inline), placed after
the last of its own kind, else before the first table of a later kind, in
`write`'s order; `remove` a table with its sub-tables (a unit's or feed's
place on the diagram too) or an entry, an element or an inline table's
entry, with its comma; `set` a key in place, else as a new line at its
table's end, else in an inline table, else in a new table, `null` taking
it out, `prune` taking out the keys of its table the file then refuses,
one refusal at a time (a key no longer read, or, where the file loaded
before, one refused on its own line, as a γ–φ fluid's `vapour` under an
equation of state), never a key the request set; `rename` a unit, stream, definition or reaction at each
of its occurrences (step 3's), quoted as a header, a string or an
expression needs; `connect` a port; `move`, `flip` and `bends` in
`[diagram]`, moving an older file to format 9; a `compound` added, moved
or removed, with, when asked, its uses: a composition's or a power's
entry, by name or as `kinetics.find` reads it (a feed's other fractions
scaled to sum to 1, a feed of it alone refused; a site's term whose powers
were its alone taken out whole), a pair by hand, a reaction whose equation
names it as kinetics reads it (methanol as CH3OH), and a reactor's list
naming that reaction; a `pair` set by hand, `kij_overrides`' either way round, a
`[[pairs]]` table's in the file's order. The result is checked as a
keystroke is, and refused with the first diagnostic if it wouldn't load
where the text did: so a unit between two others is removed with the
`connect` that bridges its streams, in one request. An open port (file
format 9, `""`) doesn't keep a file from loading, only from solving: the
sheet's `open_ports` are skipped by its graph, so every other check is
made, and `plan` and the solver refuse at the first. So a unit is placed
first and joined after: `connect` to `""` opens a port, and each open
port is a diagnostic at its `""` in a file that is still clean. A file
with no unit and no feed loads the same way, with no plan, from format 9
(`closed` refuses its solve, `a flowsheet needs a unit`), so a new
flowsheet's diagram can be drawn on from its first component. A feed no
unit takes loads so too (`Flowsheet.untaken_feeds`), from format 9: `plan`
refuses it after the graph's checks (`fed`), so a stream both a feed and a
unit make is still said first, and the solver before it starts; the
service marks it at its name. So the palette's Feed (`lib/feed.ts`) can
be put down before it's joined, and joined by a drag from its tag: its
form checks what the reader will (numbers, fractions from 0 to 1 summing
to 1 within 1e-6, a name no unit or stream has) and sends `add`, the tag
end's `move` and, dropped on an open inlet, its `connect`, as one edit;
the service judges the rest (a T with no state refused as the file not
loading). A file that doesn't load is drawn as its first error, and a unit
dropped on it is refused with that, not lost.

**Unfinished units** (D5 as amended after the owner's review,
`flowsheet/lacks.v`). From format 9 a setting a unit needs may be left out
or `""`. Its maker isn't told: the `Section` reader it asks notes a `Lack`
(the key's path, why, and the keys any of which would do) and answers a
stand-in, the one a probe answers for a type's list of keys (`keys.v`), so
the maker goes on, checks what it does have, and gives the unit its ports.
What a maker can't build from stand-ins is an `Unfinished` unit, a name
and ports: a reactor with no reaction. A few makers note a lack of their
own, since no one key is missing: a column's specifications short of its
degrees of freedom (counted once its condenser and reboiler are given,
those it has laid out and checked, `Config.short`), Ergun's bed. The unit
keeps its lacks (`Placed.lacks`); `closed` refuses `plan` and every solve
at the first, so no stand-in is ever calculated with; and the service makes
each a finding with its unit, key and choices as `data`. Before format 9
the same readers refuse, as they did: `Lacks.off`.

**The layout.** Format 9's `[diagram]` (D6) holds each placed unit's top
left cell and whether it's mirrored, and each stream's bends and its free
end's cell, all whole numbers within 100,000 of 0. Load reads it after the
units, refusing a name the flowsheet doesn't have and a free end on a
stream between two units; `write` puts it last, one table a block or line.

**Runs.** `reflux/solve`, `study`, `optimize`, `fit`, `envelope`,
`binary`, `water` and `kinetics` run on one worker thread, so the reader
keeps reading (D14). The reader takes what a run needs (a document's
`Loaded` from its current, clean check; its text for a fit or reactions;
the unit set) and queues it; the worker answers in order, through the same
locked sink. A run answers `{report, tables}`: the report is the command
line's own JSON, made one line by dropping the whitespace outside its
strings (its numbers' text untouched), and each table a run's numbers in
the session's unit set, a column converted where its SI unit is one of the
set's eight dimensions, else left SI. `envelope`, `binary`, `water` and
`kinetics` are `main`'s code, which the service can't import: `main`
gives them as `service.Tools`, as it gives the unit makers. Shutdown
answers every run first.

**Watching and stopping.** A solve takes a `flowsheet.Watcher`: told as
a block with tears or specs begins (its units, tears and specs), at each
evaluation the history keeps (its row of tears' changes, its row of specs'
residuals, or both when Broyden takes them together), and as the block
ends; and asked before every pass whether to stop, which fails the solve
`.cancelled` with its history so far. The solve reads nothing else from
it, so the bits are the same watched or not. A study's `study.Watcher`
hears every point once, solved, failed or not reached, from whichever
worker had it (so a run's progress reaches its total), and is asked before
each point and each pass of its solve; the points it didn't solve are
failed and `cancelled`. An optimisation stops at its next solve; an
envelope or a binary diagram at its trace's next point (`envelope.Stops`,
asked in `Curve.accept`), refused as cancelled. The service's `Progress`
is all of these over one `Flag`, set by `$/cancelRequest` (behind a mutex,
since the worker reads it), and sends `reflux/progress`; a cancelled run
answers LSP's RequestCancelled, −32800, with what it had done as its
data, and a queued one answers so without beginning. `--trace` is
`flowsheet.Tracing`, the same watcher printing `Report.trace`'s rows as
they're made.

**The methods, and their twins.** `service.methods` lists every method the
server knows, and only those are answered: a message naming another is
MethodNotFound (a request) or dropped (a notification) before any arm sees
it, so a method can't be added without the list. `docs/service.md` has a
heading for each, and `ui/parity.json` a row: an action with its twin on
the command line (a run's command, an edit's edited text), a read, or the
protocol's. `parity_test.v` holds each pair to the same bytes (D19): a
run's answer is `{"report": compact(J), …}` with J the command's `--json`
on the same path, and an edit, applied to a copy of a golden, gives a
document the service solves to the bytes `reflux solve` writes for the
edited file. So the service has no state of its own that moves an answer:
the flashes it keeps between checks, the last clean load, the worker's
queue. `reflux kinetics check --json` came for this, the twin of
`reflux/kinetics`, its writer shared.

**The basis's reads, and sets of one's own** (step 8). `reflux/values`
is a document's TOML as JSON, each table in its keys' order (json2 would
sort a map), a float by `json_number`, one not finite as null; while the
text doesn't parse it answers the last good values, marked stale, so a
basis editor keeps its rows mid-keystroke. `reflux/compounds` with a
document answers its own list in order, each with its constants (molar
mass, Tc, Pc, ω, Tb, each with its source, in SI and in the session's set)
and its component file's path;
a name it can't find answers why in its place. `reflux/rates` is
`kinetics explain` as JSON, with no state (each part's expression alone)
or at one (each factor's value, K(T) among them). A unit set is a name and a
unit for each of nine quantities (`service/units.v`); a difference takes
its quantity's unit, so a set's unit must convert a difference too, which
leaves gauge pressures out. reflux's three are constants; one of the user's
comes whole at `initialize`, is checked there (each unit among
`quantity`'s common ones for its quantity), and the answer gives the set
back with every quantity's choices.

**What the forms ask** (M15 step 4, `service/forms.v`). Three reads, so that
the application never works out for itself what can be varied or what an
expression is worth.
- *`reflux/inputs`* is `Loaded.inputs`, the readings of each feed's and unit's
  maker. Whether one can change alone is asked of the maker itself: the feed or
  unit is remade at v ± 10⁻³|v| (± 10⁻³ about zero), and if it takes neither,
  that input is fixed. `Loaded.takes` remakes that one table and copies nothing
  else. Where the fixed one and its neighbours (the same list or table) sum to 1
  within 10⁻⁶, the reason given is that they must.
- *`reflux/variables` and `reflux/expression`* answer at the document's last
  solve. The worker keeps it when it's done (`Solves`, behind a lock, by URI and
  version): the flowsheet as it was solved and each variable's value there. An
  expression is read again against that flowsheet, not today's, since the text
  and so the order of the variables may have changed; the answer is then marked
  stale. An equation is met within 10⁻⁶ of its larger side.
- *A temperature or pressure worked out from others is a difference,* whatever
  its dimension says: only a stream's own T or P is shown on a scale with an
  offset. So a study's outputs are too (`expression_column`), and an input by
  what its reader takes it for (`input_column`).

**The input edit** writes a value given in SI in the unit the file has that
number in, to ten figures: v/s for a unit of scale s, or through the named
dimension for one with an offset. An equation, a column's specification, keeps
its left side. Ten figures lose at most 5·10⁻¹⁰ of the value, and read as a
person would type them.

## The application (M14)

`ui/` is the application: Svelte 5 in TypeScript (strict), built by Vite,
in Tauri 2's window (D7). Its design is `docs/ui-design.md`; every colour,
size and font it draws is a token of `ui/src/tokens.css`.

**The shell.** `ui/src/shell.ts` is the one module that touches Tauri
(D2), behind an interface of its own: start the service, open and save
dialogs, read and write a file, its modified time, a question with three
answers, the window's title, another window, closing. It has two halves:
Tauri's (the sidecar `binaries/reflux serve` by the shell plugin, the
dialog, fs and opener plugins, `WebviewWindow`) and a browser's, over a WebSocket to
`/shell` on Vite's server (`ui/tools/bridge.ts`), which spawns the service
and reads and writes files under the repository for a page of its own
origin. So the whole application runs in a browser against the real
service (criterion 10), and vulpi later replaces one file. An ESLint rule and
a test hold every other module to it. `src-tauri/` is Tauri's template and
its four plugins, and of reflux's own only what a save needs (below); its
capabilities allow the sidecar with `serve` alone, and of the web only
reflux's own lessons: `examples/lessons/*.pdf` at a version's tag on GitHub, an
address with `..` or `%` in it refused, since either could lead elsewhere.

**A save** (`ui/src/lib/save.ts`) never leaves the disk without a whole
copy of the file, the old or the new. The bytes go to a new file beside it,
`NAME.saving-KEY`, which is then renamed over it, one step on either
system; a rename Windows refuses, since another program has the file open,
is tried again after 10, 30, 100 and 300 ms. The new file isn't put in the
old one's place where that would lose something of it: a link, a second
name, a mode or owner the new one hasn't, or on Windows permissions,
encryption or compression it can't be given. There, and where the rename is
refused to the end, the file is written in place while the new one is kept
beside it, so at every moment one of the two is whole. The exception is a
folder that takes no new file: there the old one is written in place, with
nothing beside it. A read-only file is refused first, and a disk too full for
the new file, or failing, leaves the old one alone.

A power cut is held to the same. Written bytes stay for some seconds in the
system's memory, and a new name can reach the disk before the bytes it names,
so the new file is flushed before the old one is renamed over or emptied, and
a file written in place before its spare copy is removed. The flush, and
Windows' permissions copied to the new file and read back, are the
application's own Rust (`ui/src-tauri/disk`, D2 as amended); Windows'
`ReplaceFileW` keeps permissions but leaves moments with no file under the
name. The other operations are Tauri's plugin's in `shell.ts`, and all are
Node's in `tools/files.ts` for the bridge (which copies no permissions), so
the browser tests save by the same module. The application's saves go one
after another, so that the last asked for is the last on the disk.

**Packaging** (D16, step 16). The sidecar is reflux built by gcc `-prod`
(`ui/tools/sidecar.mjs`), named for Tauri by the host's target triple.
The data root's three folders (`data/components`, `data/parameters`,
`data/vendor/chemsep`) are the bundle's resources, under `data/` in its
resource folder, and the Tauri half of `shell.ts` names that folder to
the service as `REFLUX_DATA` (Windows' `\\?\` prefix taken off, since
the service joins paths with `/`): the service's own default is the tree
it was built in, which an installed copy hasn't. The bundles are NSIS on
Windows (per user, no administrator) and an AppImage and a `.deb` on
Linux; unsigned, no updater. NSIS's WebView2 step is Tauri's default, the
bootstrapper, which runs only where no runtime is registered.

The built application is driven from Node by `e2e/driver.ts`: on Windows,
Playwright over WebView2's debugging port, the window's profile a folder of
the run's own (`WEBVIEW2_USER_DATA_FOLDER`); on Linux, W3C WebDriver over
HTTP to `tauri-driver`, which drives WebKitGTK through
`WebKitWebDriver`. A test asks of the page by expressions on
`window.__reflux`, the application's state, and where a round trip from
Node would race the application (a service killed at a solve's first pass,
a frame's time), the waiting is done inside the page in one expression.

**The service's life** (D3, `lib/service.ts`). One service a window, started
with the window's unit set (fixed for a session, so another set starts it
again), each open document sent at `didOpen`. A request asked while it
starts or restarts waits for it. If it exits unasked, what was waiting fails
with "The service stopped (exit N)" and the last of its stderr, the window
says so and starts another, and sends it every document's text, saved or
not (criterion 9); more than three exits in 30 s and it waits for Run ›
Restart the service. A stop is `shutdown` then `exit`, killed after 2 s,
and lets a start under way finish first. A restart says "restarting" as it
begins, and the unit set can't be changed again until the service is ready,
so one restart runs at a time.

**The text is the model.** A document is its text, the text last saved and
its version. A change goes to the service as the editor's changes,
each a range in UTF-16 and its new text (`didChange`, LSP's incremental
sync), where applied in order to the text before they give the text after
(`edits.ts`'s `contentChanges`); else the whole text, as for a change
made before the editor has loaded. A basis editor's edit is made through
the editor's model, so it goes as ranges too. A whole text of
the 1,050-unit file was 140 kB, 45 to 60 ms through Tauri's pipe each
keystroke (M14 step 17). 60 ms after the last change, the window asks for
its outline (`documentSymbol`) and its model (`reflux/model`).
The model tree is built from those, the diagnostics and the last solve
(`lib/tree.ts`): Basis, Flowsheet, Analysis, each row's state the worst of
what it holds (complete, solved, unsolved, incomplete, warning, error,
failed), a diagnostic marking the row of the table it's in, the units'
states from the solve and greyed once the text has changed since. A row
under the caret is the deepest whose line is at or above it. Each
document's tree is kept until something it's built from changes, and an
outline's tables with the text they were read from: every view that shows
the tree asks for it, a dozen a keystroke (M14 step 17).

**Problems** (`lib/problems.ts`) are the diagnostics and the last solve's
failure and warnings, each at its line or its unit's, sorted by file, line
and character; F8 and Shift+F8 step through them from the caret, wrapping.

**Documents** (`lib/area.ts`) are tabs in up to four groups side by side,
each function of the area returning a new one: open (in the focused group,
or beside it), close (an emptied group goes), split, move a tab between
groups. A tab moved to a window of its own goes as a key in local storage,
read once and removed by the new window, with its text unsaved as it was.

**Files.** Open, save and save as through the shell; a recent list of ten.
A file is looked at when the window gets the focus and every 2 s while it
has it: changed outside with nothing unsaved, it's taken; with something
unsaved, the document asks (take the file's or keep mine); deleted, it says
so. Closing a window or a tab with unsaved text asks Save, Don't save or
Cancel.

**Settings** (`lib/settings.ts`): theme, unit set, figures (3 to 8), Auto-solve
and the panes' sizes, in local storage, each read back checked and clamped.

**Numbers** (`lib/format.ts`) are shown to the figures set: decimal where the
rounded value's exponent is −3 to 5, else m×10ⁿ; a fraction to four
places; a true minus; an em dash where there's no value. A unit is shown
as written by hand (°C, m³/s, J/(mol·K)); the clipboard and CSV (step 9)
are to keep the report's own text.

**Commands** are one list (`app.svelte.ts`): each with its menu, its
shortcut and whether it applies now; the menus, Go to anything's `>` and
the keys all run it. Go to anything ranks the tree's rows, recent files and
commands by a fuzzy match (`lib/fuzzy.ts`): a substring first, preferring
a prefix and a word's start, else the letters in order.

**The editor** (step 8, `ui/src/editor/`, the one place Monaco is
imported). Each open document is one Monaco model for as long as it's
open, so one undo history holds the typing and every basis editor's edits.
Monaco loads once the window is up: the texts replaced before then are kept
(`Doc.before`), Undo takes them back itself, and what's left of them begins
the model's history, each a step.
A Monarch grammar (`lib/code.ts`) colours the TOML at once, `in`'s unit
included, before the service answers. A key's value leaves its state at its
last token (a string, array or inline table switching to its own state),
since Monarch tries no rule once a line's characters are spent, so a `$`
rule never matches; a string takes a word whole, so `in` is only a word of
its own, and a name's subscript (`p[CH4]`) is the name's, not a unit.
Its tests run Monaco's own lexer in Node over a corpus of every rule. The
service's semantic tokens then colour by what each key and name was read
as, all from the design's five code tokens. Markers are the diagnostics; hover, completion, definitions
and references are the service's, positions converted UTF-16 to Monaco's
1-based columns. The editor is made once per document and element, never
again per keystroke (a Svelte effect that read the text did, and lost the
focus at each key: `untrack`). A reveal (F8, a tree row) moves the caret
once and isn't taken as the user's own move, so the tree doesn't follow it;
the tree reads its rows against the text the outline was made from, not the
newest, so no row reads a line an edit has just moved.

**Edits from the forms** (D5). A basis editor asks `reflux/edit` for
operations and gets LSP text edits on the text it sent; `lib/edits.ts`
applies them together (refusing overlaps), and the editor is handed the
change as its smallest single replacement (the common start and end kept,
never splitting a surrogate pair), so a form's change is one step of undo
and a caret elsewhere stays put. An edit that needs a newer file format
(a model's or mixing rule's) raises `format` in the same change.

**The basis editors** (`lib/basis.ts`, `ComponentsDoc`, `ModelsDoc`,
`ReactionsDoc`). Components: the catalogue searched by name, formula, CAS
number or alias, each with its coverage, added by Enter; the document's
own list with its constants in the session's units, moved and removed
(with its uses, if asked). Models: the model and its options from the
values, the pairs as a matrix (kᵢⱼ symmetric, an activity pair each way),
each with its source, a pair set by hand written into the file
(`kij_overrides`, or the model's own pairs). Reactions:
each reaction's equation and balance, its rate's law as forms whose every
change is the expression it writes, the rate as reflux reads it typeset by
Temml beside it, the factors and K(T) at a state, and the reactors ×
reactions matrix, a tick a change to a reactor's `reactions`. Each reads
its values 80 ms after the text moves and notes the version they were read
at; it's busy, its controls disabled, until that version is the text's
(step 15), so no change is built on values a step behind (a second move
made from the list before the first had reached it moved the wrong
compound).

**Contrast** (criterion 11, `ui/test/contrast.test.ts`). WCAG 2's ratio
(L₁ + 0.05)/(L₂ + 0.05), L₁ the lighter, each L sRGB's relative luminance
0.2126R + 0.7152G + 0.0722B of the channels made linear (c/12.92 up to
0.04045, else ((c + 0.055)/1.055)^2.4), held at 4.5 or more for every text
token on every ground it's drawn on, read from `tokens.css`, both themes:
the page, chrome, hover, sunken and selected grounds; the editor's code
colours; the refusal and warning bars; a push button at rest, hovered and
pressed (its disabled word at rest alone, since a disabled button is never
hovered or pressed).

**Unit sets** (`lib/units.ts`). reflux's three and the user's own, kept
with the settings; a set is chosen by name, and the service is started
again in it (a set is fixed for a session), the user's sent whole. Units of
measure edits the user's: a name refused if blank, reflux's or taken, each
unit from the service's choices.

**Plots** (step 10, D13; criterion 8: a plot is the points its command or
report gives). The service gives them as tables in the session's units
(`service/tables.v`): a solve's adds a table a unit along its length
(`profile NAME`, `column NAME` with its `x` and `y`, `exchanger NAME`); an
envelope's splits its points into the line's two sides, dew points first.
A critical point the report lists lies between two of its points in both
T and P, as `reflux envelope` places it; there one side's run ends and the
other's begins, the crossing in both, a side's runs apart by a null row. A
binary diagram's adds its azeotropes. `lib/plots.ts` builds a plot from
those tables and nothing else; `lib/chart.ts` draws it:

- Scales on d3-scale, rounded outwards to nice limits unless zoomed; a
  single value widened by 5% (to ±1 at 0, a decade each way on a log axis).
- Ticks: d3's on a linear axis, each with the step's decimals; ×10ⁿ for
  every tick of an axis whose largest is 10⁵ or more or below 10⁻³ (a
  tick's own figures by the step); the powers of ten on a log axis, every
  ⌈(decades + 1)/count⌉th.
- A curve's path on d3-shape, a gap at a NaN or a value a log axis can't
  show. The crosshair takes the point nearest the pointer within 24 px.
- Labels, each a box 6.2 px a character by 11 px. A mark's goes at the
  first of six places about it (right or left, above or below, or centred
  over or under) with the least cost: a point of a curve within 2 px of
  its box 1, past the figure's edge 1000, an earlier mark's box overlapped
  100. A series' goes beside the point of its own (every ⌈n/80⌉th and the
  last) with the highest score, above it or below:
  min(40, distance to the other curves) − 30 within 24 px of the frame's top
  or bottom + 10 i/n − 25 per curve point in its box − 1000 past the edge
  − 100 per box overlapped (the marks' labels and the series' before it),
  each curve filled in to 4 px so a box can't fall between its points; a
  tie to the earlier. Then, from the top, a label within 120 px across of
  the one above it goes at least 12 px below it.
- Export: the SVG with its computed styles written in and its classes
  taken out; the PNG that SVG drawn on a canvas at twice its size; the CSV
  a row a point (a gap left out) and each mark, every digit.

### The diagram

A flowsheet's diagram (steps 11 to 14, D9 and D10) is drawn from
`reflux/flowsheet` (each unit's type and ports with their streams, `""`
for an open port, the feeds, the products a unit makes and none takes,
`[diagram]`'s layout) on an 8 px grid: every place, size and bend is a
whole cell. An open port draws no wire; the drawing lists it (`open`), to
be marked and dragged: to an open inlet, both take a new stream named for
the outlet; to nothing, an outlet becomes a product.

- **Symbols** (`lib/symbols.ts`): each type's shapes in cells and its
  ports on its sides, n of them on a side between a and b at
  round(a + i(b − a)/(n + 1)), i = 1…n, so a side long enough (b − a ≥
  n + 1, which each symbol's size keeps) never puts two on one cell. A unit
  with more ports than its type's usual grows its side. A flip mirrors the
  ports across (x → W − x, left ↔ right) or down (y → H − y, top ↔
  bottom) or both; the shapes by an SVG transform; the name and a letter
  (a reactor's X, K, G) never, their places mirrored instead.
- **The layout** (`lib/layout.ts`): elkjs's layered algorithm (EPL-2.0,
  loaded once the window has drawn its start, and run then on a
  flowsheet's shape in idle time, so a first layout doesn't wait 340 to
  470 ms for it to load and compile: M14 step 17), left to right, each block's
  ports fixed where its symbol has them, feeds in the first layer and
  products in the last; 10 cells between layers, 6 between blocks in one,
  3 between a line and a block, 1 between lines; Brandes and Köpf's
  placement, greedy cycle-breaking (over the 24 testdata flowsheets,
  routed: 13 crossings and 93 bends, against depth-first's 21 and 95;
  network simplex's placement 11 and 107; linear segments' 9 and 165), the
  file's order kept where it can be, seed 1: the same file, the same
  drawing. Places are rounded to cells. A file placing some blocks: the
  whole laid out, the unplaced blocks' part of it set below what the file
  places, its top left where its own was.
- **Routing** (`lib/route.ts`): A* on the grid's points, a cost of 1 a
  cell, 6 a bend, 8 a cell along another stream, 2 a crossing of one;
  never over a block or along its edge; out of a port straight from its
  side and in straight, never turning back on itself. The grid is the
  blocks' and ends' bounds and a margin of 6 cells. Streams one after
  another in the drawing's order, each seeing those before it; ties
  between paths of one cost go as the binary heap has them, which is
  deterministic, so the same drawing gives the same lines.
  Bends set in the file are cells passed in order. A stream with no clear
  path is drawn straight and marked, to be seen and moved. While blocks
  are dragged only their own streams are redrawn, as straight elbows; the
  whole is routed again on the drop.
- **Names** (`namesOf`): a name's box 6 px a character by 11 px. A unit's
  at the first free one of its symbol's place, below, above, beside its
  middle, top or foot, further below or above; a stream's above its
  longest run across of three cells or more, at 0.5, 0.3 or 0.7 of it,
  else below it, else beside a run down. Free means off every line, block
  and name placed before (sharing an edge is free); a stream with no free
  place is named on hover over its line, a unit at its symbol's place
  regardless. Units first, then streams in the
  drawing's order.
- **Edits** (`ui/src/diagram.svelte.ts`, `lib/diagram.ts`): every change
  one `reflux/edit` request, so one undo with the text's (D5). A file
  without every block's place gets them all in the edit that moves,
  flips or adds the first, so the drawing it was shown as is kept (D6). A
  unit removed with one inlet and one outlet that a unit takes goes with
  the `connect` that bridges it; a unit added from the palette, any type,
  takes the stream it's dropped on as its inlet, the stream's taker its new
  first outlet, its other ports open and its settings to give.
  By keyboard (step 15, criterion 11) the palette is one stop of the tab
  order, its arrows moving along it, and Enter puts the type on the stream
  leaving the selected block (reaching it, for a product's tag), its
  symbol centred on the middle of that line's longest run, the cell
  rounded and the symbol's half rounded down, as a drop there would.
  An edit is built on the drawing, so it's built only once the drawing is
  of the text as it is: `reflux/flowsheet` asked at the document's
  version after the service's diagnostics for that version (a document's
  `checked`), since an answer asked before them is of the last text the
  service loaded.
- **A block's form** (the owner's review, `lib/unitform.ts`,
  `columnform.ts`, `UnitForm.svelte`): each type's rows as data, a row a
  key, or a choice of keys with one label's list between them, or a part
  of its own (a reactor's reactions, a conversion's steps, a column's
  specifications, a splitter's shares). `service/unit_keys_test.v` holds
  the list to every key the types' makers read, and each choice's words to
  the ones its maker knows, so a key or a word added to a maker fails until
  the form has it; `ui/test/fixtures/forms.txt` has every form's rows as
  they read. What a row's empty field says is left out (`none`) it says only
  of one that isn't wanted. A field's change is built on the values of
  the text as it is (`unitedit.svelte.ts`, one after another, as a basis
  editor's) and sent as one edit; a refusal stays at its field. A number
  is written with the unit beside it, a fraction plain (`80%` is 0.8), an
  emptied field its key taken out, or `""` where something in a list has to
  keep its place. A name for a new unit is its type's one word and the
  first free number (`drum1`).
- **The forms for specifications, studies and optimisations** (M15,
  `lib/planform.ts`, `plans.svelte.ts`, `components/plan/`). The file's table is
  read into a draft, whose fields are what's typed; `tableOf` is the table a
  draft would be, and an unedited one gives its own table back. `needs` lists
  what's still missing, in the form's order. While it's empty each change is
  sent at once as one `reflux/edit`: the difference between the two tables
  (`diffOps`), a key set or taken out, a row of a list changed in place, taken
  out from the last back, or put after the last; a list that grows in its middle
  is set whole, since rows can only be added at the end. A changed name is a
  rename, an output's first and the table's last. While something is missing
  the draft waits in the application (D10), and it goes if the file's table
  changes under it. `test/planform.test.ts` holds the operations to a model of
  what the service does with them, on a thousand seeded pairs of drafts.
- **An equation in a form** is its text, its relation and its limit: split at
  the first `=`, `<=` or `>=` outside quotes, as the service splits it
  (`equations.json`). A limit in a unit whose zero isn't zero is written on that
  unit's scale, `(product.T in degC) = 25`, and read back so.
- **What a specification marks** (`lib/marks.ts`): what it varies and reads, by
  the names `reflux/expression` gives. The line leaves the one varied at its
  foot, runs a cell below the lower of the two, and comes up to each that's
  read; a stream between two units is reached at the middle of the longest
  piece of its line.
- **Reconciliations, runs through time and controllers** (M13) are more kinds of the
  same draft. A reading is sorted into what its instrument reads by the dimension
  `reflux/expression` gives, which chooses its units' list and whether its error may be
  a percentage. What sets each flow of a run is `reflux/flows`' answer
  (`lib/flows.ts`), asked again as the text changes, so the tree knows a run
  that can't start before anybody opens it.
- **Where a controller goes** (`lib/loops.ts`): the file gives it no place, so its
  circle's centre is the cell c, within 24 of the middle of what it reads and what it
  moves, with the least

      min_i |c − rᵢ| + min_j |c − mⱼ| + (0 if c is in line with one of them, else 4),

  rᵢ and mⱼ the middles of the sides of the two (|·| across and down added), of the cells
  two clear of every block and circle and off every stream. The first found of equals, so it's
  the same each time. The router then draws its signals over the streams' lines, which
  are left as they are.
- **A run looked at** (`lib/moments.ts`, `RunPlots.svelte`). What it records shares a
  panel where it shares a unit, and two records within 10⁻⁹ of each other at every time
  are one line with both names. Labels at the lines' ends are moved apart from the
  top down and then from the foot up, each no further than leaves a line's height
  between them. The moment chosen is made into the tables a solve gives, so the results
  pane and the stream table show it as they show a solution. The nearest time to
  the pointer is chosen, and of a time kept twice the one just after.
- **A flowsheet drawn small** (M15's step 9, `lib/sketch.ts`, `Sketch.svelte`),
  on the start page and among the examples. It's the diagram's own drawing: the
  blocks where the file has them (or where the automatic layout puts them), the
  router's lines, and unit names where `namesOf` puts them. It's fitted whole
  into its cell, never larger than its own size. Lines keep their width
  whatever the scale, and an arrowhead is drawn 6/s px long, s = min(300/w,
  150/h, 1) being about the scale it's shown at, so heads look alike on every
  drawing. Names are shown on a drawing of at most 380 × 160 px, its margins
  left out of the height, in a cell wider than 372 px, where they're 9 px or
  more. More than 150 units aren't drawn. They're drawn after the window's first
  paint (`whenDrawn`), which they'd hold back. A stream's colour is by its flow F and
  vapour fraction β: none where F isn't above 0, liquid at β ≤ 0, vapour at
  β ≥ 1, else both. As many go across as fit at 320 px each, one to four.
- **A recent file's last result** (`lib/recent.ts`) is its phases, how the
  solve went and a fingerprint of its text (cyrb53: its length and 53 bits). It's
  kept once the text solved is the text saved, whichever comes last, and shown
  only while the file's text has that fingerprint. The start page reads a file
  through the service, opened there and closed again, and reads it a second time
  only if its time on the disk has changed.
- **The examples** (M15's step 8). Their list, drawings and phases are in
  `ui/src/lib/examples.json`, which `service/examples_test.v` writes from a
  solve of each and holds to it, so showing them solves nothing. Their texts are
  part of the application's own files, each fetched as it's opened.
- **The lessons** (`docs/lessons-plan.md`), an example's write-up, are PDFs in
  `examples/lessons/`, made by Typst from the folder beside each. `examples.json`
  says which examples have one, by the PDFs there are, and `lessonOf` gives its
  address at the window's own version, so a lesson and the window it describes
  agree. `tools/lessons/make.mjs` solves the shipped flowsheet and each change the
  lesson asks for, and Typst reads the numbers from those reports. A claim in
  words is an `assert` over the same reports (`sure`), and what reflux must
  refuse is solved too and must fail as the lesson says. With `--steps` a
  program does the lesson's steps in the window: the text they make must be the
  shipped flowsheet but for its comments, and the streams the window then shows
  must be the command line's CSV, byte for byte. CI does all of it at each push.
- **Themes** (M15's step 10). `themeDrawn` gives the one drawn: the one chosen, or
  Light or Dark by the system's setting, or, under the system's own forced
  colours, the high contrast theme of the same ground. Two colours' contrast
  is WCAG's, (L₁ + 0.05)/(L₂ + 0.05), L the relative luminance of the
  lighter and the darker. How far apart two phases look is 100 times their
  distance in OKLab, taken for the usual eye and with Machado, Oliveira and
  Fernandes' (2009) matrices for protanopia, deuteranopia and tritanopia at
  full strength.
- **Where it opens** (`lib/place.ts`): 8 px off its block, right, left,
  below or above, of the sides with room for it whole the one where it's
  over the fewest other blocks, ties in that order; with room on none, the
  view's right foot. A menu opens down and right of the pointer, or back
  from the window's edges.
- **The view:** an offset and a scale, 0.2 to 4; fitted with a 48 px margin
  at no more than 2, and kept fitted while the element's size settles
  until the user pans or zooms. A block put down by keyboard, or chosen
  away from the drawing, is brought into view by the least move that shows
  it with 40 px round it.
- **The results pane** (`lib/unitresults.ts`): the selection's rows from
  the solve's own tables (`streams`, `mole fractions`, `energy`,
  `design NAME`). A rate of heat or work under 1e-12 of the largest F·|H|
  a stream carries is the balance's rounding and shown as none: an
  adiabatic drum's 9.3e-10 W beside 3.8 MW.

## Performance

These notes respond to the slow solves and slow sensitivity runs in DWSIM.

- Analytic derivatives are fast, and they give Newton methods their
  Jacobians for free.
- **What M3 step 10 measured** (`docs/benchmarks.md`, with a profile of the
  same flashes):
  - The volume roots took 88% of a PT flash, because every Newton step on
    V recomputed A(T, n). Fixing T and n first (`volume_function`, above)
    and sharing A with the residual made every flash 2.3–5.7 times faster,
    timed back to back against the old code.
  - Each `solve_tp` then still computed A twice, once for the root and
    once for the state there. `VolumeFunction.residual` shares it.
  - `Correlated`'s quadrature of the ideal-gas Cp is 0.6% of a PH flash,
    so it stays as it is.
  - A PH flash is about 12 PT flashes, each with its stability test and
    each split verified. That, not H, is where its time goes, and it's
    what is left between reflux and DWSIM on PH.
  - Each residual call still allocates a few small arrays (√aᵢ, ∂A/∂nᵢ,
    F_n). With the above fixed they're no longer near the top of the
    profile.
- **What M4 step 9 measured** (`docs/benchmarks.md`, and a profile of the
  reference flowsheet):
  - PH flashes were 95% of a flowsheet's solve, and stability tests 84%: 16
    PH flashes a solve, each about 8 PT flashes, each about 2.2 stability
    tests of about 7.5 trials.
  - So only a PH or PS flash's answer is verified, and a split's feed test
    stops at Wilson's two trials when they prove it unstable (above). Timed
    back to back against the old code, PH's median is 2.2, 2.3 and 3.7 times
    faster for 2, 5 and 10 components, and the reference flowsheet's solve 2.5
    times. In the benchmark, beside DWSIM: PH in 1.6, 4.0 and 5.9 ms against
    DWSIM's 3.5, 4.8 and 5.2, and the flowsheet in 26 ms against 559.
- **No closures in the solvers.** V never frees a closure. When the
  solvers took function values, every PH flash leaked 18 KB and every
  bubble point 3 KB, a few closures each, which a sensitivity study would
  have turned into gigabytes. `numeric`'s solvers take interfaces
  (`Function`, `FallibleFunction`, `System`, `Objective`), and each caller
  passes a small struct with one method. The heap now stays flat over
  thousands of flashes.
- Sensitivity analysis: warm-start each case from its neighbour's converged
  solution, run independent cases in parallel with `spawn`, and later get
  exact local sensitivities from the converged Jacobian (implicit function
  theorem) instead of re-solving the flowsheet.
- Benchmark only `-prod` builds made with gcc or clang. tcc doesn't optimise.
