// The yield reactor (M16 step 13, criterion 8): what comes out against its yields worked
// out by hand, mass kept and each element counted, the same answer as a conversion
// reactor whose reaction its yields are, a cut that has no heat of formation, its
// derivatives, and what it refuses.
import flash
import flowsheet
import flowsheet.tangentcheck
import json2
import math
import os
import reactors

const names = ['hydrogen', 'methane', 'ethylene', 'ethane', 'water']

const head = 'format = 11

[components]
names = ["hydrogen", "methane", "ethylene", "ethane", "water"]

[model]
equation = "PR"

[feed.feed]
T = "900 K"
P = "3 bar"
molar_flows = { ethane = "8 mol/s", water = "4 mol/s", methane = "0.5 mol/s" }

[unit.x]
type = "yield_reactor"
in = "feed"
out = "product"
'

fn load(text string) !flowsheet.Loaded {
	return flowsheet.load_text(text, makers: reactors.makers())
}

fn masses(l flowsheet.Loaded) []f64 {
	return l.fluid.model.components().map(it.mw)
}

fn mass_of(l flowsheet.Loaded, s flowsheet.Stream) f64 {
	mut out := 0.0
	for i, mw in masses(l) {
		out += mw * s.flows[i]
	}
	return out
}

fn yields_of(sol flowsheet.Solution, unit int) flowsheet.YieldResult {
	return sol.units[unit].yields or { panic('no yields') }
}

fn near(a f64, b f64, tol f64, what string) {
	assert math.abs(a - b) <= tol * math.max(math.abs(b), 1e-300), '${what}: ${a} against ${b}'
}

// Each way of saying what the yields are of, against its flows by hand: of the whole
// feed; of all the ethane, what's left of it among them; and of the ethane used.
fn test_by_hand() {
	for way in ['feed', 'reactant', 'used'] {
		lines, share, of := match way {
			'feed' {
				'yields = { hydrogen = "2 %", methane = "8 %", ethylene = "40 %", ethane = "30 %", water = "20 %" }', [
					0.02,
					0.08,
					0.4,
					0.3,
					0.2,
				], [
					1.0,
					1.0,
					1.0,
					1.0,
					1.0,
				]
			}
			'reactant' {
				'reactant = "ethane"\nyields = { hydrogen = 0.04, methane = 0.06, ethylene = 0.5 }\nrest = "ethane"', [
					0.04,
					0.06,
					0.5,
					0.4,
					0.0,
				], [
					0.0,
					0.0,
					0.0,
					1.0,
					0.0,
				]
			}
			else {
				'reactant = "ethane"\nconversion = "60 %"\nyields = { hydrogen = 0.07, methane = 0.05, ethylene = 0.88 }', [
					0.07,
					0.05,
					0.88,
					0.0,
					0.0,
				], [
					0.0,
					0.0,
					0.0,
					0.6,
					0.0,
				]
			}
		}
		l := load(head + lines + '\nT = "1100 K"\npressure_drop = "0.5 bar"')!
		sol := l.solve()!
		mw := masses(l)
		fed, out := sol.streams['feed'], sol.streams['product']
		mut mass := 0.0
		for i in 0 .. 5 {
			mass += of[i] * fed.flows[i] * mw[i]
		}
		r := yields_of(sol, 0)
		near(r.mass, mass, 1e-14, way)
		for i in 0 .. 5 {
			near(out.flows[i], fed.flows[i] * (1.0 - of[i]) + share[i] * mass / mw[i], 1e-13, '${way}: ${names[i]}')
			near(r.made[i], share[i] * mass, 1e-13, '${way}: ${names[i]} made')
		}
		near(mass_of(l, out), mass_of(l, fed), 1e-14, '${way}: mass')
		assert out.t == 1100.0 && math.abs(out.p - 2.5e5) <= 1e-9
		near(sol.units[0].energy[0].rate, out.total() * out.h - fed.total() * fed.h, 1e-13, '${way}: duty')
		assert sol.units[0].energy.len == 1
		// It keeps its mass, in g as elements' rows are, and nothing else.
		assert sol.units[0].conserved == [mw.map(it * 1e3)]
		// The elements, carbon, hydrogen and oxygen by hand.
		c := fn (n []f64) []f64 {
			return [2.0 * n[0] + 4.0 * n[1] + 4.0 * n[2] + 6.0 * n[3] + 2.0 * n[4], n[1] + 2.0 * n[2] +
				2.0 * n[3], n[4]]
		}
		into, left := c(fed.flows), c(out.flows)
		assert r.elements.map(it.symbol) == ['H', 'C', 'O'] && r.uncounted == []
		for k, e in r.elements {
			near(e.into, into[k], 1e-14, '${way}: ${e.symbol} in')
			near(e.out, left[k], 1e-14, '${way}: ${e.symbol} out')
		}
		said := sol.units[0].warnings
		assert said.len == 1 && said[0].starts_with('its yields keep the mass but not each element: '), '${said}'
		assert said[0].contains('O comes out than goes in') == (way == 'feed')
		h := 100.0 * math.abs(left[0] / into[0] - 1.0)
		assert said[0].contains('% ${if left[0] > into[0] { 'more' } else { 'less' }} H comes out than goes in'), '${said}'
		assert math.abs(said[0].all_after('element: ').f64() - h) <= 0.005 * h, '${said} for ${h}'
	}
}

