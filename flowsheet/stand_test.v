// What stands in for a unit on the way to a recycle's answer (M16 step 2): a feed
// warmed by its own product, which v0.13.0 refused by every method, since the recycle
// begins empty and an exchanger has nothing to exchange with an empty side.
import components
import flowsheet
import math

const methods = ['default', 'direct', 'wegstein', 'broyden', 'newton']

// A feed warmed by what the furnace makes of it.
const warmed_by_itself = '
format = 10
[components]
names = ["methane", "ethane"]
[model]
equation = "PR"
[feed.feed]
T = "25 degC"
P = "20 bar"
flow = "100 mol/s"
mole_fractions = { methane = 0.8, ethane = 0.2 }
[unit.economiser]
type = "heat_exchanger"
hot_in = "hot"
cold_in = "feed"
hot_out = "product"
cold_out = "warmed"
ASKED
[unit.furnace]
type = "heater"
in = "warmed"
out = "hot"
FURNACE
'

fn load(db components.Database, text string) !flowsheet.Loaded {
	return flowsheet.load_text(text, db: db)!
}

fn by_method(text string, m string) string {
	return if m == 'default' { text } else { '${text}\n[solver]\nmethod = "${m}"\n' }
}

fn heated(asked string, furnace string) string {
	return warmed_by_itself.replace('ASKED', asked).replace('FURNACE', furnace)
}

fn exchanged(sol flowsheet.Solution, unit string) flowsheet.ExchangerResult {
	for u in sol.units {
		if u.name == unit {
			return u.exchanger or { panic('${unit} has no curves') }
		}
	}
	panic('no ${unit}')
}

// Each way of asking for one exchanger gives the same answer, by every method. The
// first is held to what it is from scratch: the approach asked for, at the cold end,
// where the two flows are alike and the hot one has the larger Cp; and what the
// furnace gives is what the product leaves with.
fn test_a_feed_warmed_by_its_own_product() {
	db := components.load_default()!
	furnace := 'outlet_T = "400 degC"\npressure_drop = "0.4 bar"'
	drops := '\nhot_pressure_drop = "0.3 bar"\ncold_pressure_drop = "0.2 bar"'
	first := load(db, heated('min_approach = "20 K"${drops}', furnace))!.solve()!
	r := exchanged(first, 'economiser')
	feed, product := first.streams['feed'], first.streams['product']
	hot, warmed := first.streams['hot'], first.streams['warmed']
	assert hot.t == 673.15 && math.abs(product.p - 19.1e5) <= 1e-6
	least := math.min(product.t - feed.t, hot.t - warmed.t)
	assert math.abs(least - 20.0) <= 1e-6 && math.abs(r.min_approach - 20.0) <= 1e-6, '${least}'
	given := 100.0 * (hot.h - warmed.h)
	assert math.abs(given - 100.0 * (product.h - feed.h)) <= 1e-8 * given
	for asked in ['min_approach = "20 K"', 'hot_outlet_T = "${product.t} K"',
		'cold_outlet_T = "${warmed.t} K"', 'duty = "${r.duty} W"', 'UA = "${r.ua} W/K"'] {
		for m in if asked.starts_with('min') { methods } else { ['default', 'newton'] } {
			sol := load(db, by_method(heated(asked + drops, furnace), m))!.solve() or {
				assert false, '${asked}, ${m}: ${err.msg()}'
				continue
			}
			for name in ['product', 'warmed', 'hot'] {
				a, b := sol.streams[name], first.streams[name]
				assert math.abs(a.t - b.t) <= 1e-6, '${asked}, ${m}, ${name}: ${a.t} against ${b.t}'
				assert math.abs(a.p - b.p) <= 1e-9 * b.p && a.flows == b.flows, '${asked}, ${m}'
			}
			passes := sol.history[0].residuals.len
			assert passes <= 4, '${asked}, ${m}: ${passes} passes'
		}
	}
}

