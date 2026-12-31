module flash

import math
import numeric
import quantity
import thermo

// A PH or PS flash's invariant state (M12 step 15): k compounds in k + 1
// phases at a fixed P have no freedom left (the phase rule's F = k − (k + 1)
// + 1), so the state is at one T, where H and S jump as a pure compound's do
// at its Tsat (k = 1, `pure`). Water and 1-butanol's heteroazeotrope at
// 1 atm is one: two liquids and a vapour at 366.19 K, where an H between the
// two liquids' and the vapour–liquid split's is no PT flash's at any double
// T. The search's Brent then closes on T* to round-off with the balance
// off, and the answer is the three phases at T*, their fractions from the
// mass and energy balances, as `pure` takes β from the energy balance.
//
// Invariant is the system for T* and the phases' compositions. Its
// unknowns are ln xᵩ,ᵢ for each phase φ and present compound i, then ln T;
// its equations Σᵢ xᵩ,ᵢ = 1 for each phase, then ln xᵩ,ᵢ + ln φᵩ,ᵢ =
// ln x₀,ᵢ + ln φ₀,ᵢ for φ ≥ 1 and each i: (k + 1)·k + 1 of each.
struct Invariant {
	m       thermo.PhaseModel
	p       f64
	nc      int
	present []int
	np      int // phases: present.len + 1
}

// composition is phase q's mole fractions at v, normalised, and their sum
// before.
fn (s Invariant) composition(v []f64, q int) ([]f64, f64) {
	k := s.present.len
	mut x := []f64{len: s.nc}
	mut sum := 0.0
	for j, i in s.present {
		x[i] = math.exp(v[q * k + j])
		sum += x[i]
	}
	for i in s.present {
		x[i] /= sum
	}
	return x, sum
}

// eval makes Invariant a numeric.System. With n the phase's normalised
// composition, ln φ depends on x only through x/Σx, so ∂ln φᵢ/∂ln xₗ =
// xₗ·dn[i][l]/Σx (dn is n·∂ln φᵢ/∂nₗ, and Σₘ nₘ∂ln φᵢ/∂nₘ = 0).
fn (s Invariant) eval(v []f64, mut f []f64, mut jac []f64) ! {
	k := s.present.len
	n := s.np * k + 1
	t := math.exp(v[n - 1])
	if !(t >= state_t_min && t <= state_t_max) {
		return error('T left the range searched')
	}
	for e in 0 .. n * n {
		jac[e] = 0.0
	}
	mut xs := [][]f64{}
	mut sums := []f64{}
	mut lnphi := [][]f64{}
	mut ds := []thermo.LnPhiDerivs{}
	for q in 0 .. s.np {
		x, sum := s.composition(v, q)
		st := s.m.phase(t, s.p, x, .stable)!
		xs << x
		sums << sum
		lnphi << st.ln_phi
		ds << s.m.ln_phi_derivs(st)!
		f[q] = sum - 1.0
		for j in 0 .. k {
			jac[q * n + q * k + j] = math.exp(v[q * k + j])
		}
	}
	for q in 1 .. s.np {
		for j, i in s.present {
			row := s.np + (q - 1) * k + j
			f[row] = v[q * k + j] + lnphi[q][i] - v[j] - lnphi[0][i]
			for l, c in s.present {
				mut hq := xs[q][c] * ds[q].dn[i * s.nc + c]
				mut h0 := xs[0][c] * ds[0].dn[i * s.nc + c]
				if l == j {
					hq += 1.0
					h0 += 1.0
				}
				jac[row * n + q * k + l] = hq
				jac[row * n + l] = -h0
			}
			jac[row * n + n - 1] = t * (ds[q].dt[i] - ds[0].dt[i])
		}
	}
}

// same_phase says whether two phases' compositions are one phase's: two
// PT flashes either side of T* give it twice, a ulp of T apart.
fn same_phase(a []f64, b []f64) bool {
	for i in 0 .. a.len {
		if !(math.abs(a[i] - b[i]) <= 1e-6) {
			return false
		}
	}
	return true
}

