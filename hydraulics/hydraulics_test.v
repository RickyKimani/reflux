// A pipe's formulas against `fluids` 1.3.1 and mpmath (tools/gen_m16_pipe.py, M16's
// criterion 6), and against what they have to be whoever writes them.
import hydraulics
import json2
import math
import os

fn fixture(key string) []map[string]json2.Any {
	raw := json2.decode[json2.Any](os.read_file(os.join_path(@VMODROOT, 'testdata', 'm16_pipe.json')) or {
		panic(err)
	}) or { panic(err) }
	all := raw.as_map()[key] or { panic('no ${key}') }
	return all.as_array().map(it.as_map())
}

fn num(c map[string]json2.Any, key string) f64 {
	return (c[key] or { panic('no ${key}') }).f64()
}

// Darcy's friction factor is Colebrook's root to rounding, and fluids' to its own.
fn test_friction_factor() {
	mut laminar := 0
	mut worst, mut theirs := 0.0, 0.0
	for c in fixture('friction') {
		re, rough := num(c, 'Re'), num(c, 'rough')
		got := hydraulics.friction_factor(re, rough)
		if 'colebrook' in c {
			worst = math.max(worst, math.abs(got / num(c, 'colebrook') - 1.0))
		} else {
			laminar++
			assert got == 64.0 / re
		}
		theirs = math.max(theirs, math.abs(got / num(c, 'fluids') - 1.0))
	}
	println('friction factor: ${worst:.1e} of its root by mpmath, ${theirs:.1e} of fluids')
	assert laminar == 18
	assert worst <= 2e-15
	assert theirs <= 1e-12
}

fn case_of(c map[string]json2.Any) hydraulics.TwoPhase {
	return hydraulics.TwoPhase{
		liquid_speed:     num(c, 'vl')
		gas_speed:        num(c, 'vg')
		liquid_density:   num(c, 'rhol')
		gas_density:      num(c, 'rhog')
		liquid_viscosity: num(c, 'mul')
		gas_viscosity:    num(c, 'mug')
		surface_tension:  num(c, 'sigma')
		pressure:         num(c, 'P')
		diameter:         num(c, 'D')
		rough:            num(c, 'rough')
		rise:             num(c, 'rise')
	}
}

// Beggs and Brill's pattern, holdup and gradient are fluids', every pattern going up,
// along and down, over the size of the two terms that may cancel.
fn test_beggs_and_brill() {
	mut worst := 0.0
	mut met := map[string]int{}
	for c in fixture('two_phase') {
		x := case_of(c)
		r := x.flow()
		at := '${c}'
		assert r.pattern.str() == (c['pattern'] or { '' }).str(), at
		assert !r.forced, at
		assert math.abs(r.holdup - num(c, 'holdup')) <= 1e-13, at
		size := r.friction + math.abs(r.weight)
		worst = math.max(worst, math.abs(r.friction + r.weight - num(c, 'dP')) / size)
		assert math.abs(r.surge - num(c, 'surge')) <= 1e-12, at
		whole := (r.friction + r.weight) / (1.0 - r.surge)
		off := math.abs(whole - num(c, 'dP_accelerating')) * (1.0 - r.surge) / size
		assert off <= 1e-12, at
		met['${r.pattern} ${x.rise}']++
	}
	println('Beggs and Brill: ${worst:.1e} of fluids, over ${met}')
	assert worst <= 1e-12
	assert met.len == 28
}

// Where the fit gives the liquid none of the pipe or more than all of it, it's held to
// what a pipe can hold, and says so.
fn test_a_share_no_pipe_can_hold() {
	mut none_, mut full := 0, 0
	for c in fixture('outside') {
		r := case_of(c).flow()
		assert r.forced
		assert r.holdup == if num(c, 'holdup') > 1.0 { 1.0 } else { 0.0 }
		assert math.is_finite(r.friction) && r.friction > 0.0 && math.is_finite(r.weight)
		if r.holdup == 1.0 {
			full++
			assert math.abs(r.weight - hydraulics.gravity * num(c, 'rise') * num(c, 'rhol')) <= 1e-9 * math.abs(r.weight)
		} else {
			none_++
			assert math.abs(r.weight - hydraulics.gravity * num(c, 'rise') * num(c, 'rhog')) <= 1e-9 * math.abs(r.weight)
		}
	}
	println('held at none ${none_} times, and at full ${full}')
	assert none_ > 0 && full > 0
}