// Ethane to ethylene and hydrogen, its yields their molar masses: the conversion
// reactor's answer, and nothing to warn of. At a T, at a duty and with no heat.
fn test_a_reaction_written_as_yields() {
	for heat in ['T = "1100 K"', 'duty = "300 kW"', 'adiabatic = true'] {
		base := load(head + 'yields = { ethane = 1 }')!
		mw := masses(base)
		a := load(head +
			'${heat}\nreactant = "ethane"\nconversion = 0.4\nyields = { ethylene = ${mw[2] / (mw[0] + mw[2])} }\nrest = "hydrogen"')!
		b := load(head.replace('yield_reactor', 'conversion_reactor') +
			'${heat}\nconversions = [{ reaction = "cracking", key = "ethane", conversion = 0.4 }]\n[reaction.cracking]\nequation = "ethane = ethylene + hydrogen"')!
		x, y := a.solve()!, b.solve()!
		p, q := x.streams['product'], y.streams['product']
		// The two products' molar masses are ethane's to their own digits.
		off := math.abs((mw[0] + mw[2]) / mw[3] - 1.0)
		assert off <= 1e-4
		for i in 0 .. 5 {
			assert math.abs(p.flows[i] - q.flows[i]) <= (1e-13 + 2.0 * off) * 8.0, '${heat}: ${p.flows} against ${q.flows}'
		}
		assert math.abs(p.t - q.t) <= 1e-7 + 1e3 * off, '${heat}: ${p.t} against ${q.t}'
		assert x.units[0].energy.map(it.name) == y.units[0].energy.map(it.name)
		if x.units[0].energy.len > 0 {
			near(x.units[0].energy[0].rate, y.units[0].energy[0].rate, 1e-9 + 10.0 * off, heat)
		}
		if off <= 1e-6 {
			assert x.units[0].warnings == [], '${x.units[0].warnings}'
		}
	}
}

