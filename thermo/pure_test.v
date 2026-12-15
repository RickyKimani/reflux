// thermo.pure_of (M12 step 14): one compound of a model alone, the others
// absent. External, as cubic_test.v.
import math
import thermo { Component }

// Smith, Van Ness & Abbott, Table B.1.
const butane = Component{
	name:  'n-butane'
	tc:    425.1
	pc:    37.96e5
	omega: 0.200
	mw:    0.058123
}

const methane = Component{
	name:  'methane'
	tc:    190.6
	pc:    45.99e5
	omega: 0.012
	mw:    0.016043
}

fn close(a f64, b f64, rel f64) bool {
	return math.abs(a - b) <= rel * math.max(math.abs(a), math.abs(b))
}

// Each compound of a PR mixture alone is the cubic of that compound alone,
// with its own α: F and every derivative within the rounding of the mixing
// sums (a zero mole number's terms add exact zeros; the mixture's √(aᵢaⱼ)
// and (1 − kᵢⱼ) come in only through those), and so is its vapour pressure.
fn test_a_compound_of_a_mixture_is_that_compound_alone() {
	alphas := [thermo.soave_pr(methane.omega), thermo.prsv(butane.omega, 0.04)]
	mix := thermo.new_cubic(.pr, [methane, butane], kij: [0.0, 0.02, 0.02, 0.0], alphas: alphas)!
	for j, c in [methane, butane] {
		alone := thermo.new_cubic(.pr, [c], alphas: [alphas[j]])!
		p := thermo.pure_of(mix, j)!
		assert p.components().map(it.name) == [c.name]
		n := [1.7]
		assert close(p.min_volume(n), alone.min_volume(n), 1e-15)
		t := 0.8 * c.tc
		for v in [8e-5, 3e-4, 2e-2] {
			got := p.residual2(t, v * n[0], n)
			want := alone.residual2(t, v * n[0], n)
			for k, pair in [[got.f, want.f], [got.f_v, want.f_v], [got.f_vv, want.f_vv],
				[got.f_t, want.f_t], [got.f_n[0], want.f_n[0]], [got.f_tt, want.f_tt],
				[got.f_tv, want.f_tv], [got.f_vn[0], want.f_vn[0]], [got.f_tn[0], want.f_tn[0]],
				[got.f_nn[0], want.f_nn[0]]] {
				assert close(pair[0], pair[1], 1e-14), '${c.name} ${v} ${k}: ${pair}'
			}
			assert got.f_n.len == 1 && got.f_vn.len == 1 && got.f_nn.len == 1
			vf := p.volume_function(t, n)
			assert close(vf.at(v * n[0]).f_v, want.f_v, 1e-14)
			assert close(vf.residual(v * n[0]).f_n[0], want.f_n[0], 1e-14)
		}
		// Psat by successive substitution: within the solver's own tolerance.
		got := thermo.saturation_pressure(p, 0.7 * c.tc)!
		want := thermo.saturation_pressure(alone, 0.7 * c.tc)!
		assert close(got, want, 1e-9), '${got} ${want}'
	}
}

// A pure model is its own compound; a compound out of range is refused.
fn test_a_pure_model_is_itself() {
	alone := thermo.new_cubic(.srk, [butane])!
	p := thermo.pure_of(alone, 0)!
	assert p is thermo.Cubic
	mix := thermo.new_cubic(.srk, [methane, butane])!
	for j in [-1, 2] {
		thermo.pure_of(mix, j) or {
			assert err.msg() == 'compound ${j} of 2'
			continue
		}
		assert false, 'compound ${j} taken'
	}
}

// Limited is a cubic with branch limits and a covolume at T of its own,
// each depending on every mole number, so that a compound alone must hand
// them the whole n: CPA's and PC-SAFT's floors, Wong–Sandler's B(T).
struct Limited {
	thermo.Cubic
}

fn (l Limited) branches(t f64, n []f64) thermo.BranchLimits {
	return thermo.BranchLimits{
		split:    1e-6 * t * (n[0] + 10.0 * n[1])
		no_state: t < 100.0 * (n[0] + 2.0 * n[1]) / (n[0] + n[1])
	}
}

fn (l Limited) min_volume_at(t f64, n []f64) f64 {
	return 1e-7 * t * (n[0] + 3.0 * n[1])
}

// A compound alone keeps its model's branch limits and covolume at T, taken
// at n with the others absent.
fn test_a_compound_alone_keeps_its_limits() {
	m := Limited{thermo.new_cubic(.pr, [methane, butane])!}
	p := thermo.pure_of(m, 1)!
	n := [2.0]
	// (Tested by `if`, not `assert p is`, which would smart-cast p for the
	// rest of the function.)
	if p is thermo.Branches {
		got := p.branches(300.0, n)
		assert got.split? == 1e-6 * 300.0 * 20.0
		assert !got.no_state
		assert p.branches(150.0, n).no_state
	} else {
		assert false, 'no branch limits'
	}
	pv := thermo.pure_of(m, 1)!
	assert thermo.min_volume_at(pv, 300.0, n) == 1e-7 * 300.0 * 6.0
	assert thermo.min_volume_at(pv, 300.0, n) != pv.min_volume(n)
	// A model without them has neither.
	q := thermo.pure_of(m.Cubic, 1)!
	if q is thermo.Branches {
		assert false, 'branch limits from a cubic'
	}
}
