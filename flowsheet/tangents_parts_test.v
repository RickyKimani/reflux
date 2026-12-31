module flowsheet

// What unit_tangents_test.v doesn't reach (M13 steps 2 and 4): the feeds', a
// fraction alone, streams with no flow, the exchanger's own pieces, edges, and
// a unit with no derivatives of its own.
import components
import flash
import math
import os
import thermo

const test_db = components.load_default() or { panic(err) }

fn one_at(m int, at int) []f64 {
	mut out := []f64{len: m}
	out[at] = 1.0
	return out
}

fn of_text(text string) !Loaded {
	return load_text(text, db: test_db)!
}

// own_moving is a unit's inlets each moving by its own variables, in turn.
fn own_moving(fl thermo.Fluid, inlets []Stream, o Outcome, extra int) Moving {
	nc := o.outlets[0].flows.len
	own := inlets.len * (nc + 2)
	return Moving{
		fl:       fl
		inlets:   inlets
		outcome:  o
		m:        own + extra
		tangents: []Tangent{len: inlets.len, init: own_variables(nc, own + extra, index * (nc + 2))}
	}
}

const two_feeds = 'format = 9

[components]
names = ["methane", "propane", "n-pentane"]

[model]
equation = "PR"

[feed.wet]
T = "250 K"
P = "20 bar"
molar_flows = { methane = "5 mol/s", propane = "3 mol/s", n-pentane = "2 mol/s" }

[feed.warm]
T = "360 K"
P = "20 bar"
molar_flows = { methane = "5 mol/s", propane = "3 mol/s", n-pentane = "2 mol/s" }
'

const three_feeds = two_feeds + '
[feed.oil]
T = "250 K"
P = "10 bar"
molar_flows = { propane = "3 mol/s", n-pentane = "2 mol/s" }
'