// A heat of reaction that's what the heats of formation say gives their answer; and one
// that isn't, the difference, by the kilogram.
fn test_a_heat_of_reaction() {
	yields := 'reactant = "ethane"\nconversion = 0.4\nyields = { ethylene = "93 %" }\nrest = "hydrogen"\n'
	l := load(head + yields + 'T = "1100 K"')!
	plain := l.solve()!
	mw := masses(l)
	mut made := 0.0
	for i in 0 .. 5 {
		made += (l.fluid.ideal[i].dhf or { 0.0 }) * (plain.streams['product'].flows[i] - plain.streams['feed'].flows[i])
	}
	used := 0.4 * 8.0 * mw[3]
	same := made / used
	assert same > 3e6 && same < 6e6 // J/kg, a cracker's
	a := load(head + yields + 'T = "1100 K"\nheat_of_reaction = "${same} J/kg"')!.solve()!
	assert a.units[0].energy.map(it.name) == ['duty', 'formation']
	near(a.units[0].energy[0].rate, plain.units[0].energy[0].rate, 1e-12, 'the same heat')
	assert math.abs(a.units[0].energy[1].rate) <= 1e-9 * made
	b := load(head + yields + 'T = "1100 K"\nheat_of_reaction = "${same / 1e6 + 1.0} MJ/kg"')!.solve()!
	near(b.units[0].energy[0].rate - a.units[0].energy[0].rate, 1e6 * used, 1e-9, 'a megajoule more')
	near(b.units[0].energy[1].rate, -1e6 * used, 1e-9, 'its shift')
	// With no heat the outlet's as cold as that takes.
	c := load(head + yields + 'adiabatic = true')!.solve()!
	d := load(head + yields + 'adiabatic = true\nheat_of_reaction = "${same} J/kg"')!.solve()!
	assert math.abs(c.streams['product'].t - d.streams['product'].t) <= 1e-6
	assert d.units[0].energy.map(it.name) == ['formation']
	e := load(head + yields + 'duty = "2 MW"\nheat_of_reaction = "${same} J/kg"')!.solve()!
	assert e.units[0].energy[0].rate == 2e6 && e.streams['product'].t > c.streams['product'].t
}

const oil = 'format = 11

[components]
names = ["hydrogen", "methane", "ethylene", "naphtha", "residue"]

[model]
equation = "PR"

[assay.naphtha]
kind = "TBP"
distilled = ["0 %", "50 %", "100 %"]
temperatures = ["40 degC", "100 degC", "160 degC"]
specific_gravity = 0.72
cuts = 3

[cut.residue]
boiling_point = "350 degC"
specific_gravity = 0.9

[feed.feed]
T = "400 K"
P = "3 bar"
flow = "2 kg/s"
mass_fractions = { naphtha = 0.9, residue = 0.1 }

[unit.x]
type = "yield_reactor"
in = "feed"
out = "product"
'

// A naphtha by its curve's name, as a reactant and among the products: each of its cuts
// is used, and what's left is shared by mass. It has no atoms to count and no heat of
// formation, so its heat of reaction must be given, and then the duty is that and what
// the streams' heats say.
fn test_an_oil() {
	lines := 'reactant = "naphtha"\nyields = { hydrogen = "1 %", methane = "15 %", ethylene = "30 %", naphtha = "40 %" }\nrest = "residue"\nT = "800 K"\n'
	if _ := load(oil + lines)!.solve() {
		assert false
	} else {
		assert err.msg().contains('has no heat of formation, so what it takes to react it must be given: heat_of_reaction'), err.msg()
	}
	l := load(oil + lines + 'heat_of_reaction = "600 kJ/kg"')!
	sol := l.solve()!
	mw := masses(l)
	fed, out := sol.streams['feed'], sol.streams['product']
	near(mass_of(l, out), 2.0, 1e-13, 'mass')
	first := l.names.index('hydrogen') + 3
	mut before, mut after := 0.0, 0.0
	for i in first .. first + 3 {
		before += fed.flows[i] * mw[i]
		after += out.flows[i] * mw[i]
		// Its own cuts, all alike.
		near(out.flows[i] / fed.flows[i], 0.4, 1e-12, l.names[i])
	}
	near(before, 1.8, 1e-13, 'its naphtha')
	near(after, 0.4 * 1.8, 1e-12, 'what is left')
	near(out.flows[2] * mw[2], 0.3 * 1.8, 1e-12, 'its ethylene')
	near(out.flows.last() * mw.last(), 0.2 + 0.14 * 1.8, 1e-12, 'its residue')
	r := yields_of(sol, 0)
	assert r.elements == [] && r.uncounted == [3, 4, 5, 6]
	assert sol.units[0].warnings == []
	// The duty, from the enthalpies with no heat of formation in them.
	mut no_dhf := 0.0
	for i, n in out.flows {
		no_dhf += (l.fluid.ideal[i].dhf or { 0.0 }) * n
	}
	want := out.total() * out.h - no_dhf - fed.total() * fed.h + 600e3 * 1.8
	near(sol.units[0].energy[0].rate, want, 1e-12, 'its duty')
	raw := (json2.decode[json2.Any](l.report(sol).json())!).as_map()
	said := raw['units']!.as_array()[0].as_map()['yields']!.as_map()
	assert said['no_formula']!.as_array().map(it.str()) == l.names[3..7]
	// What passes through needs none, and isn't counted.
	through := load(oil.replace('"methane", ', '"methane", "ethane", ').replace('{ naphtha = 0.9, residue = 0.1 }',
		'{ naphtha = 0.5, ethane = 0.5 }') +
		'reactant = "ethane"\nyields = { ethylene = "93 %" }\nrest = "hydrogen"\nT = "1100 K"')!.solve()!
	assert through.units[0].energy.len == 1
	counted := yields_of(through, 0)
	assert counted.uncounted == [] && counted.elements.map(it.symbol) == ['H', 'C']
}