// Each pattern ends where Beggs and Brill's four lines say, at Froude numbers worked out from
// the paper's formulas apart from reflux's.
fn test_where_each_pattern_ends() {
	for x in [
		Edge{0.005, 63.793440328, .segregated, .distributed},
		Edge{0.05, 1.5055599916, .segregated, .transition},
		Edge{0.05, 7.73704533686, .transition, .intermittent},
		Edge{0.05, 127.872166667, .intermittent, .distributed},
		Edge{0.45, 0.31871075197, .transition, .intermittent},
		Edge{0.45, 108.548565004, .intermittent, .distributed},
		Edge{0.6, 15.6238074948, .intermittent, .distributed},
		Edge{0.9, 1.01691341313, .intermittent, .distributed},
	] {
		assert flowing(x.share, x.froude * (1.0 - 1e-8)).flow().pattern == x.below, x.str()
		assert flowing(x.share, x.froude * (1.0 + 1e-8)).flow().pattern == x.above, x.str()
	}
}

struct Edge {
	share  f64
	froude f64
	below  hydraulics.Pattern
	above  hydraulics.Pattern
}

// flowing is an oil and a gas along a level pipe, the oil this share of their flow.
fn flowing(share f64, froude f64) hydraulics.TwoPhase {
	speed := math.sqrt(froude * hydraulics.gravity * 0.1)
	return hydraulics.TwoPhase{
		liquid_speed:     speed * share
		gas_speed:        speed * (1.0 - share)
		liquid_density:   800.0
		gas_density:      20.0
		liquid_viscosity: 5e-4
		gas_viscosity:    1.2e-5
		surface_tension:  0.02
		pressure:         2e6
		diameter:         0.1
	}
}

// S has a pole where next to no liquid flows and half the pipe is full of it, all but still
// and nearly critical. It's held at 7 there, as `fluids` holds it.
fn test_slip_is_held_at_its_pole() {
	x := hydraulics.TwoPhase{
		...flowing(0.5, 1.0)
		liquid_speed:    1.25e-7
		gas_speed:       1.6e-3
		surface_tension: 6e-6
		diameter:        9.0
		rise:            0.5
	}
	r := x.flow()
	y := x.liquid_speed / (x.liquid_speed + x.gas_speed) / (r.holdup * r.holdup)
	l := math.log(y)
	assert l / (-0.0523 + 3.182 * l - 0.8725 * l * l + 0.01853 * math.pow(l, 4)) > 7.5
	assert math.abs(math.log(r.factor / hydraulics.friction_factor(r.reynolds, 0.0)) - 7.0) <= 1e-12
}

// The friction is the flow's as one fluid times exp(S), and S joins its own line at both
// ends: ln 1 at y = 1, and near 1.2.
fn test_slips_line_joins() {
	base := hydraulics.TwoPhase{
		liquid_speed:     1.0
		gas_speed:        1.0
		liquid_density:   800.0
		gas_density:      20.0
		liquid_viscosity: 5e-4
		gas_viscosity:    1.2e-5
		surface_tension:  0.02
		pressure:         2e6
		diameter:         0.1
	}
	r := base.flow()
	one := hydraulics.friction_factor(r.reynolds, 0.0)
	y := 0.5 / (r.holdup * r.holdup)
	assert y > 1.0
	s := math.log(r.factor / one)
	l := math.log(y)
	want := if y < 1.2 {
		math.log(2.2 * y - 1.2)
	} else {
		l / (-0.0523 + 3.182 * l - 0.8725 * l * l + 0.01853 * math.pow(l, 4))
	}
	assert math.abs(s - want) <= 1e-13
}