// Heat that's given, not a temperature: a reactor's feed warmed by what leaves it. With
// nothing exchanged the furnace gets the feed to some 130 °C, short of the 300 °C asked
// of it, and only by exchanging what there is, pass by pass, does it get there. The
// answer is each stream's own flash, by hand.
fn test_a_loop_that_warms_up() {
	db := components.load_default()!
	text := heated('cold_outlet_T = "300 degC"', 'duty = "0.6 MW"')
	mut said := []string{}
	for m in ['default', 'broyden', 'newton'] {
		l := load(db, by_method(text, m))!
		sol := l.solve() or {
			assert false, '${m}: ${err.msg()}'
			continue
		}
		feed := sol.streams['feed']
		warmed := flowsheet.feed_tp(l.fluid, feed.flows, 573.15, 20e5)!
		hot := flowsheet.feed_ph(l.fluid, feed.flows, 20e5, warmed.h + 0.6e6 / 100.0)!
		product := flowsheet.feed_ph(l.fluid, feed.flows, 20e5, feed.h + 0.6e6 / 100.0)!
		assert math.abs(sol.streams['warmed'].t - 573.15) <= 1e-6, m
		assert math.abs(sol.streams['hot'].t - hot.t) <= 1e-5, '${m}: ${sol.streams['hot'].t} against ${hot.t}'
		assert math.abs(sol.streams['product'].t - product.t) <= 1e-5, m
		assert product.t < 573.15 && product.t > feed.t
		said << '${m} ${sol.history[0].residuals.len}'
	}
	println('passes: ${said.join(', ')}')
}

// The loop may begin wrong way round, by an estimate colder than the feed it's to warm:
// it gets to the same answer.
fn test_begun_too_cold() {
	db := components.load_default()!
	text := heated('cold_outlet_T = "300 degC"', 'duty = "0.6 MW"')
	from_nothing := load(db, text)!.solve()!
	estimate := '
[estimate.hot]
T = "-40 degC"
P = "20 bar"
flow = "100 mol/s"
mole_fractions = { methane = 0.8, ethane = 0.2 }
'
	for m in ['default', 'newton'] {
		sol := load(db, by_method(text + estimate, m))!.solve()!
		for name in ['product', 'warmed', 'hot'] {
			a, b := sol.streams[name], from_nothing.streams[name]
			assert math.abs(a.t - b.t) <= 1e-5, '${m}, ${name}: ${a.t} against ${b.t}'
		}
	}
}

// A side that's empty at first though it isn't at the other's temperature: hot gas cooled
// by what it becomes, once it's mixed with a cold feed and cooled again. The recycle
// begins at the temperature of the two feeds together.
fn test_an_empty_side_that_is_colder() {
	db := components.load_default()!
	text := '
format = 10
[components]
names = ["methane", "ethane"]
[model]
equation = "PR"
[feed.gas]
T = "200 degC"
P = "20 bar"
flow = "100 mol/s"
mole_fractions = { methane = 0.8, ethane = 0.2 }
[feed.cold]
T = "0 degC"
P = "20 bar"
flow = "50 mol/s"
mole_fractions = { methane = 1.0 }
[unit.cooler]
type = "heater"
in = "mixed"
out = "chilled"
outlet_T = "-10 degC"
[unit.exchanger]
type = "heat_exchanger"
hot_in = "gas"
cold_in = "chilled"
hot_out = "cooled"
cold_out = "product"
hot_outlet_T = "60 degC"
[unit.mixer]
type = "mixer"
in = ["cooled", "cold"]
out = "mixed"
'
	for m in ['default', 'broyden', 'newton'] {
		sol := load(db, by_method(text, m))!.solve()!
		assert sol.history[0].tears == ['chilled'], '${sol.history[0].tears}'
		assert math.abs(sol.streams['cooled'].t - 333.15) <= 1e-6 && math.abs(sol.streams['product'].total() - 150.0) <= 1e-9
	}
}

// Out of passes on the way there, it says what still couldn't be done: likely why.
fn test_out_of_passes() {
	db := components.load_default()!
	text := heated('cold_outlet_T = "300 degC"', 'duty = "0.6 MW"')
	for m in ['direct', 'wegstein'] {
		load(db, '${text}\n[solver]\nmethod = "${m}"\nmax_iterations = 2\n')!.solve() or {
			said := err.msg()
			assert said.contains('after 2 passes'), said
			assert said.contains('; at the last, economiser: its cold outlet is asked for at 573.15 K, and what would heat it comes in at '), said
			assert said.count('flowsheet: ') == 1, said
			continue
		}
		assert false, '${m} got there in two passes'
	}
}