// What an element is out by is said from a millionth of it up, and one that nothing brings
// in is said to be new. One that's nowhere isn't spoken of.
fn test_each_element() {
	dry := head.replace(', water = "4 mol/s"', '')
	mw := masses(load(dry + 'yields = { ethane = 1 }')!)
	exact := mw[2] / (mw[0] + mw[2])
	for c in [[0.0, 0], [1e-3, 1]] {
		sol := load(dry + 'reactant = "ethane"\nyields = { ethylene = ${exact * (1.0 - c[0])} }\nrest = "hydrogen"\nT = "1100 K"')!.solve()!
		r := yields_of(sol, 0)
		assert r.elements.map(it.symbol) == ['H', 'C']
		// The molar masses are their atoms' to a part in 10⁴ or so.
		gap := math.abs(r.elements[1].out / r.elements[1].into - 1.0)
		assert (sol.units[0].warnings.len > 0) == (gap > 1e-6)
		if c[0] > 0.0 {
			assert gap > 1e-4 && gap < 2e-3
		}
	}
	wet := load(dry + 'reactant = "ethane"\nyields = { ethylene = "90 %" }\nrest = "water"\nT = "1100 K"')!.solve()!
	assert wet.units[0].warnings[0].contains('O comes out and none goes in'), wet.units[0].warnings.str()
}

// It's in as many phases as it comes to, by T and by its heat.
fn test_two_phases_out() {
	for heat in ['T = "350 K"', 'duty = "-1.1 MW"'] {
		sol := load(head + heat +
			'\nyields = { hydrogen = "1 %", methane = "4 %", ethylene = "5 %", ethane = "50 %" }\nrest = "water"')!.solve()!
		assert sol.streams['product'].result.phases.len == 2, '${heat}: ${sol.streams['product'].t}'
	}
}

// On a recycle with a reactor that keeps its elements: the whole is checked on those,
// with what the yields make fed to it, and by the component with no other reactor.
fn test_with_the_others() {
	loop := fn (more string) string {
		return head.replace('in = "feed"', 'in = "mixed"') + 'reactant = "ethane"
yields = { hydrogen = "4 %", methane = "6 %", ethylene = "50 %" }
rest = "ethane"
T = "1000 K"

[unit.mix]
type = "mixer"
in = ["feed", "back"]
out = "mixed"

[unit.split]
type = "component_separator"
in = "${if more == '' { 'product' } else { 'burnt' }}"
out = ["gas", "back"]
fractions = { hydrogen = 1, methane = 1, ethylene = 1, ethane = 0.02, water = 1 }
T = "900 K"
P = "3 bar"
${more}'
	}
	for more in ['',
		'
[unit.hydrogenate]
type = "conversion_reactor"
in = "product"
out = "burnt"
conversions = [{ reaction = "back", key = "ethylene", conversion = 0.1 }]

[unit.reheat]
type = "heater"
in = "gas"
out = "sold"
outlet_T = "950 K"

[reaction.back]
equation = "ethylene + hydrogen = ethane"
'] {
		l := load(loop(more))!
		sol := l.solve()!
		near(mass_of(l, sol.streams['gas']), mass_of(l, sol.streams['feed']), 1e-6, 'the whole')
		assert sol.balance.component <= 1e-6
	}
}

