// The heat exchanger (M7 step 10, D17, criterion 12): ε–NTU's closed form
// on single-phase constant-Cp streams (mpmath's, tools/gen_m7_exchanger.py),
// every spec kind met, a condensing hot side, a temperature cross refused
// saying where, and the file's keys and refusals.
import columns.idealised
import components
import flowsheet
import json2
import math
import os
import thermo

fn constant_cp(cp f64) thermo.Fluid {
	// Two components that never condense (K = 1e6), each an ideal gas of
	// constant Cp: each side's H is linear in T.
	return thermo.new_phase_fluid(idealised.ConstK{
		comps: idealised.components(2)
		k:     [1e6, 1e6]
	}, idealised.gases(2, cp)) or { panic(err) }
}

fn field(c map[string]json2.Any, key string) json2.Any {
	return c[key] or { panic('no ${key}') }
}

// ε–NTU: an exchanger given its UA exchanges the closed form's duty, to
// 1e-9 of it, and given that duty or that approach, reports that UA. On
// lines the log-mean temperature difference is exact, so the zones change
// nothing. Measured 3.3e-13 at worst (the PH flashes' T).
fn test_epsilon_ntu() {
	raw := (json2.decode[json2.Any](os.read_file(os.join_path(@VMODROOT, 'testdata', 'm7_exchanger.json'))!)!).as_map()
	cp := field(raw, 'Cp').f64()
	fl := constant_cp(cp)
	t_hot := field(raw, 'T_hot_in').f64()
	t_cold := field(raw, 'T_cold_in').f64()
	mut worst := 0.0
	for a in field(raw, 'cases').as_array() {
		c := a.as_map()
		flow := if field(c, 'flow').str() == 'counter' {
			flowsheet.ExchangerFlow.counter
		} else {
			.co
		}
		hot := flowsheet.feed_tp(fl, [field(c, 'hot_flow').f64(), 0.0], t_hot, 1e5)!
		cold := flowsheet.feed_tp(fl, [0.0, field(c, 'cold_flow').f64()], t_cold, 1e5)!
		duty := field(c, 'duty').f64()
		at := '${field(c, 'flow').str()} ${field(c, 'hot_flow').f64()}/${field(c, 'cold_flow').f64()} NTU ${field(c, 'ntu').f64()}'
		by_ua := flowsheet.new_heat_exchanger('x',
			flow:  flow
			mode:  .ua
			value: field(c, 'UA').f64()
		)!.calculate(fl,
			[hot, cold])!
		r := by_ua.exchanger or { panic('no result') }
		e := math.abs(r.duty - duty) / duty
		assert e <= 1e-9, '${at}: ${r.duty} against ${duty}'
		worst = math.max(worst, e)
		assert math.abs(by_ua.outlets[0].t - field(c, 'T_hot_out').f64()) <= 1e-7, at
		assert math.abs(by_ua.outlets[1].t - field(c, 'T_cold_out').f64()) <= 1e-7, at
		assert math.abs(r.min_approach - field(c, 'min_approach').f64()) <= 1e-7, at
		// The same exchanger by its approach, and by its duty.
		by_approach := flowsheet.new_heat_exchanger('x',
			flow:  flow
			mode:  .min_approach
			value: field(c, 'min_approach').f64()
		)!.calculate(fl, [hot, cold])!
		ra := by_approach.exchanger or { panic('no result') }
		assert math.abs(ra.duty - duty) <= 1e-9 * duty, at
		by_duty := flowsheet.new_heat_exchanger('x', flow: flow, mode: .duty, value: duty)!.calculate(fl,
			[hot, cold])!
		rd := by_duty.exchanger or { panic('no result') }
		assert math.abs(rd.ua - field(c, 'UA').f64()) <= 1e-9 * rd.ua, at
	}
	assert worst > 0.0
}

fn pr_fluid(names []string) thermo.Fluid {
	db := components.load_default() or { panic(err) }
	return db.fluid(.pr, names) or { panic(err) }
}

// Every spec kind, on two liquids by PR: each met, the duty the same from
// both sides, the outlets at their pressures.
fn test_every_spec_kind() {
	fl := pr_fluid(['n-octane', 'n-heptane'])
	hot := flowsheet.feed_tp(fl, [10.0, 0.0], 420.0, 5e5)!
	cold := flowsheet.feed_tp(fl, [0.0, 15.0], 300.0, 5e5)!
	specs := {
		flowsheet.ExchangerMode.hot_outlet_t: 340.0
		.cold_outlet_t:                       360.0
		.duty:                                1e5
		.min_approach:                        15.0
		.ua:                                  3000.0
	}
	for mode, value in specs {
		x := flowsheet.new_heat_exchanger('x',
			mode:      mode
			value:     value
			hot_drop:  2e4
			cold_drop: 1e4
		)!
		o := x.calculate(fl, [hot, cold])!
		r := o.exchanger or { panic('no result') }
		got := match mode {
			.hot_outlet_t { o.outlets[0].t }
			.cold_outlet_t { o.outlets[1].t }
			.duty { r.duty }
			.min_approach { r.min_approach }
			.ua { r.ua }
		}
		assert math.abs(got - value) <= 1e-8 * value, '${mode}: ${got} against ${value}'
		qh := hot.total() * (hot.h - o.outlets[0].h)
		qc := cold.total() * (o.outlets[1].h - cold.h)
		assert math.abs(qh - r.duty) <= 1e-9 * r.duty && math.abs(qc - r.duty) <= 1e-9 * r.duty, '${mode}'
		assert o.outlets[0].p == 4.8e5 && o.outlets[1].p == 4.9e5
		assert r.min_approach > 0.0
	}
}

