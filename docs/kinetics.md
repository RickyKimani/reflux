# Reaction kinetics design

## What went wrong in DWSIM

Setting up an LHHW model for a heterogeneous catalytic reactor meant:

- typing each rate expression into a text box, with no way to check that
  the program understood it the way the paper meant it;
- entering the adsorption (denominator) terms one by one for every
  reaction, and leaving out by hand the species that weren't involved.

The owner's own reforming case shows what that costs. In Xu and Froment's
kinetics, all three reactions share one adsorption term. In the case's DWSIM
file, the overall reaction's denominator has no CO term and the water–gas
shift's no CH₄ term, because a DWSIM rate can only name its own reaction's
species, and by their place in it: `R1`, `P2`.

reflux treats kinetics as **structured data that the program understands**,
not as strings it evaluates. The structure is what makes checking possible.

## The LHHW form, as data

Every Langmuir–Hinshelwood–Hougen–Watson rate has the same shape:

    r = k(T) · (driving force) / (adsorption term)ⁿ

| Part | General form | Stored as |
|---|---|---|
| kinetic factor | k(T) = A · exp(−Eₐ/RT), or k_ref · exp(−Eₐ/R · (1/T − 1/T_ref)) | Arrhenius, centred on T_ref when one is given (better conditioned when fitting) |
| driving force | Π aᵢ^αᵢ · (1 − Q/K) | forward orders, plus reversibility (see below) |
| adsorption term | (1 + Σ terms)ⁿ, where each term is Kⱼ(T)·Π aₖ^eₖ | a list of monomials; the power n per reaction |

Here aᵢ is the activity basis: partial pressure, fugacity or concentration,
chosen per reaction and stated explicitly.

The monomial form covers every adsorption term in the literature without
special cases:

| Physical picture | Term | Monomial |
|---|---|---|
| molecular adsorption | K_A p_A | K_A · p_A¹ |
| dissociative adsorption | √(K_H₂ p_H₂) | K′ · p_H₂^0.5 |
| quasi-equilibrated surface step | K p_H₂O / p_H₂ | K · p_H₂O¹ · p_H₂⁻¹ |

### The adsorption term belongs to the site, not to the reaction

In a site-balance derivation, the denominator comes from counting what
occupies the catalyst's active sites. It contains a term for **every
species or surface intermediate that holds a significant share of those
sites**, whether or not it takes part in the reaction at hand. Reactions on
the same site therefore share the same term, though each reaction may raise
it to its own power.

Methanol synthesis on Cu/ZnO (Vanden Bussche & Froment, 1996) is the
classic example. Both reactions share one site term:

    θ = 1 + Kₐ·p_H₂O/p_H₂ + √(K_b·p_H₂) + K_c·p_H₂O

    r_MeOH = k₁ · p_CO₂ · p_H₂ · (1 − Q₁/K_eq,1) / θ³
    r_RWGS = k₂ · p_CO₂ · (1 − Q₂/K_eq,2) / θ

H₂O and H₂ appear in the RWGS denominator. CO₂, CO and CH₃OH appear in
neither, because the derivation keeps only the most abundant surface
species. Whether a species appears depends on *site coverage*, not on
*participation in the reaction*.

So in reflux the term is defined **once per site**, and every reaction on
that site uses it automatically. Mechanisms with more than one kind of site,
or a published model whose denominators really do differ by reaction, get
one site per denominator, or a per-reaction override. The override is the
exception, and it is marked as one.

### Reversibility comes from thermodynamics

The driving force is written as Π aᵢ^αᵢ · (1 − Q/K), where Q is the
reaction quotient. By default K(T) comes from the Gibbs energies of
formation in the component data, so it's consistent with the rest of the
flowsheet by construction. You can still give K(T) as a correlation when a
paper fitted its own, and reflux then reports how far that correlation is
from the thermodynamic value.

## Input format