fn test_its_derivatives() {
	for name, lines in {
		'of the feed':      'T = "1000 K"\npressure_drop = "0.2 bar"\nyields = { hydrogen = "2 %", methane = "8 %", ethylene = "40 %", ethane = "50 %" }'
		'of the ethane':    'reactant = "ethane"\nduty = "900 kW"\nyields = { hydrogen = "4 %", methane = "6 %", ethylene = "50 %" }\nrest = "ethane"'
		'of what is used':  'reactant = "ethane"\nconversion = 0.6\nadiabatic = true\nyields = { hydrogen = "7 %", methane = "5 %" }\nrest = "ethylene"\nheat_of_reaction = "1 MJ/kg"'
		"at the inlet's T": 'reactant = "ethane"\nconversion = 0.6\nyields = { hydrogen = "7 %", methane = "5 %" }\nrest = "ethylene"\nheat_of_reaction = "3 MJ/kg"'
		'in two phases':    'T = "350 K"\nyields = { hydrogen = "1 %", methane = "4 %", ethylene = "5 %", ethane = "50 %" }\nrest = "water"'
	} {
		tangentcheck.hold(load(head + lines)!, name, {
			'': tangentcheck.Limits{
				off:      1e-5
				conserve: 1e-12
				// With none to be the rest, one moved alone no longer adds up.
				skip:     if lines.contains('rest') {
					[]string{}
				} else {
					names.map('yields.${it}')
				}
			}
		})!
	}
}

// An outlet at its dew point says so, where it's asked (M13's D7).
fn test_an_edge_is_noted() {
	lines := 'yields = { hydrogen = "1 %", methane = "4 %", ethylene = "5 %", ethane = "50 %" }\nrest = "water"\nT = '
	hot := load(head + lines + '"600 K"')!
	x := hot.sheet.feeds[0].stream
	made := hot.sheet.units[0].unit.calculate(hot.fluid, [x])!.outlets[0]
	dew := flash.pvf(hot.fluid.model, made.p, 1.0, made.flows)!.t
	l := load(head + lines + '"' + dew.str() + ' K"')!
	for edges in [true, false] {
		notes := l.unit_tangents(0, flowsheet.Moving{
			fl:       l.fluid
			inlets:   [x]
			tangents: [flowsheet.still(5, 1)]
			outcome:  l.sheet.units[0].unit.calculate(l.fluid, [x])!
			m:        1
			edges:    edges
		}, [])!.notes
		assert notes.len == if edges { 1 } else { 0 }, notes.str()
		assert notes.all(it.starts_with('its outlet is at an edge: '))
	}
}

// One yield varied, the rest taking what it leaves, by the study's exact derivative and
// by solving again. With no rest it's refused where it no longer adds up.
fn test_a_yield_varied() {
	l := load(head + 'reactant = "ethane"\nyields = { hydrogen = "4 %", ethylene = "50 %" }\nrest = "ethane"\nT = "1000 K"')!
	input := l.input('unit.x.yields.ethylene')!
	a, b := l.with([input], [0.501])!.solve()!, l.with([input], [0.499])!.solve()!
	at := l.solve()!
	mw := masses(l)
	mass := 8.0 * mw[3]
	near((a.streams['product'].flows[2] - b.streams['product'].flows[2]) / 0.002, mass / mw[2], 1e-9, 'its ethylene')
	near((a.streams['product'].flows[3] - b.streams['product'].flows[3]) / 0.002, -mass / mw[3], 1e-9, 'its ethane')
	assert at.streams['product'].flows[4] == 4.0
	c := load(head + 'yields = { hydrogen = "4 %", ethane = "96 %" }')!
	if _ := c.with([c.input('unit.x.yields.ethane')!], [0.95])!.solve() {
		assert false
	} else {
		assert err.msg().contains('its yields add up to 99 %, and they must to 100 %'), err.msg()
	}
}