// invariant is the answer at an invariant state, from the PT flashes at the
// ends of the bracket the search closed to round-off, lo and hi: their
// phases are the k + 1 phases' starts. An error says it isn't one: not k + 1
// distinct phases there, Newton not converging, T* outside the bracket, or
// a fraction from the balances not positive (the specification isn't inside
// the jump).
fn (s StateFlash) invariant(lo f64, hi f64, steps int) !FlashResult {
	k := s.present.len
	np := k + 1
	// D9 names three phases at most, and a pure compound's jump is `pure`'s.
	if k < 2 || np > 3 {
		return error('no invariant state of ${k} compounds')
	}
	m := s.fl.model
	nc := s.z.len
	mut starts := []thermo.State{}
	for t in [lo, hi] {
		r := s.flash_at(t, true)!
		for ph in r.phases {
			x := normalised(ph.state.n)
			mut seen := false
			for st in starts {
				if same_phase(st.n, x) {
					seen = true
				}
			}
			if !seen {
				starts << thermo.State{
					...ph.state
					n: x
				}
			}
		}
	}
	if starts.len != np {
		return error('${starts.len} phases either side of T, not ${np}')
	}
	mut v0 := []f64{}
	for st in starts {
		for i in s.present {
			if !(st.n[i] > 0.0) {
				return error('a phase without a compound')
			}
			v0 << math.log(st.n[i])
		}
	}
	v0 << math.log(lo)
	sys := Invariant{
		m:       m
		p:       s.p
		nc:      nc
		present: s.present
		np:      np
	}
	sol := numeric.newton(sys, v0, ftol: s.params.tol, max_iter: s.params.max_steps)!
	t := math.exp(sol.x[np * k])
	// T* is the T the search closed on.
	if !(t >= lo * (1.0 - 1e-9) && t <= hi * (1.0 + 1e-9)) {
		return error('T* = ${quantity.said(t, .temperature)} is outside the bracket from ${quantity.said(lo, .temperature)} to ${quantity.said(hi, .temperature)}')
	}
	// The phases from scratch, their fugacities equal to tol.
	mut states := []thermo.State{}
	for q in 0 .. np {
		x, _ := sys.composition(sol.x, q)
		states << m.phase(t, s.p, x, .stable)!
	}
	for q in 1 .. np {
		for i in s.present {
			gap := math.log(states[q].n[i]) + states[q].ln_phi[i] - math.log(states[0].n[i]) - states[0].ln_phi[i]
			if !(math.abs(gap) <= s.params.tol) {
				return error('the phases at T* differ in ln f by ${gap}')
			}
		}
	}
	// The fractions: Σ βᵩ xᵩ,ᵢ = zᵢ for each present i, Σ βᵩ hᵩ = h (or s),
	// scaled as the residual is.
	sc := s.scale(t)
	mut a := []f64{len: np * np}
	mut b := []f64{len: np}
	for j, i in s.present {
		for q in 0 .. np {
			a[j * np + q] = states[q].n[i]
		}
		b[j] = s.z[i]
	}
	for q in 0 .. np {
		a[k * np + q] = s.of(states[q]) / sc
	}
	b[k] = s.value / sc
	beta := numeric.lu_factor(a, np)!.solve(b)!
	for q in 0 .. np {
		if !(beta[q] > 0.0) {
			return error('fraction ${beta[q]} at T*: the specification is outside the jump')
		}
	}
	// The balances from scratch.
	mut e := 0.0
	for q in 0 .. np {
		e += beta[q] * s.of(states[q])
	}
	if !(math.abs(e - s.value) / sc <= s.params.etol) {
		return error('the energy balance at T* is off by ${(e - s.value) / sc}')
	}
	for i in s.present {
		mut zi := 0.0
		for q in 0 .. np {
			zi += beta[q] * states[q].n[i]
		}
		if !(math.abs(zi - s.z[i]) <= 1e-12) {
			return error('the mass balance at T* is off by ${zi - s.z[i]}')
		}
	}
	// With verify, each phase is stable with the others as trials, as a PT
	// flash's split is shown (pt.v's result).
	if s.params.verify {
		for q in 0 .. np {
			mut others := [][]f64{}
			for o in 0 .. np {
				if o != q {
					others << states[o].n
				}
			}
			check := stability(m, t, s.p, states[q].n,
				trials: others
				tol:    verify_tol(s.params.tol)
			)!
			if !check.stable {
				return error('a phase at T* is unstable')
			}
		}
	}
	return labelled(m, t, s.p, s.z, states, beta, .newton, steps + sol.iterations + 2,
		stability(m, t, s.p, s.z)!)
}