// What it's asked for and can't do at the answer is refused, in the words it has
// outside a recycle, by every method, and not as tears that never settle.
fn test_refused_at_the_answer() {
	db := components.load_default()!
	furnace := 'outlet_T = "400 degC"'
	for asked, says in {
		'cold_outlet_T = "500 degC"': 'economiser: its cold outlet is asked for at 773.15 K, and what would heat it comes in at 673.15 K'
		'hot_outlet_T = "10 degC"':   'economiser: its hot outlet is asked for at 283.15 K, and what would cool it comes in at 298.15 K'
		'min_approach = "400 K"':     'economiser: the inlets are 375 kelvins apart, no more than the approach of 400 kelvins'
		'duty = "900 MW"':            'economiser: '
	} {
		for m in if asked.starts_with('cold') {
			['default', 'broyden', 'newton']
		} else {
			['default', 'newton']
		} {
			if sol := load(db, by_method(heated(asked, furnace), m))!.solve() {
				assert false, '${asked}, ${m}: ${sol.streams['hot'].t}'
			} else {
				assert err.msg().contains(says), '${asked}, ${m}: ${err.msg()}'
				assert !err.msg().contains('tears'), '${asked}, ${m}: ${err.msg()}'
			}
		}
	}
	// A furnace that cools: the recycle is never hotter than the feed.
	for m in ['default', 'broyden'] {
		load(db, by_method(heated('min_approach = "20 K"', 'outlet_T = "10 degC"'), m))!.solve() or {
			assert err.msg().contains('is no hotter than its cold, at 298.15 K'), '${m}: ${err.msg()}'
			continue
		}
		assert false, m
	}
}

// A refrigerant that's cooled before its valve by what the evaporator makes of it: the
// exchanger's cold side is the loop's, and empty at first. By each method.
fn test_a_suction_line_exchanger() {
	db := components.load_default()!
	text := '
format = 10
[components]
names = ["propane"]
[model]
equation = "PR"
[feed.liquid]
P = "12 bar"
T = "32 degC"
flow = "10 mol/s"
mole_fractions = { propane = 1.0 }
[unit.subcooler]
type = "heat_exchanger"
hot_in = "liquid"
cold_in = "cold gas"
hot_out = "subcooled"
cold_out = "suction"
ASKED
[unit.valve]
type = "valve"
in = "subcooled"
out = "wet"
outlet_P = "2.5 bar"
[unit.evaporator]
type = "heater"
in = "wet"
out = "cold gas"
outlet_vapour_fraction = 1.0
'
	mut first := []f64{}
	for asked in ['cold_outlet_T = "15 degC"', 'min_approach = "10 K"', 'UA = "20 W/K"'] {
		mut before := []f64{}
		for m in methods {
			sol := load(db, by_method(text.replace('ASKED', asked), m))!.solve() or {
				assert false, '${asked}, ${m}: ${err.msg()}'
				continue
			}
			got := [sol.streams['subcooled'].t, sol.streams['suction'].t]
			if before.len == 0 {
				before = got.clone()
			}
			for k in 0 .. 2 {
				assert math.abs(got[k] - before[k]) <= 1e-5, '${asked}, ${m}: ${got} against ${before}'
			}
			assert got[0] < 305.15 && got[1] > sol.streams['cold gas'].t, '${asked}, ${m}: ${got}'
		}
		if first.len == 0 {
			first = before.clone()
			assert math.abs(first[1] - 288.15) <= 1e-6
		}
	}
}

// A specification that varies what's in such a loop, met by both of the ways that a
// loop's are.
fn test_varied() {
	db := components.load_default()!
	base := heated('cold_outlet_T = "150 degC"', 'outlet_T = "400 degC"')
	spec := base + '
[spec.hotter]
vary = "unit.furnace.outlet_T"
between = ["200 degC", "500 degC"]
until = "furnace.duty = 0.8 MW"
'
	for m in ['default', 'newton'] {
		sol := load(db, by_method(spec, m))!.solve() or {
			assert false, '${m}: ${err.msg()}'
			continue
		}
		duty := 100.0 * (sol.streams['hot'].h - sol.streams['warmed'].h)
		assert math.abs(duty - 0.8e6) <= 1e-8 * duty, '${m}: ${duty}'
	}
}
