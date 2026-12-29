// M13 step 11's checks: a vessel's state from what it holds, started from another.
// Each answer is checked from scratch: its balance, what's held, equal fugacities
// and stable phases.
module flash_test

import components
import flash { Held, Hold }
import math
import numeric
import rand
import thermo

const in_uv = [Held.u, .v]!
const in_hp = [Held.h, .p]!
const in_tv = [Held.t, .v]!
const in_tp = [Held.t, .p]!

// Vessel is a fluid and the state it's to be found in.
struct Vessel {
	name string
	fl   thermo.Fluid
	z    []f64
	t    f64
	p    f64
	beta f64 = -1.0 // of a pure compound boiling
	held [][2]Held
}

fn (c Vessel) at(t f64, p f64) !flash.FlashResult {
	return if c.beta >= 0.0 {
		flash.tvf(c.fl.model, t, c.beta, c.z)
	} else {
		flash.pt(c.fl.model, t, p, c.z)
	}
}

// what is the whole's value of what's held, a mole of it.
fn what(fl thermo.Fluid, r flash.FlashResult, held Held) f64 {
	mut out := 0.0
	for ph in r.phases {
		pr := fl.props(ph.state)
		out += ph.fraction * match held {
			.h { pr.h }
			.u { pr.h - r.p * ph.state.v }
			.v { ph.state.v }
			else { 0.0 }
		}
	}
	return match held {
		.t { r.t }
		.p { r.p }
		else { out }
	}
}

fn hold_of(fl thermo.Fluid, r flash.FlashResult, held [2]Held, total f64) Hold {
	by := fn [fl, r, total] (h Held) f64 {
		return what(fl, r, h) * if h in [.t, .p] { 1.0 } else { total }
	}
	return Hold{r.z.map(it * total), held, by(held[0]), by(held[1])}
}

// check_held is the claim, from scratch.
fn check_held(name string, fl thermo.Fluid, r flash.FlashResult, h Hold, tol f64) ! {
	total := numeric.sum(h.n)
	for q, want in [h.first, h.second] {
		held := h.held[q]
		got := what(fl, r, held) * if held in [.t, .p] { 1.0 } else { total }
		size := if held in [.h, .u] { total * thermo.r_gas * r.t } else { want }
		assert math.abs(got - want) <= tol * size, '${name}: ${held} ${got} for ${want}'
	}
	for i, n in h.n {
		mut has := 0.0
		for ph in r.phases {
			has += ph.fraction * ph.state.n[i]
		}
		assert math.abs(has - n / total) <= 1e-13, '${name}: component ${i} ${has} for ${n / total}'
	}
	for k, ph in r.phases {
		assert ph.fraction > 0.0, name
		for i, x in ph.state.n {
			if x == 0.0 {
				continue
			}
			one := r.phases[0].state
			gap := math.log(x) + ph.state.ln_phi[i] - math.log(one.n[i]) - one.ln_phi[i]
			// IF97's line is its own equation's, its phases' ln f apart by as much
			// as it says.
			m := fl.model
			most := if m is thermo.Saturates { m.saturation_gap() } else { tol }
			assert math.abs(gap) <= most, '${name}: phase ${k}, component ${i} off by ${gap}'
		}
		if h.n.len > 1 {
			s := flash.stability(fl.model, r.t, r.p, ph.state.n)!
			assert s.stable, '${name}: phase ${k} is unstable'
		}
	}
	if r.phases.len == 1 {
		alone := flash.pt(fl.model, r.t, r.p, r.z)!
		assert alone.phases.len == 1 && math.abs(alone.phases[0].state.v / r.phases[0].state.v - 1.0) <= 1e-9, name
	}
}