// exchanger is a hot stream against a cold one, with pressure drops, by a
// spec.
fn exchanger(feeds string, spec string) !Loaded {
	return of_text(feeds + '
[unit.x]
type = "heat_exchanger"
hot_in = "warm"
cold_in = "wet"
hot_out = "cooled"
cold_out = "heated"
hot_pressure_drop = "0.4 bar"
cold_pressure_drop = "0.3 bar"
${spec}
')!
}

// An exchanger of a mixture, which boils and condenses over a range: with the
// inlets, the pressure drops and the spec all moved together, the duty that
// the derivatives give still meets the spec, to second order. A calculation of
// its searched specs takes seconds here, so it isn't differenced whole.
fn test_an_exchanger_of_a_mixture() {
	for spec in ['min_approach = "30 K"\nflow = "co"', 'UA = "2000 W/K"'] {
		l := exchanger(two_feeds, spec)!
		x := l.sheet.units[0].unit as HeatExchanger
		inlets := l.sheet.units[0].inlets.map(fn [l] (name string) Stream {
			return l.sheet.feeds.filter(it.name == name)[0].stream
		})
		o := x.calculate(l.fluid, inlets)!
		q := (o.exchanger or { panic('no duty') }).duty
		// Everything moves, no two alike, and the duty by about its own size.
		ways := [0.07, -0.04, 0.09, 0.05, -0.08]!
		mut ts := []Tangent{}
		mut paths := []Path{}
		for k, s in inlets {
			f := s.total()
			t := Tangent{
				n: []f64{len: 3, init: f * ways[(index + 2 * k) % 5]}
				p: [s.p * ways[(k + 3) % 5]]
				h: [f * thermo.r_gas * s.t * ways[(k + 1) % 5] * 10.0]
			}
			ts << t
			paths << Path{t.n, t.p[0], state_tangents(l.fluid, s, t)!.t[0], t.h[0], false}
		}
		keys := l.inputs_of('x')
		rows := keys.map(MovingInput{it, [it.value * 0.6]})
		g := l.unit_tangents(0, Moving{
			fl:       l.fluid
			inlets:   inlets
			outcome:  o
			m:        1
			tangents: ts
		}, rows)!
		dq := ts[0].h[0] - g.outlets[0].h[0]
		assert math.abs(g.outlets[1].h[0] - ts[1].h[0] - dq) <= 1e-9 * q
		e := 1e-4
		mut off := []f64{}
		for step in [e, -e] {
			y := HeatExchanger{
				...x
				value:     x.value * (1.0 + 0.6 * step)
				hot_drop:  x.hot_drop * (1.0 + 0.6 * step)
				cold_drop: x.cold_drop * (1.0 + 0.6 * step)
			}
			hot, cold := paths[0].moved(l.fluid, inlets[0], step)!, paths[1].moved(l.fluid,
				inlets[1], step)!
			c := y.curves(l.fluid, Sides{
				hot:    hot
				cold:   cold
				fh:     hot.total()
				fc:     cold.total()
				p_hot:  hot.p - y.hot_drop
				p_cold: cold.p - y.cold_drop
			}, q + step * dq)!
			least, _ := c.approach()
			off << (if y.mode == .ua { c.ua(q + step * dq) } else { least }) / y.value - 1.0
		}
		slope := (off[0] - off[1]) / (2.0 * e)
		println('${spec.replace('\n', ', ')}: the duty by ${dq / q:.3f}, the spec by ${slope:.1e}')
		assert math.abs(dq / q) > 0.1
		assert math.abs(slope) <= 1e-5
	}
}

// The log-mean's slopes, by the series and by the closed form, meet where one
// takes over from the other, and are 1/2 each where the two ends are alike.
fn test_the_log_mean() {
	for ratio in [math.exp(0.4999999), math.exp(0.5000001), math.exp(-0.4999999), math.exp(-0.5000001),
		1.0 + 1e-9, 1.0, 3.0, 0.01] {
		a, b := 20.0 * ratio, 20.0
		m, by_a, by_b := log_mean(a, b)
		// Homogeneous of degree one, and symmetric.
		assert math.abs(a * by_a + b * by_b - m) <= 4e-15 * m, '${ratio}'
		n, back_b, back_a := log_mean(b, a)
		assert math.abs(n - m) <= 4e-15 * m && math.abs(back_a - by_a) <= 1e-14
			&& math.abs(back_b - by_b) <= 1e-14
		h := 1e-3 * a
		up, _, _ := log_mean(a + h, b)
		down, _, _ := log_mean(a - h, b)
		assert math.abs((up - down) / (2.0 * h) - by_a) <= 1e-6 * by_a, '${ratio}'
	}
	_, by_a, by_b := log_mean(7.0, 7.0)
	assert by_a == 0.5 && by_b == 0.5
}

// By its parts: the fractions of a splitter one at a time, which it refuses
// in the file but whose derivatives are of each over their sum.
fn test_a_fraction_alone() {
	l := of_text(two_feeds + '
[unit.share]
type = "splitter"
in = "wet"
out = ["a", "b", "c"]
fractions = [0.2, 0.3, 0.5]
')!
	x := l.sheet.feeds[0].stream
	o := l.sheet.units[0].unit.calculate(l.fluid, [x])!
	keys := l.inputs_of('share')
	assert keys.map(it.path) == ['fractions[0]', 'fractions[1]', 'fractions[2]']
	g := l.unit_tangents(0, Moving{
		fl:       l.fluid
		inlets:   [x]
		outcome:  o
		m:        3
		tangents: [still(3, 3)]
	}, []MovingInput{len: 3, init: MovingInput{keys[index], one_at(3, index)}})!
	f := [0.2, 0.3, 0.5]
	for k in 0 .. 3 {
		for j in 0 .. 3 {
			df := if j == k { 1.0 - f[k] } else { -f[k] }
			for i in 0 .. 3 {
				assert math.abs(g.outlets[k].n[i * 3 + j] - df * x.flows[i]) <= 1e-15
			}
			assert math.abs(g.outlets[k].h[j] - df * x.total() * x.h) <= 1e-9
			assert g.outlets[k].p[j] == 0.0
		}
	}
}

// Every way of giving a feed, by differences of the feed remade.
fn test_feeds() {
	mut worst := 0.0
	flows := {
		'molar':         'molar_flows = { methane = "5 mol/s", propane = "3 mol/s", n-pentane = "2 mol/s" }'
		'mass':          'mass_flows = { methane = "80 g/s", propane = "130 g/s", n-pentane = "140 g/s" }'
		'mole in moles': 'mole_fractions = { methane = 0.5, propane = 0.3, n-pentane = 0.2 }\nflow = "10 mol/s"'
		'mole by mass':  'mole_fractions = { methane = 0.5, propane = 0.3, n-pentane = 0.2 }\nflow = "0.3 kg/s"'
		'mass by mass':  'mass_fractions = { methane = 0.25, propane = 0.35, n-pentane = 0.4 }\nflow = "0.3 kg/s"'
		'mass in moles': 'mass_fractions = { methane = 0.25, propane = 0.35, n-pentane = 0.4 }\nflow = "10 mol/s"'
	}
	states := {
		'T and P': 'T = "250 K"\nP = "20 bar"'
		'P and H': 'P = "20 bar"\nH = "-104 kJ/mol"'
		'T and β': 'T = "250 K"\nvapour_fraction = 0.4'
		'P and β': 'P = "20 bar"\nvapour_fraction = 0.4'
		'bubble':  'P = "20 bar"\nvapour_fraction = 0'
	}
	for basis, given in flows {
		for state, spec in states {
			if basis != 'molar' && state !in ['T and P', 'P and H'] {
				continue
			}
			l := of_text('format = 9

[components]
names = ["methane", "propane", "n-pentane"]

[model]
equation = "PR"

[feed.a]
${given}
${spec}
')!
			keys := l.inputs_of('a')
			m := keys.len
			s := l.sheet.feeds[0].stream
			g, notes := l.feed_tangent(0, m, []MovingInput{len: m, init: MovingInput{keys[index], one_at(m, index)}},
				true)!
			assert notes.len == if state == 'bubble' { 1 } else { 0 }, '${notes}'
			for j, key in keys {
				h := 1e-4 * if key.value == 0.0 { 1.0 } else { math.abs(key.value) }
				mut at := [][]f64{}
				// A fraction alone doesn't leave the rest adding up to 1, and
				// 0 can only rise.
				if basis.starts_with('m') && key.path.contains('fractions') {
					continue
				}
				for k in [1.0, -1.0, 0.5, -0.5] {
					x := if key.value == 0.0 { (k + 1.0) * h } else { key.value + k * h }
					y := l.with([key], [x])!.sheet.feeds[0].stream
					mut v := y.flows.clone()
					v << [y.p, y.total() * y.h]
					at << v
				}
				for r in 0 .. 5 {
					got := if r < 3 {
						g.n[r * m + j]
					} else if r == 3 {
						g.p[j]
					} else {
						g.h[j]
					}
					want := if key.value == 0.0 {
						// one side: 0, h/2, 3h/2 and 2h
						(at[3][r] - at[1][r]) / (0.5 * h) * 1.5 - (at[2][r] - at[1][r]) / (1.5 * h) * 0.5
					} else {
						(4.0 * (at[2][r] - at[3][r]) - 0.5 * (at[0][r] - at[1][r])) / (3.0 * h)
					}
					size := match r {
						3 { s.p }
						4 { s.total() * thermo.r_gas * s.t }
						else { s.total() }
					}
					by := if key.value == 0.0 { 1.0 } else { math.abs(key.value) }
					off := math.abs(got - want) * by / size
					if off > 1e-5 {
						println('${basis}, ${state}, ${key.path}, row ${r}: ${got} against ${want}')
					}
					worst = math.max(worst, off)
				}
			}
			// Every fraction and the flow together: in proportion, they'd
			// leave the feed as it is but for its flow.
			if given.contains('fractions') {
				mut together := []MovingInput{}
				for key in keys.filter(it.path.contains('fractions')) {
					together << MovingInput{key, [key.value]}
				}
				still_one, _ := l.feed_tangent(0, 1, together, false)!
				assert still_one.n.all(math.abs(it) <= 1e-14), '${basis}: ${still_one.n}'
			}
		}
	}
	println('feeds: ${worst:.1e}')
	assert worst <= 1e-6
}

// A feed's fractions, two of them moving against each other as they must in
// a file: by each basis and each unit of the flow.
fn test_a_feeds_fractions() {
	mut worst := 0.0
	for basis in ['mole_fractions', 'mass_fractions'] {
		for flow in ['10 mol/s', '0.3 kg/s'] {
			l := of_text('format = 9

[components]
names = ["methane", "propane", "n-pentane"]

[model]
equation = "PR"

[feed.a]
T = "250 K"
P = "20 bar"
${basis} = { methane = 0.5, propane = 0.3, n-pentane = 0.2 }
flow = "${flow}"
')!
			keys := l.inputs_of('a').filter(it.path.ends_with('methane') || it.path.ends_with('pentane'))
			assert keys.len == 2
			g, _ := l.feed_tangent(0, 1, [MovingInput{keys[0], [1.0]}, MovingInput{keys[1], [-1.0]}], false)!
			h := 1e-4
			up := l.with(keys, [0.5 + h, 0.2 - h])!.sheet.feeds[0].stream
			down := l.with(keys, [0.5 - h, 0.2 + h])!.sheet.feeds[0].stream
			for i in 0 .. 3 {
				worst = math.max(worst, math.abs(g.n[i] - (up.flows[i] - down.flows[i]) / (2.0 * h)) / up.total())
			}
			worst = math.max(worst, math.abs(g.h[0] - (up.total() * up.h - down.total() * down.h) / (2.0 * h)) / math.abs(up.total() * up.h))
		}
	}
	println('fractions: ${worst:.1e}')
	assert worst <= 1e-6
}

// An empty stream still has derivatives: what it would be as it began to
// flow. Each unit's are those of a small stream of the same.
fn test_an_empty_inlet() {
	l := of_text(three_feeds + '
[unit.cool]
type = "heater"
in = "wet"
out = "cooled"
outlet_T = "230 K"
pressure_drop = "1 bar"

[unit.press]
type = "compressor"
in = "warm"
out = "pressed"
delta_P = "5 bar"
efficiency = 0.7

[unit.part]
type = "component_separator"
in = "oil"
out = ["none", "all"]
fractions = { methane = 0.0 }
T = "280 K"
P = "5 bar"
')!
	for i, fed in [0, 1, 2] {
		u := l.sheet.units[i].unit
		full := l.sheet.feeds[fed].stream
		empty := Stream{
			...full
			flows: []f64{len: 3}
		}
		// Column 0: it begins to flow at its own composition; 1: its P.
		mut t := still(3, 2)
		for c in 0 .. 3 {
			t.n[c * 2] = full.flows[c]
		}
		t.h[0] = full.total() * full.h
		t.p[1] = 1.0
		g := l.unit_tangents(i, Moving{
			fl:       l.fluid
			inlets:   [empty]
			outcome:  u.calculate(l.fluid, [empty])!
			m:        2
			tangents: [t]
		}, [])!
		o := u.calculate(l.fluid, [full])!
		for k, s in o.outlets {
			for c in 0 .. 3 {
				assert math.abs(g.outlets[k].n[c * 2] - s.flows[c]) <= 1e-14
				assert g.outlets[k].n[c * 2 + 1] == 0.0
			}
			assert math.abs(g.outlets[k].h[0] - s.total() * s.h) <= 1e-9 * full.total() * 1e5
			assert g.outlets[k].h[1] == 0.0 && g.outlets[k].p[0] == 0.0
			assert g.outlets[k].p[1] == if i == 2 { 0.0 } else { 1.0 }
		}
		assert math.abs(g.energy[0][0] - o.energy[0].rate) <= 1e-9 * full.total() * 1e5
		assert g.energy[0][1] == 0.0
	}
	// Draining it is the same thing backwards, and half of it filling while
	// the rest drains is nothing it can do.
	mut both := still(3, 1)
	both.n = [1.0, -1.0, 0.0]
	u := l.sheet.units[0].unit
	empty := Stream{
		...l.sheet.feeds[0].stream
		flows: []f64{len: 3}
	}
	l.unit_tangents(0, Moving{
		fl:       l.fluid
		inlets:   [empty]
		outcome:  u.calculate(l.fluid, [empty])!
		m:        1
		tangents: [both]
	}, []) or {
		assert err.msg().contains('would take a flow below 0'), err.msg()
		return
	}
	assert false
}

// A separator's outlet that has nothing yet, as a component begins to go to
// it: that component's enthalpy at the outlet's T and P.
fn test_an_empty_outlet() {
	l := of_text(two_feeds + '
[unit.part]
type = "component_separator"
in = "wet"
out = ["none", "all"]
fractions = { methane = 0.0, propane = 0.0 }
T = "280 K"
P = "5 bar"
')!
	x := l.sheet.feeds[0].stream
	u := l.sheet.units[0].unit
	keys := l.inputs_of('part').filter(it.path == 'fractions.propane')
	g := l.unit_tangents(0, Moving{
		fl:       l.fluid
		inlets:   [x]
		outcome:  u.calculate(l.fluid, [x])!
		m:        1
		tangents: [still(3, 1)]
	}, [MovingInput{keys[0], [1.0]}])!
	want := feed_tp(l.fluid, [0.0, 3.0, 0.0], 280.0, 5e5)!
	assert g.outlets[0].n == [0.0, 3.0, 0.0] && g.outlets[1].n == [0.0, -3.0, 0.0]
	assert math.abs(g.outlets[0].h[0] - want.total() * want.h) <= 1e-6
}

// Where a derivative is one side's alone it says so (D7), if it's asked.
fn test_edges_are_noted() {
	l := of_text(two_feeds + '
[unit.join]
type = "mixer"
in = ["wet", "warm"]
out = "joined"

[unit.boil]
type = "heater"
in = "joined"
out = "boiled"
outlet_vapour_fraction = 0.0

[unit.drum]
type = "flash_drum"
in = "boiled"
vapour = "top"
liquid = "bottom"
duty = "0 W"
')!
	mut have := map[string]Stream{}
	for f in l.sheet.feeds {
		have[f.name] = f.stream
	}
	mut said := []string{}
	for i, p in l.sheet.units {
		inlets := p.inlets.map(have[it])
		o := p.unit.calculate(l.fluid, inlets)!
		at := own_moving(l.fluid, inlets, o, 0)
		assert l.unit_tangents(i, at, [])!.notes.filter(!it.contains('lowest pressure')) == []
		said << l.unit_tangents(i, Moving{
			...at
			edges: true
		}, [])!.notes.join('; ')
		for k, name in p.outlets {
			have[name] = o.outlets[k]
		}
	}
	// Two inlets at one pressure are a tie, which only what comes of both tells.
	assert said[0] == '', said[0]
	// Held at its bubble point, it stays there.
	assert said[1] == '', said[1]
	assert said[2].starts_with('it is at an edge: '), said[2]
	assert said[2].contains('just appearing at '), said[2]
	vf := l.inputs_of('boil').filter(it.path == 'outlet_vapour_fraction')
	x := have['joined']
	o := l.sheet.units[1].unit.calculate(l.fluid, [x])!
	g := l.unit_tangents(1, Moving{
		fl:       l.fluid
		inlets:   [x]
		outcome:  o
		m:        1
		tangents: [still(3, 1)]
	}, [MovingInput{vf[0], [1.0]}])!
	assert g.notes == ['its outlet has a vapour fraction of 0.0, which moves one way alone']
}

// Heats is a class standing in for a Python one: the heater's outlet_T.
struct Heats {}

fn (c Heats) names() []string {
	return ['heater']
}

fn (c Heats) run(_ string, call ExternalCall) !ExternalAnswer {
	inlet := call.inlets[0]
	return ExternalAnswer{
		outlets: [
			ExternalOutlet{
				flows: inlet.flows.clone()
				spec:  .pt
				a:     call.values[call.names.index('T')]
				b:     inlet.p
			},
		]
	}
}

// as_heaters is a file twice, its unit x the heater and the class.
fn as_heaters(feeds string, t string) !(Loaded, Loaded) {
	built := of_text(feeds + '
[unit.x]
type = "heater"
in = "a"
out = "b"
outlet_T = "${t}"
')!
	class := load_text(feeds + '
[unit.x]
type = "python"
class = "heater"
in = "a"
out = "b"
parameters = { T = "${t}" }
',
		db:      test_db
		classes: Heats{}
	)!
	return built, class
}

// by_both holds the class's derivatives by an inlet's columns and by its own
// parameter to the heater's exact ones: each within what it says its
// difference may be off by, and that no more than off of the heater's size.
// It gives what the class's say of themselves.
fn by_both(name string, built Loaded, class Loaded, x Stream, g Tangent, off f64) !UnitTangents {
	m := g.p.len + 1
	nc := x.flows.len
	mut wide := still(nc, m)
	for j in 0 .. m - 1 {
		for i in 0 .. nc {
			wide.n[i * m + j] = g.n[i * (m - 1) + j]
		}
		wide.p[j] = g.p[j]
		wide.h[j] = g.h[j]
	}
	mut both := []UnitTangents{}
	for l in [built, class] {
		o := l.sheet.units[0].unit.calculate(l.fluid, [x])!
		both << l.unit_tangents(0, Moving{
			fl:       l.fluid
			inlets:   [x]
			outcome:  o
			m:        m
			tangents: [wide]
		}, [MovingInput{l.inputs_of('x')[0], one_at(m, m - 1)}])!
	}
	exact, by_steps := both[0], both[1]
	assert exact.differenced == [] && exact.errors == [], name
	mut named := ['parameters.T']
	if g.n.any(it != 0.0) || g.p.any(it != 0.0) || g.h.any(it != 0.0) {
		named = ['the unit', 'parameters.T']
	}
	assert by_steps.differenced == named, name
	mut worst := 0.0
	power := x.total() * thermo.r_gas * x.t
	for j in 0 .. m {
		want := column_of(exact.outlets, exact.energy, j)
		got := column_of(by_steps.outlets, by_steps.energy, j)
		says := column_of(by_steps.errors, by_steps.energy_errors, j)
		// How far column j moves things, over their own size.
		moves := if j == m - 1 {
			1.0 / x.t
		} else {
			Path{
				n: []f64{len: nc, init: g.n[index * (m - 1) + j]}
				p: g.p[j]
				h: g.h[j]
			}.size_of(x, x.total())
		}
		for k, e in got {
			size := moves * if k < nc {
				x.total()
			} else if k == nc {
				x.p
			} else {
				power
			}
			// What the unit's own tolerance may add is always in it.
			assert k >= nc || moves == 0.0 || says[k] >= 2.9 * unit_tolerance / difference_step * size, "${name}, column ${j}, row ${k}: ± ${says[k]} is less than the unit's own"
			gap := math.abs(e - want[k])
			assert gap <= says[k] + 1e-13 * size, '${name}, column ${j}, row ${k}: ${e} ± ${says[k]} against ${want[k]}'
			assert says[k] <= off * size, '${name}, column ${j}, row ${k}: ± ${says[k]} on ${size}'
			worst = math.max(worst, gap / size)
		}
	}
	println('${name}: ${worst:.1e}; ${by_steps.notes}')
	return by_steps
}

const one_feed = two_feeds.all_before('[feed.warm]').replace('feed.wet', 'feed.a')

// A unit with no derivatives of its own, a Python one, is differenced alone,
// and says so, with its error's estimate (D5, criterion 4): along what moves,
// or along its inlet's own variables where there are more columns than those,
// or where one column fills one empty flow as it drains another.
fn test_a_unit_without_its_own() {
	built, class := as_heaters(one_feed, '230 K')!
	x := built.sheet.feeds[0].stream
	h := x.total() * x.h
	two := Tangent{
		n: [1.0, 0.0, 0.0, 2.0, 0.5, 0.0]
		p: [1e5, 0.0]
		h: [0.1 * h, 2e4]
	}
	assert by_both('two columns', built, class, x, two, 1e-3)!.notes == []
	mut many := still(3, 7)
	for j in 0 .. 7 {
		for i in 0 .. 3 {
			many.n[i * 7 + j] = 0.1 * f64((i + 2 * j) % 5 - 2)
		}
		many.p[j] = 1e4 * f64(j % 3)
		many.h[j] = 1e3 * f64(j - 3)
	}
	assert by_both('seven columns', built, class, x, many, 1e-3)!.notes == []

	lean, lean_class := as_heaters(one_feed.replace('propane = "3 mol/s", n-pentane = "2 mol/s"',
		'propane = "0 mol/s", n-pentane = "0 mol/s"'), '230 K')!
	y := lean.sheet.feeds[0].stream
	swap := Tangent{
		n: [0.0, 1.0, -1.0]
		p: [0.0]
		h: [0.0]
	}
	got := by_both('one for another', lean, lean_class, y, swap, 1e-2)!
	assert got.notes.len == 1 && got.notes[0].contains('of one side, from above'), '${got.notes}'
}

// Its inlet a drum's liquid, which boils if it warms at all, stays the liquid
// it is; and a pure compound that boils moves by its enthalpy, as its T
// can't.
fn test_inlets_at_an_edge() {
	built, class := as_heaters(one_feed, '230 K')!
	wet := built.sheet.feeds[0].stream
	drained := wet.result.phases.filter(it.label == .liquid)[0]
	liquid := phase_stream(built.fluid, drained.state.n, drained.state)
	one := Tangent{
		n: [0.1, 0.2, 0.0]
		p: [1e5]
		h: [2e3]
	}
	assert by_both('a boiling liquid', built, class, liquid, one, 1e-3)!.notes == []
	steam, steam_class := as_heaters('format = 9

[components]
names = ["water"]

[model]
equation = "IF97"

[feed.a]
P = "5 bar"
vapour_fraction = 0.4
molar_flows = { water = "10 mol/s" }
', '330 K')!
	y := steam.sheet.feeds[0].stream
	assert by_both('boiling water', steam, steam_class, y, Tangent{
		n: [1.0]
		p: [1e4]
		h: [y.h + 5e3]
	}, 1e-3)!.notes == []
}

// Within a step of its outlet's bubble point a difference keeps to the side
// that has its phases, and says so (D7).
fn test_a_difference_near_an_edge() {
	bubbling := of_text(one_feed + '
[unit.x]
type = "heater"
in = "a"
out = "b"
outlet_vapour_fraction = 0
')!
	x := bubbling.sheet.feeds[0].stream
	t := bubbling.sheet.units[0].unit.calculate(bubbling.fluid, [x])!.outlets[0].t
	for side, dt in {
		'above': 0.004
		'below': -0.004
	} {
		built, class := as_heaters(one_feed, '${t + dt} K')!
		g := by_both('just ${side} its bubble point', built, class, x, still(3, 1), 1e-2)!
		assert g.notes.len == 1, '${g.notes}'
		assert g.notes[0].starts_with('parameters.T: its differences are of one side, from ${side}: its phases change on the other'), g.notes[0]
	}
}

// A number that's 0 has no size to take a step by, so its difference is
// refused, not guessed at.
fn test_a_zero_has_no_step() {
	l := load_text(one_feed + '
[unit.x]
type = "python"
class = "heater"
in = "a"
out = "b"
parameters = { T = "230 K", spare = 0 }
',
		db:      test_db
		classes: Heats{}
	)!
	x := l.sheet.feeds[0].stream
	key := l.inputs_of('x').filter(it.path == 'parameters.spare')
	assert key.len == 1
	l.unit_tangents(0, Moving{
		fl:       l.fluid
		inlets:   [x]
		outcome:  l.sheet.units[0].unit.calculate(l.fluid, [x])!
		m:        1
		tangents: [still(3, 1)]
	}, [MovingInput{key[0], [1.0]}]) or {
		assert err.msg().contains('is 0 here, which gives its difference no step'), err.msg()
		return
	}
	assert false
}

// Two inlets at the lowest pressure: raised, one gives way to the other, so
// the outlet's is that of the one that moves least, whichever comes first. The
// unit says they're tied. In a recycle it's the one that moves least with that.
fn test_two_inlets_at_one_pressure() {
	l := of_text(two_feeds + '
[unit.join]
type = "mixer"
in = ["wet", "warm"]
out = "joined"
')!
	inlets := l.sheet.feeds.map(it.stream)
	o := l.sheet.units[0].unit.calculate(l.fluid, inlets)!
	for ps in [[0.0, 1.0], [1.0, 0.0], [-0.5, 3.0], [3.0, -0.5]] {
		mut ts := [still(3, 1), still(3, 1)]
		for k, p in ps {
			ts[k].p[0] = p
		}
		g := l.unit_tangents(0, Moving{
			fl:       l.fluid
			inlets:   inlets
			outcome:  o
			m:        1
			tangents: ts
		}, [])!
		assert g.tied == [0, 1]
		assert g.outlets[0].p[0] == if math.abs(ps[0]) < math.abs(ps[1]) { ps[0] } else { ps[1] }, '${ps}'
	}
}

// In a recycle, its own unknowns' columns come after what moves from outside:
// a feed that moves gives the pressure, not the tear it's tied with.
fn test_a_tie_in_a_recycle() {
	l := of_text(two_feeds + '
[unit.join]
type = "mixer"
in = ["wet", "warm"]
out = "joined"
')!
	inlets := l.sheet.feeds.map(it.stream)
	o := l.sheet.units[0].unit.calculate(l.fluid, inlets)!
	for tear in 0 .. 2 {
		mut ts := [still(3, 3), still(3, 3)]
		ts[1 - tear].p[0], ts[1 - tear].p[1] = 1.0, 5.0
		ts[tear].p[2] = 1.0
		g := l.unit_tangents(0, Moving{
			fl:       l.fluid
			inlets:   inlets
			outcome:  o
			m:        3
			loop:     2
			tears:    1
			tangents: ts
		}, [])!
		assert g.outlets[0].p == [1.0, 5.0, 0.0]
	}
}

// An empty inlet below the others would set the pressure once it flows, and is
// noted if it begins to.
fn test_an_empty_inlet_that_would_set_the_pressure() {
	l := of_text(three_feeds + '
[unit.join]
type = "mixer"
in = ["wet", "oil"]
out = "joined"
')!
	empty := Stream{
		...l.sheet.feeds[2].stream
		flows: []f64{len: 3}
	}
	inlets := [l.sheet.feeds[0].stream, empty]
	o := l.sheet.units[0].unit.calculate(l.fluid, inlets)!
	for begins in [true, false] {
		mut ts := [still(3, 1), still(3, 1)]
		if begins {
			ts[1].n[1] = 1.0
		} else {
			ts[1].p[0] = 1.0
		}
		notes := l.unit_tangents(0, Moving{
			fl:       l.fluid
			inlets:   inlets
			outcome:  o
			m:        1
			tangents: ts
		}, [])!.notes
		assert notes == if begins {
			['an empty inlet, at 10 bar, would set the pressure once it flows']
		} else {
			[]string{}
		}, '${notes}'
	}
}

// A drum's outlets put together again are the flash it made of its feed.
fn test_a_drums_flash_together() {
	l := of_text(two_feeds + '
[unit.drum]
type = "flash_drum"
in = "wet"
vapour = "top"
liquid = "bottom"
duty = "0 W"
')!
	x := l.sheet.feeds[0].stream
	r, total := together(l.sheet.units[0].unit.calculate(l.fluid, [x])!.outlets)
	assert math.abs(total - x.total()) <= 1e-14 * total && math.abs(r.beta - x.beta) <= 1e-9
	assert r.beta > 0.1 && r.beta < 0.9
	for ph in r.phases {
		if ph.label == .vapor {
			assert ph.fraction == r.beta
		}
	}
	for i, z in r.z {
		assert math.abs(z - x.flows[i] / x.total()) <= 1e-15
	}
}

// Each unit that says its outlet's or its feed's T says when that T is a
// phase's edge (D7).
fn test_every_outlet_at_an_edge() {
	l := of_text(two_feeds)!
	wet, warm := l.sheet.feeds[0].stream, l.sheet.feeds[1].stream
	dew := flash.pvf(l.fluid.model, 20e5, 1.0, wet.flows)!.t
	low := flash.pvf(l.fluid.model, 5e5, 1.0, [5.0, 1.5, 0.0])!.t
	for text, said in {
		'
[unit.x]
type = "heater"
in = "wet"
out = "b"
outlet_T = "${dew} K"
':                                                                                                                                              'its outlet is at an edge: '
		'
[unit.x]
type = "component_separator"
in = "wet"
out = ["gas", "rest"]
fractions = { methane = 1.0, propane = 0.5, n-pentane = 0.0 }
T = "${low} K"
P = "5 bar"
':                                                  'out1 is at an edge: '
		'
[unit.x]
type = "heat_exchanger"
hot_in = "warm"
cold_in = "wet"
hot_out = "cooled"
cold_out = "heated"
hot_pressure_drop = "0.4 bar"
hot_outlet_T = "${flash.pvf(l.fluid.model, 19.6e5, 1.0, warm.flows)!.t} K"
': 'its hot outlet is at an edge: '
	} {
		at_edge := of_text((if text.contains('exchanger') {
			two_feeds.replace('T = "250 K"', 'T = "240 K"').replace('T = "360 K"', 'T = "420 K"')
		} else {
			two_feeds
		}) + text)!
		p := at_edge.sheet.units[0]
		inlets := p.inlets.map(fn [at_edge] (name string) Stream {
			return at_edge.sheet.feeds.filter(it.name == name)[0].stream
		})
		notes := at_edge.unit_tangents(0, Moving{
			fl:       at_edge.fluid
			inlets:   inlets
			outcome:  p.unit.calculate(at_edge.fluid, inlets)!
			m:        1
			tangents: []Tangent{len: inlets.len, init: still(3, 1 + 0 * index)}
			edges:    true
		}, [])!.notes
		assert notes.any(it.starts_with(said)), '${said}: ${notes}'
	}
	fed := of_text(two_feeds.replace('T = "250 K"', 'T = "${dew} K"'))!
	_, notes := fed.feed_tangent(0, 1, [
		MovingInput{fed.inputs_of('wet').filter(it.path == 'T')[0], [1.0]},
	], true)!
	assert notes.len == 1 && notes[0].starts_with('it is at an edge: '), '${notes}'
}

// Water condensing against water boiling is as far apart all along: an
// approach that's as small at two places follows the first, and says so.
fn test_an_approach_at_two_places() {
	l := of_text('format = 9

[components]
names = ["water"]

[model]
equation = "IF97"

[feed.warm]
P = "5 bar"
vapour_fraction = 1.0
molar_flows = { water = "10 mol/s" }

[feed.wet]
P = "2 bar"
vapour_fraction = 0.0
molar_flows = { water = "10 mol/s" }

[unit.x]
type = "heat_exchanger"
hot_in = "warm"
cold_in = "wet"
hot_out = "cooled"
cold_out = "heated"
duty = "200 kW"
')!
	x := l.sheet.units[0].unit as HeatExchanger
	inlets := l.sheet.feeds.map(it.stream)
	got := HeatExchanger{
		...x
		mode:  .min_approach
		value: 1.0
	}.implicit(Moving{
		fl:       l.fluid
		inlets:   inlets
		outcome:  x.calculate(l.fluid, inlets)!
		m:        1
		tangents: [still(1, 1), still(1, 1)]
	})!
	assert got.notes.len == 1 && got.notes[0].contains('its approach is as small at two places, 0.0% and '), '${got.notes}'
}

// Draining an empty inlet undoes what filling it does, by what goes and by
// the heat it takes; and an estimate has no sign.
fn test_backwards() {
	l := of_text(two_feeds + '
[unit.cool]
type = "heater"
in = "wet"
out = "cooled"
outlet_T = "230 K"
')!
	u := l.sheet.units[0].unit
	full := l.sheet.feeds[0].stream
	empty := Stream{
		...full
		flows: []f64{len: 3}
	}
	mut t := still(3, 2)
	for c in 0 .. 3 {
		t.n[c * 2], t.n[c * 2 + 1] = full.flows[c], -full.flows[c]
	}
	t.h[0], t.h[1] = full.total() * full.h, -full.total() * full.h
	g := l.unit_tangents(0, Moving{
		fl:       l.fluid
		inlets:   [empty]
		outcome:  u.calculate(l.fluid, [empty])!
		m:        2
		tangents: [t]
	}, [])!
	for c in 0 .. 3 {
		assert g.outlets[0].n[c * 2] > 0.0 && g.outlets[0].n[c * 2 + 1] == -g.outlets[0].n[c * 2]
	}
	assert g.outlets[0].h[0] != 0.0 && g.outlets[0].h[1] == -g.outlets[0].h[0]
	assert g.energy[0][0] != 0.0 && g.energy[0][1] == -g.energy[0][0]

	// What an empty outlet gains or loses as well.
	gains := first_trace(l.fluid, [2.0, -2.0, 0.0, 0.0, 1.0, -1.0], 230.0, 5e5, 2)!
	assert gains[0] != 0.0 && gains[1] == -gains[0]

	_, class := as_heaters(one_feed, '230 K')!
	x := class.sheet.feeds[0].stream
	both := class.unit_tangents(0, Moving{
		fl:       class.fluid
		inlets:   [x]
		outcome:  class.sheet.units[0].unit.calculate(class.fluid, [x])!
		m:        2
		tangents: [still(3, 2)]
	}, [MovingInput{class.inputs_of('x')[0], [2.0, -2.0]}])!
	assert both.errors[0].h[0] > 0.0 && both.errors[0].h[1] == both.errors[0].h[0]
	assert both.energy_errors[0][0] > 0.0 && both.energy_errors[0][1] == both.energy_errors[0][0]
}

// One fraction raised by itself is taken over the fractions' sum: the others
// fall in proportion, and the flow is what it was.
fn test_a_feeds_fraction_alone() {
	l := of_text(one_feed.all_before('molar_flows') +
		'mole_fractions = { methane = 0.5, propane = 0.3, n-pentane = 0.2 }\nflow = "10 mol/s"\n')!
	key := l.inputs_of('a').filter(it.path.ends_with('methane'))[0]
	g, _ := l.feed_tangent(0, 1, [MovingInput{key, [1.0]}], false)!
	for i, want in [5.0, -3.0, -2.0] {
		assert math.abs(g.n[i] - want) <= 1e-14, '${g.n}'
	}
}

// Power is a made-up unit of one energy stream, xⁿ at a step x, that refuses
// any step below its floor.
struct Power {
	n     int
	floor f64
}

fn (p Power) at(x f64) !Outcome {
	if x < p.floor {
		return error('below its floor')
	}
	return Outcome{
		energy:  [EnergyStream{'work', math.pow(x, p.n)}]
		outlets: [Stream{
			flows: [0.0]
		}]
	}
}

// A difference's estimate covers how it bends, not only its noise: odd powers
// at 0, whose slope is 0 and whose fourth differences, all that shows of
// noise, are too.
fn test_an_estimate_covers_the_bend() {
	for floor, n in {
		-10.0: 5
		0.0:   3
	} {
		p := Power{n, floor}
		d := difference(p, p.at(0.0)!, 0.5, false)!
		off := d.slope.last()
		assert off != 0.0 && d.error.last() >= math.abs(off), 'x^${n}: ${off} ± ${d.error.last()}'
		assert (d.note != '') == (floor == 0.0)
		// Once, as a run through time takes it, it's the one across, with no estimate; and
		// where only one side can be calculated, what it always is.
		once := difference(p, p.at(0.0)!, 0.5, true)!
		if floor == 0.0 {
			assert once.slope == d.slope && once.error == d.error && once.note == d.note
		} else {
			assert once.slope.last() == math.pow(0.5, n - 1) && once.error.last() == 0.0
			assert once.note == ''
		}
	}
}

// Steep is a unit that passes its inlet on, and says its derivative is
// infinite.
struct Steep {
	name string
}

fn (u Steep) inlet_ports() []string {
	return ['in']
}

fn (u Steep) outlet_ports() []string {
	return ['out']
}

fn (u Steep) calculate(_ thermo.Fluid, inlets []Stream) !Outcome {
	return Outcome{
		outlets: inlets
	}
}

fn (u Steep) tangents(at Moving) !UnitTangents {
	mut t := still(at.inlets[0].flows.len, at.m)
	t.h[0] = math.inf(1)
	return UnitTangents{
		outlets: [t]
	}
}

fn (u Steep) exact_inputs() []string {
	return []
}

// A derivative that isn't a number never leaves its unit: the unit is
// differenced instead, and says why.
fn test_an_infinite_derivative() {
	l := of_text(one_feed)!
	x := l.sheet.feeds[0].stream
	mut t := still(3, 1)
	t.n[0] = 1.0
	t.h[0] = 1e4
	got := whole_unit(Steep{'x'}, Moving{
		fl:       l.fluid
		inlets:   [x]
		outcome:  Outcome{
			outlets: [x]
		}
		m:        1
		tangents: [t]
	})!
	assert got.differenced == ['the unit']
	assert got.notes == ['by differences: its own derivatives are infinite at this answer']
	assert math.abs(got.outlets[0].n[0] - 1.0) <= 1e-9 && math.abs(got.outlets[0].h[0] - 1e4) <= 1e-2, '${got.outlets}'
}

// An error is taken out of a block by the size of what the block's unknowns do,
// never by their sign: one that moves back would hide it.
fn test_errors_are_carried_by_their_size() {
	l := load(os.join_path(@VMODROOT, 'testdata', 'flowsheets', 'reference.toml'))!
	s := l.at_solution(l.solve()!)!
	mut g := still(s.nc, 2)
	g.p[0], g.p[1] = 1.0, 2.0
	mut done := Carry{
		m: 1
	}
	s.narrow(Block{}, Carry{
		m:     2
		parts: [Inexact{0, ['x'], [g], [[1.0, 2.0]]}]
	}, [-3.0], mut done)
	assert done.parts.len == 1 && done.parts[0].errors[0].p == [7.0]
	assert done.parts[0].energy == [[7.0]]
}

fn test_who_finished() {
	by := fn (name string, steps int) string {
		return finished(BlockReport{
			solved_by:  name
			iterations: steps
		}, .wegstein)
	}
	assert by('newton', 1) == ', finished by Newton in 1 step'
	assert by('newton', 2) == ', finished by Newton in 2 steps'
	assert by('wegstein', 0) == '' && by('broyden', 0) == ', finished by Broyden'
}

// How many transfer units a pipe's wall makes of what comes in, U·π·D·L/(F·Cp), its Cp by
// differences of its H.
fn test_a_pipes_transfer_units() {
	l := of_text('format = 11
[components]
names = ["methane", "n-butane"]
[model]
equation = "PR"
[feed.gas]
T = "300 K"
P = "10 bar"
flow = "3 mol/s"
mole_fractions = { methane = 0.9, n-butane = 0.1 }
[unit.line]
type = "pipe"
in = "gas"
out = "far"
length = "400 m"
diameter = "60 mm"
U = "10 W/(m^2*K)"
outside_T = "320 K"
')!
	x := l.sheet.feeds[0].stream
	pipe := l.sheet.units[0].unit
	if pipe is Pipe {
		more, less := feed_tp(l.fluid, x.flows, 300.1, x.p)!, feed_tp(l.fluid, x.flows, 299.9, x.p)!
		want := 10.0 * math.pi * 0.06 * 400.0 / (3.0 * (more.h - less.h) / 0.2)
		got := pipe.units(l.fluid, x)
		assert want > 5.0 && math.abs(got / want - 1.0) <= 1e-6, '${got}, not ${want}'
		assert Pipe{
			...pipe
			heat: .duty
		}.units(l.fluid, x) == 0.0
	} else {
		assert false
	}
}
