// The reactors' exact derivatives (M13 step 3), by the inlet's flows,
// pressure and enthalpy and by every number their tables hold, against
// differences of the unit alone and against the elements and energy they
// conserve.
import flash
import flowsheet
import flowsheet.tangentcheck
import math
import os
import reactors

const xu_froment = os.read_file(os.join_path(@VMODROOT, 'testdata', 'kinetics', 'xu_froment.toml')) or {
	panic(err)
}

// reactions is Xu and Froment's file from its sites on.
fn reactions() string {
	return xu_froment[xu_froment.index('[site.Ni]') or { panic('no site') }..]
}

const head = 'format = 9

[components]
names = ["methane", "water", "hydrogen", "carbon monoxide", "carbon dioxide"]

[model]
equation = "PR"

[feed.feed]
T = "900 K"
P = "25 bar"
flow = "10 mol/s"
mole_fractions = { methane = 0.25, water = 0.65, hydrogen = 0.05, "carbon monoxide" = 0.02, "carbon dioxide" = 0.03 }
'

fn load(text string) !flowsheet.Loaded {
	return flowsheet.load_text(text, makers: reactors.makers())
}

// hold runs one reactor by each of these ways of giving its table.
fn hold(kind string, ways map[string]string, limits tangentcheck.Limits) ! {
	for name, lines in ways {
		l := load(head + '
[unit.x]
type = "${kind}"
in = "feed"
out = "product"
${lines}

' + reactions())!
		tangentcheck.hold(l, name, {
			'': limits
		})!
	}
}

const loose = tangentcheck.Limits{
	off:      1e-5
	conserve: 1e-12
}

fn test_conversion_reactors() {
	steps := 'conversions = [{ reaction = "reforming", key = "methane", conversion = 0.3 }, { reaction = "shift", key = "carbon monoxide", conversion = 0.5 }]'
	hold('conversion_reactor', {
		"at the inlet's T": '${steps}\npressure_drop = "1 bar"'
		'at a T':           '${steps}\nT = "1000 K"'
		'at a duty':        '${steps}\nduty = "100 kW"'
		'by T, adiabatic':  'adiabatic = true\nconversions = [{ reaction = "reforming", key = "methane", conversion = "0.1 + 0.0002*(T in degC)" }]'
	}, loose)!
}

fn test_gibbs_reactors() {
	hold('gibbs_reactor', {
		'at a T':    'T = "1000 K"\npressure_drop = "1 bar"'
		'at a duty': 'duty = "100 kW"'
		'inert':     'adiabatic = true\ninert = ["methane"]'
	}, loose)!
}

fn test_equilibrium_reactors() {
	hold('equilibrium_reactor', {
		'both':      'reactions = ["reforming", "shift"]\nT = "1000 K"\npressure_drop = "1 bar"'
		'the shift': 'reactions = ["shift"]\nadiabatic = true'
	}, loose)!
}

fn test_cstrs() {
	hold('cstr', {
		'at a T':    'volume = "0.02 m^3"\ncatalyst_loading = "1 kg/m^3"\nT = "950 K"\npressure_drop = "1 bar"'
		'at a duty': 'volume = "0.02 m^3"\ncatalyst_loading = "1 kg/m^3"\nduty = "50 kW"'
	}, loose)!
}

// A tube's derivatives are followed along its own steps, so they're as good
// as those are. The differences take whole integrations, at 1e-12.
fn test_a_reformer() {
	for name, lines in {
		"at the inlet's T": 'pressure_drop = "1 bar"'
		'at a T, by Ergun': 'pressure_drop = "ergun"\nT = "950 K"'
	} {
		tangentcheck.hold(load(head + '
[unit.x]
type = "pfr"
in = "feed"
out = "product"
volume = "0.02 m^3"
length = "2 m"
rtol = 1e-12
catalyst = { loading = "2 kg/m^3", void_fraction = 0.45, particle_diameter = "3 mm" }
${lines}

' + reactions())!, name, {
			'': loose
		})!
	}
}

// Three pentanes in a dense gas, Z about 0.8, one rate on fugacities per mass
// of catalyst and one on concentrations per volume, so that what φ and Z do
// as the gas moves counts. The feed has no neopentane.
const pentanes = 'format = 9

[components]
names = ["n-pentane", "isopentane", "neopentane"]

[model]
equation = "PR"

[feed.feed]
T = "450 K"
P = "10 bar"
flow = "1 mol/s"
mole_fractions = { n-pentane = 0.9, isopentane = 0.1, neopentane = 0 }

[reaction.first]
equation = "n-pentane = isopentane"
law = "power_law"
k = { A = "30 mol/(kg*s*Pa)", Ea = "70 kJ/mol" }
orders = { n-pentane = 1 }
basis = "fugacity"
K = "none"
per = "catalyst_mass"

[reaction.second]
equation = "isopentane = neopentane"
law = "power_law"
k = { A = "2e6 s^-1", Ea = "70 kJ/mol" }
orders = { isopentane = 1 }
basis = "concentration"
K = "none"
per = "volume"

[unit.x]
in = "feed"
out = "product"
'

fn test_tubes_with_heat() {
	packed := 'type = "pfr"
volume = "0.05 m^3"
length = "2 m"
rtol = 1e-12
integrator = "dopri5"
catalyst = { loading = "20 kg/m^3", void_fraction = 0.45, particle_diameter = "1 mm" }
'
	for name, lines in {
		'adiabatic, by Ergun': 'pressure_drop = "ergun"\nadiabatic = true'
		'at a duty':           'pressure_drop = "1 bar"\nduty = "3 kW"'
		'at a T, by Ergun':    'pressure_drop = "ergun"\nT = "460 K"'
	} {
		tangentcheck.hold(load(pentanes + packed + lines)!, name, {
			'': loose
		})!
	}
}

fn test_a_tank_of_a_dense_gas() {
	tangentcheck.hold(load(pentanes +
		'type = "cstr"\nvolume = "0.05 m^3"\ncatalyst_loading = "20 kg/m^3"\nadiabatic = true')!,
		'dense', {
			'': loose
		})!
}

// More elements than the feed has. Argon, in nothing else, passes through as
// it comes, and its pull on every fugacity with it. Nitrogen would be shared
// with ammonia, not in proportion at first, so what it does is by differences.
fn test_an_equilibrium_gains_an_element() {
	l := load(head.replace('"carbon dioxide"]', '"carbon dioxide", "nitrogen", "ammonia", "argon"]') +
		'
[unit.x]
type = "gibbs_reactor"
in = "feed"
out = "product"
T = "1000 K"
')!
	x := l.sheet.feeds[0].stream
	o := l.sheet.units[0].unit.calculate(l.fluid, [x])!
	mut got := []flowsheet.UnitTangents{}
	for i in [7, 5] {
		mut g := flowsheet.still(8, 1)
		g.n[i] = 1.0
		at := flowsheet.Moving{
			fl:       l.fluid
			inlets:   [x]
			tangents: [g]
			outcome:  o
			m:        1
		}
		got << l.unit_tangents(0, at, [])!
		if i == 7 {
			assert got[0].differenced == [], '${got[0].notes}'
			by := l.unit_differences(0, at, [])!
			for q in 0 .. 8 {
				a, b := got[0].outlets[0].n[q], by.outlets[0].n[q]
				assert math.abs(a - b) <= 1e-6, '${q}: ${a} and ${b}'
			}
			assert got[0].outlets[0].n[7] == 1.0
			// It dilutes the rest, so more methane reforms.
			assert got[0].outlets[0].n[0] < -1e-3
		}
	}
	assert got[1].differenced == ['the unit']
	assert got[1].notes.last() == 'by differences: its feed has nothing that makes Nitrogen yet', '${got[1].notes}'
	// Its atoms are all somewhere.
	n := got[1].outlets[0].n
	assert math.abs(2.0 * n[5] + n[6] - 2.0) <= 1e-6
}

// An outlet at its dew point says so, where it's asked (D7).
fn test_an_edge_is_noted() {
	text := fn (t string) string {
		return head + '
[unit.x]
type = "conversion_reactor"
in = "feed"
out = "product"
conversions = [{ reaction = "reforming", key = "methane", conversion = 0.3 }]
T = "${t}"

' + reactions()
	}
	hot := load(text('900 K'))!
	x := hot.sheet.feeds[0].stream
	made := hot.sheet.units[0].unit.calculate(hot.fluid, [x])!.outlets[0]
	dew := flash.pvf(hot.fluid.model, made.p, 1.0, made.flows)!.t
	l := load(text('${dew} K'))!
	for edges in [true, false] {
		notes := l.unit_tangents(0, flowsheet.Moving{
			fl:       l.fluid
			inlets:   [x]
			tangents: [flowsheet.still(5, 1)]
			outcome:  l.sheet.units[0].unit.calculate(l.fluid, [x])!
			m:        1
			edges:    edges
		}, [])!.notes
		if edges {
			assert notes.len == 1 && notes[0].starts_with('its outlet is at an edge: '), '${notes}'
		} else {
			assert notes == []
		}
	}
}