TOML, in the flowsheet file or a file of its own
([flowsheet-format.md](flowsheet-format.md#reactions-format-2) has every
key). Vanden Bussche and Froment's methanol kinetics, as their paper gives
them ([testdata/kinetics/](../testdata/kinetics/vanden_bussche_froment.toml)):

```toml
format = 2

[components]
names = ["carbon dioxide", "hydrogen", "methanol", "water", "carbon monoxide"]

[site.Cu]
terms = [
  { name = "K_a", K = "3453.38", a = { H2O = 1, H2 = -1 } },
  { name = "K_b", K = { A = "0.499 bar^-0.5", dH = "-17197 J/mol" }, a = { H2 = 0.5 } },
  { name = "K_c", K = { A = "6.62e-11 bar^-1", dH = "-124119 J/mol" }, a = { H2O = 1 } },
]

[reaction.methanol]
equation = "CO2 + 3 H2 = CH3OH + H2O"    # parsed; element balance checked
law = "lhhw"
k = { A = "1.07 mol/(kg*s*bar^2)", Ea = "-36696 J/mol" }
orders = { CO2 = 1, H2 = 1 }
K = "10^(3066 K / T - 10.592) * 1 bar^-2"  # or "gibbs", K from the component data
site = "Cu"
site_power = 3

[reaction.RWGS]
equation = "CO2 + H2 = CO + H2O"
law = "lhhw"
k = { A = "1.22e10 mol/(kg*s*bar)", Ea = "94765 J/mol" }
orders = { CO2 = 1 }
K = "10^(2.029 - 2073 K / T)"
site = "Cu"
```

Power-law and Eley–Rideal rates use the same building blocks. A free-form
expression is the escape hatch for anything else, and it gets the same
checks. It's reflux's one expression language (roadmap A9), used wherever an
equation is needed, not only in kinetics: parsed, never evaluated as text,
with its names bound, its units checked, and exact derivatives. The structured
forms build the same expressions, so a structured rate and the same rate typed
out render, evaluate and differentiate alike ([m9-plan.md](m9-plan.md)).

## Checking that the model is what you meant

`reflux kinetics check reactions.toml` runs the checks below before any
reactor uses the model; `--json check.json` writes its findings
([report-format.md](report-format.md)). `reflux kinetics explain` prints the
rendering and the factor table.

1. **Render it back.** Every rate is printed as a formula with the real
   species names (Unicode in the terminal, LaTeX for notebooks), exactly as
   reflux understood it, so you can hold it against the paper.
2. **Element balance.** Every equation must balance its elements, using the
   formulas in the component data.
3. **Units.** Every adsorption term must be dimensionless, given the stated
   pressure unit. The rate constant's units must turn the driving force into
   the stated rate unit. bar versus Pa errors are caught here.
4. **Thermodynamic consistency.** At an equilibrium composition from Gibbs
   minimisation (roadmap E6), every reversible rate is zero, and its sign
   always points toward equilibrium. Given a state, reflux brings the
   reactions to equilibrium from it and follows each rate along its own
   reaction to where it's zero. A rate that stops elsewhere is reported
   with where, as Q/K: a fitted K, a rate on partial pressures in a gas that
   isn't ideal, or a typed mistake, such as mole fractions without
   (p°/P)^Δn, each stops somewhere of its own. A reactor on such a rate
   heads for that point, not the flowsheet's equilibrium.
5. **Physical sanity (warnings).** Negative constants; an adsorption
   enthalpy that's positive (adsorption is normally exothermic, so K should
   fall with T); a negative activation energy; a species in an adsorption
   term that isn't in the component list.
6. **Factor table.** At a chosen (T, P, composition), print k(T), the
   driving force, each adsorption term, θ and r for every reaction. This
   shows at once which term dominates.
7. **Derivatives.** ∂r/∂aⱼ and ∂r/∂T are analytic. Stiff PFR integration
   and equation-oriented solving need them, and tests compare them with
   finite differences.

## Fitting parameters

Fitting LHHW constants to lab data is as common as using them, so it came
alongside them (roadmap H4, M8 steps 11 and 12): a `[fit.NAME]` in the
reactions file names the constants to fit, `k1.A`, `k1.Ea`, `K_E.dH`, and a
CSV file of rates with their units ([flowsheet-format.md](flowsheet-format.md#fits-format-3)).
`reflux fit` fits them by least squares on the tape's exact derivatives.

- k_ref and Eₐ are fitted around the data's mean temperature, which removes
  the strong correlation between A and Eₐ that makes plain Arrhenius fits
  ill-conditioned, and are reported back as the file writes them.
- Each fit reports its 95% intervals and the parameters' correlations, and
  writes the fitted constants back as file text. Over seeded synthetic data
  the intervals hold the true values 381 and 382 times in 400, against the
  380 they claim ([design.md](design.md#fitting)).

`testdata/m8_fit/ethylene.toml` fits an LHHW rate and a power law to 40
states, and matches SciPy's fit of the same data.

## How it maps onto V

As built in M9 ([kinetics/law.v](../kinetics/law.v)):

```v
// How a constant depends on T. Numbers stay as written, with their units,
// so that a rate renders as its paper prints it.
pub type TempFn = Arrhenius | Fixed | VantHoff | Written

pub struct Monomial {
	name   string   // names its K, as a definition
	k      TempFn
	powers []Power  // each a species, as written, and its exponent
}

pub struct Site {
	name   string
	symbol string     // names θ as a definition
	terms  []Monomial // θ = 1 + Σ terms
}

pub type RateLaw = EleyRideal | Expression | Lhhw | PowerLaw
```

A rate law is a sum type, because the module owns the list of forms. Each
form writes the expression a user would type, which `expr` parses, so every
rate, structured or typed out, is one tree, compiled onto one tape
(`kinetics.build`). A reactor takes the kinetics and the reactions it runs,
and doesn't care which form each one uses.

## Dependencies

- Rate evaluation, rendering, unit checks and the factor table need only
  component identities. They can be built any time after **M2**.
- Thermodynamic reversibility and the equilibrium check need ideal-gas Gibbs
  energies (M1, M2) and Gibbs minimisation (E6).
- Reactors (CSTR, PFR, packed bed) need the flowsheet (M4) and, for PFRs,
  an ODE integrator (B5).