fn vessels() ![]Vessel {
	db := components.load_default()!
	c3c4 := db.fluid(.pr, ['propane', 'n-butane'])!
	uv := [in_uv]
	return [
		Vessel{'NRTL, narrow boiling', db.gamma_phi(['ethanol', 'water'])!.fluid, [
			0.3,
			0.7,
		], 355.0, 1.013e5, -1.0, [in_uv, in_hp, in_tv]},
		Vessel{'pure propane boiling', db.fluid(.pr, ['propane'])!, [1.0], 298.15, 9e5, 0.4, [
			in_uv,
			in_hp,
			in_tv,
		]},
		Vessel{'nearly full of liquid', c3c4, [0.5, 0.5], 298.15, 5.74e5, -1.0, [
			in_uv,
			in_hp,
			in_tv,
		]},
		Vessel{'full of liquid', c3c4, [0.5, 0.5], 298.15, 1.5e6, -1.0, [in_uv, in_hp, in_tv, in_tp]},
		Vessel{'CPA split', db.cpa(['methanol', 'water'])!.fluid, [0.4, 0.6], 350.0, 1e5, -1.0, uv},
		Vessel{'three phases', db.fluid(.pr, ['methane', 'n-hexane', 'water'])!, [0.3, 0.3, 0.4], 300.0, 10e5, -1.0, [
			in_uv,
			in_hp,
			in_tv,
		]},
		Vessel{'a gas', db.fluid(.pr, ['methane', 'ethane'])!, [0.8, 0.2], 300.0, 20e5, -1.0, [
			in_uv,
			in_hp,
			in_tv,
			in_tp,
		]},
		Vessel{'none of one of them', db.fluid(.pr, ['propane', 'ethane', 'n-butane'])!, [0.5,
			0.0, 0.5], 298.15, 5e5, -1.0, uv},
		Vessel{'steam by IF97', db.if97('water')!.fluid, [1.0], 450.0, 0.0, 0.3, [in_hp]},
		Vessel{'water by IAPWS-95', db.iapws95('water')!.fluid, [1.0], 450.0, 0.0, 0.3, uv},
	]
}

// What a vessel held a little while ago, up to 10 K and 20% of P away and in whatever
// phases, finds what it holds now: the state a flash at its T and P gives.
fn test_a_state_from_another() {
	mut most := 0
	for c in vessels()! {
		now := c.at(c.t, c.p)!
		for off in [-10.0, -1.0, -0.1, 0.1, 1.0, 10.0] {
			was := c.at(c.t + off, c.p * (1.0 + 0.02 * off))!
			for held in c.held {
				name := '${c.name}, ${held}, from ${off} K'
				h := hold_of(c.fl, now, held, 250.0)
				r := was.holding(c.fl, h) or {
					assert false, '${name}: ${err.msg()}'
					continue
				}
				check_held(name, c.fl, r, h, 1e-9)!
				assert r.phases.map(it.label) == now.phases.map(it.label), name
				assert math.abs(r.t - now.t) <= 1e-8 * now.t && math.abs(r.p / now.p - 1.0) <= 1e-7, '${name}: ${r.t - now.t} K, ${r.p / now.p - 1.0}'
				if r.iterations > most {
					most = r.iterations
				}
			}
		}
	}
	println('Newton steps, at most: ${most}')
	assert most <= 14
}

// Three hundred random mixtures, each from another at random: a gas, a liquid, or both.
fn test_random_vessels() {
	db := components.load_default()!
	fl := db.fluid(.pr, ['methane', 'propane', 'n-pentane', 'n-octane'])!
	mut rng := rand.new_default(seed_: [u32(11), 2])
	mut split, mut found := 0, 0
	for k in 0 .. 300 {
		z := []f64{len: 4, init: rng.f64_in_range(0.01, 1.0)! + 0 * index}
		t := rng.f64_in_range(220.0, 520.0)!
		p := math.exp(rng.f64_in_range(math.log(1e5), math.log(1e7))!)
		now := flash.pt(fl.model, t, p, z)!
		was := flash.pt(fl.model, t + rng.f64_in_range(-15.0, 15.0)!, p * rng.f64_in_range(0.8, 1.25)!,
			z.map(it * rng.f64_in_range(0.9, 1.1)!))!
		for held in [in_uv, in_hp] {
			h := hold_of(fl, now, held, 10.0)
			r := was.holding(fl, h) or {
				println('${k} at ${t} K, ${p} Pa, ${held}: ${err.msg()}')
				continue
			}
			found++
			check_held('${k} ${held}', fl, r, h, 1e-9)!
			assert math.abs(r.t - now.t) <= 1e-7 * now.t && r.phases.len == now.phases.len, '${k} ${held}'
		}
		if now.phases.len > 1 {
			split++
		}
	}
	println('${found} of 600 found, ${split} mixtures split')
	assert split > 60 && found == 600
}