// What the report has of it.
fn test_its_report() {
	l := load(head + 'reactant = "ethane"\nyields = { hydrogen = "4 %", ethylene = "50 %" }\nrest = "ethane"\nT = "1000 K"')!
	sol := l.solve()!
	raw := (json2.decode[json2.Any](l.report(sol).json())!).as_map()
	unit := raw['units']!.as_array()[0].as_map()
	y := unit['yields']!.as_map()
	r := yields_of(sol, 0)
	assert y['mass']!.f64() == r.mass
	made := y['made']!.as_array().map(it.as_map())
	assert made.map(it['component']!.str()) == ['hydrogen', 'ethylene', 'ethane']
	assert made.map(it['rate']!.f64()) == [r.made[0], r.made[2], r.made[3]]
	elements := y['elements']!.as_array().map(it.as_map())
	assert elements.map(it['element']!.str()) == ['H', 'C', 'O']
	assert elements.map(it['in']!.f64()) == r.elements.map(it.into)
	assert elements.map(it['out']!.f64()) == r.elements.map(it.out)
	assert y['no_formula']!.as_array().len == 0
	// Every key in the docs, and no other.
	doc := os.read_file(os.join_path(@VMODROOT, 'docs', 'report-format.md'))!
	for at, keys in {
		'units[].yields':            y.keys()
		'units[].yields.made[]':     made[0].keys()
		'units[].yields.elements[]': elements[0].keys()
	} {
		listed := doc.all_after('### `${at}`\n').all_before('\n##').split_into_lines().filter(it.starts_with('| `')).map(it.all_after('| `').all_before('`'))
		assert keys == listed, at
	}
}

struct Refused {
	lines string
	at    string // the start of the line it's refused at
	why   string
}