// A condensing hot side: steam at 400 K and 1.5 bar condensed and
// subcooled by cold water. The hot curve has its dew and bubble points
// among its points, and between them a plateau; the answer has no cross,
// and its UA by zones gives the same duty back.
fn test_a_condensing_hot_side() {
	fl := pr_fluid(['water'])
	hot := flowsheet.feed_tp(fl, [1.0], 400.0, 1.5e5)!
	cold := flowsheet.feed_tp(fl, [10.0], 300.0, 3e5)!
	o := flowsheet.new_heat_exchanger('x', mode: .hot_outlet_t, value: 360.0)!.calculate(fl,
		[hot, cold])!
	r := o.exchanger or { panic('no result') }
	assert o.outlets[0].beta == 0.0 && math.abs(o.outlets[0].t - 360.0) <= 1e-8
	// The plateau: two points at one T, the duty between them most of it.
	mut flat := 0.0
	for k in 0 .. r.points.len - 1 {
		if math.abs(r.points[k + 1].t_hot - r.points[k].t_hot) <= 1e-6 {
			flat += r.points[k + 1].duty - r.points[k].duty
		}
	}
	assert flat > 0.8 * r.duty, '${flat} of ${r.duty}'
	back := flowsheet.new_heat_exchanger('x', mode: .ua, value: r.ua)!.calculate(fl, [
		hot,
		cold,
	])!
	rb := back.exchanger or { panic('no result') }
	assert math.abs(rb.duty - r.duty) <= 1e-8 * r.duty
}

// A cross inside the exchanger, which both ends miss: steam condensing at
// 385 K against water heated to 392 K. Each end has the hot side hotter,
// but where the steam starts to condense the water is already hotter than
// it. Refused, saying where.
fn test_a_cross_is_refused_saying_where() {
	fl := pr_fluid(['water'])
	hot := flowsheet.feed_tp(fl, [2.0], 400.0, 1.5e5)!
	cold := flowsheet.feed_tp(fl, [10.0], 300.0, 3e5)!
	x := flowsheet.new_heat_exchanger('x', mode: .cold_outlet_t, value: 392.0)!
	x.calculate(fl, [hot, cold]) or {
		assert err is flowsheet.FlowsheetError
		assert err.msg().contains('its temperatures cross inside it, at '), err.msg()
		assert err.msg().contains('% of the duty from the hot inlet'), err.msg()
		return
	}
	assert false, 'a cross was taken'
}

const exchanger_file = 'format = 6

[components]
names = ["n-octane", "n-heptane"]

[model]
equation = "PR"

[feed.hot]
T = "420 K"
P = "5 bar"
flow = "10 mol/s"
mole_fractions = { n-octane = 1, n-heptane = 0 }

[feed.cold]
T = "300 K"
P = "5 bar"
flow = "15 mol/s"
mole_fractions = { n-octane = 0, n-heptane = 1 }

[unit.x]
type = "heat_exchanger"
hot_in = "hot"
cold_in = "cold"
hot_out = "hot out"
cold_out = "cold out"
flow = "counter"
UA = "3 kW/K"
hot_pressure_drop = "0.2 bar"
cold_pressure_drop = "0.1 bar"
'

fn refused(t string) string {
	flowsheet.load_text(t) or { return err.msg() }
	return 'loaded'
}

// The exchanger from a file: its keys, the report's exchanger, and what it
// refuses.
fn test_from_a_file() {
	l := flowsheet.load_text(exchanger_file)!
	sol := l.solve()!
	assert sol.balance.energy <= 1e-12, '${sol.balance}'
	r := l.report(sol)
	x := r.units[0].exchanger or { panic('no exchanger in the report') }
	assert math.abs(x.ua - 3000.0) <= 1e-8 * 3000.0
	assert x.curves.len >= 25 && x.curves[0].duty == 0.0
	// Its keys, as report format 6 documents them.
	j := (json2.decode[json2.Any](r.json())!).as_map()
	unit := (j['units'] or { panic('') }).as_array()[0].as_map()
	xj := (unit['exchanger'] or { panic('') }).as_map()
	doc := documented()
	assert xj.keys() == doc['units[].exchanger']
	assert (xj['curves'] or { panic('') }).as_array()[0].as_map().keys() == doc['units[].exchanger.curves[]']
	assert refused(exchanger_file.replace('format = 6', 'format = 5')).contains('a heat exchanger needs format 6 (M7)')
	assert refused(exchanger_file.replace('UA = "3 kW/K"', 'UA = "3 kW/K"\nduty = "1 kW"')).contains('unit.x')
	assert refused(exchanger_file.replace('flow = "counter"', 'flow = "cross"')).contains("an exchanger's streams run counter or co")
	assert refused(exchanger_file.replace('UA = "3 kW/K"', 'UA = "3 kW"')).contains('unit.x.UA')
	// A measure must be finite.
	infinite := refused(exchanger_file.replace('UA = "3 kW/K"', 'UA = "(1/0) [kW/K]"'))
	assert infinite.contains('unit.x.UA: (1/0) [kW/K] is +inf'), infinite
}

// documented is each object's keys in docs/report-format.md, in order, by
// its path, as flowsheet/report_test.v reads them.
fn documented() map[string][]string {
	text := os.read_file(os.join_path(@VMODROOT, 'docs', 'report-format.md')) or { panic(err) }
	mut out := map[string][]string{}
	mut paths := []string{}
	for line in text.split_into_lines() {
		if line.starts_with('## ') {
			paths = []
		} else if line.starts_with('### ') {
			paths = []
			for i, part in line.split('`') {
				if i % 2 == 1 {
					paths << part
					out[part] = []
				}
			}
		} else if line.starts_with('| `') {
			for p in paths {
				out[p] << line.all_after('| `').all_before('`')
			}
		}
	}
	return out
}