// Two hundred, each from any other, hundreds of kelvins and a hundred times the pressure
// away: a run never asks for so much, but a vessel's own start may.
fn test_random_vessels_from_afar() {
	db := components.load_default()!
	fl := db.fluid(.pr, ['methane', 'propane', 'n-pentane', 'n-octane'])!
	mut rng := rand.new_default(seed_: [u32(5), 8])
	mut found, mut most := 0, 0
	mut why := []string{}
	for k in 0 .. 200 {
		z := []f64{len: 4, init: rng.f64_in_range(0.01, 1.0)! + 0 * index}
		mut ends := []flash.FlashResult{}
		for _ in 0 .. 2 {
			t := rng.f64_in_range(180.0, 700.0)!
			ends << flash.pt(fl.model, t, math.exp(rng.f64_in_range(math.log(1e5), math.log(1e7))!), z)!
		}
		h := hold_of(fl, ends[1], in_uv, 10.0)
		r := ends[0].holding(fl, h) or {
			why << '${k}, ${ends[0].t:.0f} to ${ends[1].t:.0f} K: ${err.msg()}'
			continue
		}
		found++
		most = math.max(most, r.iterations)
		check_held('${k}', fl, r, h, 1e-9)!
		assert math.abs(r.t - ends[1].t) <= 1e-7 * r.t, '${k}'
	}
	println('from afar: ${found} of 200 found, in at most ${most} steps')
	for x in why {
		println(x)
	}
	// The rest are refused, none answered wrongly: a number that can only grow (163
	// where the second start was two phases of one composition). At state 51 Newton
	// meets a matrix singular to rounding, so the compiler decides: 196 by Windows'
	// tcc, 195 on Linux and by Windows' gcc.
	assert found >= 195
}

// A closed vessel heated and cooled in steps: its phases go and come back, and it ends
// where it began.
fn there_and_back(name string, fl thermo.Fluid, first flash.FlashResult, du f64, points int) ![]int {
	total := 10.0
	begin := hold_of(fl, first, in_uv, total)
	mut r := first
	mut lens := []int{}
	mut up := []flash.FlashResult{}
	for i in 0 .. 2 * points + 1 {
		j := if i <= points { i } else { 2 * points - i }
		h := Hold{
			...begin
			first: begin.first + du * f64(j) / f64(points) * total
		}
		r = r.holding(fl, h) or {
			assert false, '${name}, step ${i}: ${err.msg()}'
			return lens
		}
		check_held('${name}, step ${i}', fl, r, h, 1e-9)!
		if lens.len == 0 || lens.last() != r.phases.len {
			lens << r.phases.len
		}
		if i <= points {
			up << r
		} else {
			assert math.abs(r.t - up[j].t) <= 1e-7 * r.t, '${name}, step ${i}: ${r.t} K up, ${up[j].t} down'
			assert math.abs(r.p / up[j].p - 1.0) <= 1e-6, '${name}, step ${i}'
		}
	}
	return lens
}

fn test_phases_that_go_and_come_back() {
	db := components.load_default()!
	// Mostly liquid, it swells until it fills the vessel, and P leaps.
	c3c4 := db.fluid(.pr, ['propane', 'n-butane'])!
	full := flash.tvf(c3c4.model, 298.15, 0.002, [0.5, 0.5])!
	filling := there_and_back('filling', c3c4, full, 8000.0, 80)!
	assert filling == [2, 1, 2], '${filling}'
	// Mostly gas, its liquid boils away.
	thin := flash.tvf(c3c4.model, 298.15, 0.9, [0.5, 0.5])!
	assert there_and_back('drying', c3c4, thin, 6000.0, 60)! == [2, 1, 2]
	pure := db.fluid(.pr, ['propane'])!
	boiling := flash.tvf(pure.model, 298.15, 0.5, [1.0])!
	assert there_and_back('propane', pure, boiling, 14000.0, 60)! == [2, 1, 2]
	// Two compounds in three phases: at one T for each P, and in a vessel at many.
	wet := db.gamma_phi(['water', '1-butanol'])!.fluid
	three := heteroazeotrope(wet)!
	butanol := there_and_back('water and 1-butanol', wet, three, 30000.0, 60)!
	assert butanol == [3, 2, 1, 2, 3], '${butanol}'
}