fn test_what_it_refuses() {
	for c in [
		Refused{'yields = { ethane = "101 %" }', 'yields', 'its yields add up to 101 %, and they must to 100 %'},
		Refused{'yields = { ethane = "60 %", methane = "50 %" }\nrest = "water"', 'yields', 'its yields add up to 110 %, which leaves nothing to be the rest'},
		Refused{'yields = { ethane = "-10 %", methane = "110 %" }', '', "Ethane's yield is -10 %, below 0"},
		Refused{'yields = { ethane = 1 }\nconversion = 0.5', 'conversion', "a conversion is one reactant's: name it"},
		Refused{'reactant = "ethane"\nyields = { ethane = 1 }\nconversion = 0.5', '', "what's left of Ethane is what its conversion leaves, so it has no yield"},
		Refused{'reactant = "ethane"\nyields = { methane = 0.9 }\nrest = "ethane"\nconversion = 0.5', '', "what's left of Ethane is what its conversion leaves, so it has no yield"},
		Refused{'reactant = "ethane"\nyields = { methane = 1 }\nconversion = 1.5', '', 'its conversion is 150 %, not from 0 to 100 %'},
		Refused{'reactant = "argon"\nyields = { methane = 1 }', 'reactant', 'argon'},
		Refused{'yields = { methane = 0.5 }\nrest = "argon"', 'rest', 'argon'},
		Refused{'yields = { methane = 0.5 }\nrest = "methane"', '', 'Methane is the rest, so it has no yield of its own'},
		Refused{'yields = { ethane = "100.0001 %" }', 'yields', 'its yields add up to 100.0001 %, and they must to 100 %'},
		Refused{'yields = { argon = 1 }', 'yields', 'argon is not one of the components'},
		Refused{'yields = { ethane = 1 }\nT = "900 K"\nduty = "1 kW"', 'duty', 'give only one of T, duty and adiabatic'},
		Refused{'yields = { ethane = 1 }\npressure_drop = "4 bar"', '', 'leaves no pressure'},
	] {
		text := head + c.lines
		mut msg, mut line := '', 0
		if l := load(text) {
			if _ := l.solve() {
				assert false, c.lines
			} else {
				msg = err.msg()
			}
		} else {
			msg = err.msg()
			if err is flowsheet.FlowsheetError {
				line = err.line
			}
		}
		assert msg.contains(c.why), '${c.lines}: ${msg}'
		if line > 0 && c.at != '' {
			assert text.split_into_lines()[line - 1].starts_with(c.at), '${c.lines}: line ${line}, ${msg}'
		}
	}
	if _ := load(oil + 'yields = { methane = 0.5 }\nrest = "naphtha"') {
		assert false
	} else {
		assert err.msg().contains("naphtha is a curve's cuts, and the rest is one component"), err.msg()
	}
	// What only a program can ask for, a file's reading refusing it first.
	l := load(head + 'yields = { ethane = 1 }')!
	species := l.context.species
	whole := [0.0, 0.0, 0.0, 1.0, 0.0]
	for c in [
		Asked{reactors.YieldParams{
			species: species
			yields:  [1.0]
		}, 'got 1 yields for 5 components'},
		Asked{reactors.YieldParams{
			species: species
			yields:  whole
			rest:    5
		}, 'its rest or its reactant is none of its 5 components'},
		Asked{reactors.YieldParams{
			species:    species
			yields:     whole
			conversion: 0.5
		}, "a conversion is one reactant's: name it"},
		Asked{reactors.YieldParams{
			species: species
			yields:  whole
			heat:    math.inf(1)
		}, "its heat of reaction isn't a number"},
	] {
		if _ := reactors.new_yield_reactor('x', c.params) {
			assert false, c.why
		} else {
			assert err.msg().contains(c.why), err.msg()
		}
	}
	// Nothing in, nothing out.
	inlet := l.solve()!.streams['feed']
	empty := flowsheet.new_splitter('S', [0.0, 1.0])!.calculate(l.fluid, [inlet])!.outlets[0]
	if _ := l.sheet.units[0].unit.calculate(l.fluid, [empty]) {
		assert false
	} else {
		assert err.msg().contains('nothing flows in'), err.msg()
	}
	// Yields a hair over a whole, from rounding their decimals, still keep the mass.
	for lines in ['yields = { ethane = 0.5000000005, methane = 0.5 }',
		'yields = { ethane = 0.5000000005, methane = 0.5 }\nrest = "water"'] {
		sol := load(head + lines)!.solve()!
		near(mass_of(l, sol.streams['product']), mass_of(l, sol.streams['feed']), 1e-14, lines)
	}
	if _ := load(head.replace('format = 11', 'format = 10') + 'yields = { ethane = 1 }') {
		assert false
	} else {
		assert err.msg().contains('a yield reactor needs format 11 (M16), and this file is format 10'), err.msg()
	}
}

fn energies(u flowsheet.Unit) []string {
	return if u is flowsheet.Energies { u.energy_ports() } else { []string{} }
}

struct Asked {
	params reactors.YieldParams
	why    string
}

// Yields are typed one at a time, so a file whose don't add up yet opens, and only its
// solve is refused.
fn test_half_typed() {
	for lines in ['', 'yields = { ethylene = "40 %" }', 'yields = { ethylene = "" }\nrest = "ethane"',
		'conversion = 0.5\nyields = { ethylene = 1 }', 'T = ""\nyields = { ethylene = 1 }'] {
		l := load(head + lines)!
		assert l.sheet.unfinished(), lines
		if _ := l.solve() {
			assert false, lines
		}
	}
	half := load(head + 'heat_of_reaction = "1 MJ/kg"')!.sheet.units[0].unit
	assert half.outlet_ports() == ['out'] && energies(half) == ['duty', 'formation']
	assert energies(load(head)!.sheet.units[0].unit) == ['duty']
	assert !load(head + 'yields = { ethylene = 0.4 }\nrest = "ethane"')!.sheet.unfinished()
}