// heteroazeotrope is water and 1-butanol in three phases at 1 atm, 2 mol of vapour over 0.6
// of the organic liquid and 3 of the aqueous one.
fn heteroazeotrope(fl thermo.Fluid) !flash.FlashResult {
	cold := flash.pt(fl.model, 360.0, 101325.0, [0.8, 0.2])!
	r := flash.ph(fl, 101325.0, what(fl, cold, .h) + 1.2e4, [0.8, 0.2])!
	assert r.phases.len == 3
	amounts := [2.0, 0.6, 3.0]
	mut z := [0.0, 0.0]
	for k, ph in r.phases {
		for i, x in ph.state.n {
			z[i] += amounts[k] * x / 5.6
		}
	}
	return flash.FlashResult{
		...r
		z:      z
		phases: []flash.Phase{len: 3, init: flash.Phase{
			...r.phases[index]
			fraction: amounts[index] / 5.6
		}}
	}
}

// Its derivatives are the flash's own, for a state found so as for any other.
fn test_its_derivatives() {
	db := components.load_default()!
	fl := db.fluid(.pr, ['propane', 'n-butane'])!
	was := flash.tvf(fl.model, 300.0, 0.4, [0.5, 0.5])!
	h := hold_of(fl, flash.tvf(fl.model, 305.0, 0.5, [0.5, 0.5])!, in_uv, 40.0)
	r := was.holding(fl, h)!
	g := r.tangents(fl, 40.0, in_uv, flash.Moves{[1.0, 0.0, 0.0, 0.0], [0.0, 1.0], [
		0.0,
		0.0,
	]})!
	for j, step in [1e-3, 5.0] {
		mut ends := []flash.FlashResult{}
		for sign in [1.0, -1.0] {
			ends << r.holding(fl, Hold{
				...h
				n:     if j == 0 { [h.n[0] + sign * step, h.n[1]] } else { h.n }
				first: if j == 1 { h.first + sign * step } else { h.first }
			})!
		}
		assert math.abs((ends[0].t - ends[1].t) / (2.0 * step) / g.t[j] - 1.0) <= 1e-6, '${j}'
		assert math.abs((ends[0].p - ends[1].p) / (2.0 * step) / g.p[j] - 1.0) <= 1e-6, '${j}'
	}
}

fn test_what_it_refuses() {
	db := components.load_default()!
	fl := db.fluid(.pr, ['propane', 'n-butane'])!
	r := flash.pt(fl.model, 300.0, 1e5, [0.5, 0.5])!
	for h, why in {
		'three':    Hold{[1.0, 1.0, 1.0], in_uv, 1.0, 1.0}
		'negative': Hold{[1.0, -1.0], in_uv, 1.0, 1.0}
		'nothing':  Hold{[0.0, 0.0], in_uv, 1.0, 1.0}
		'beta':     Hold{[1.0, 1.0], [Held.beta, .v]!, 1.0, 1.0}
		'swapped':  Hold{[1.0, 1.0], [Held.v, .u]!, 1.0, 1.0}
		'volume':   Hold{[1.0, 1.0], in_uv, 1.0, 0.0}
		'nan':      Hold{[1.0, 1.0], in_uv, math.nan(), 1.0}
	} {
		if _ := r.holding(fl, why) {
			assert false, 'given an answer: ${h}'
		} else {
			assert err is flash.FlashError && (err as flash.FlashError).kind == .bad_input, '${h}: ${err.msg()}'
		}
	}
	// Less volume than the molecules themselves take has no state.
	if _ := r.holding(fl, Hold{[1.0, 1.0], in_uv, 0.0, 1e-6}) {
		assert false, 'a state in no room'
	} else {
		assert err is flash.FlashError, err.msg()
	}
	// A liquid whose model can't be compressed has one volume at each T, so
	// what it holds must be that volume's: its T comes from it.
	wine := db.gamma_phi(['ethanol', 'water'])!.fluid
	cold := flash.pt(wine.model, 300.0, 2e5, [0.5, 0.5])!
	h := hold_of(wine, flash.pt(wine.model, 310.0, 2e5, [0.5, 0.5])!, in_uv, 1.0)
	full := cold.holding(wine, h)!
	check_held('full of what has one volume', wine, full, h, 1e-9)!
	assert math.abs(full.t - 310.0) <= 1e-7
}
