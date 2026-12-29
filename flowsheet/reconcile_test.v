// Reading [reconcile.NAME] (M13's D13): each value in SI however it's written, and
// each refusal at its line and key.
module flowsheet

import math

const reconcile_base = 'format = 10

[components]
names = ["n-butane", "n-pentane"]

[model]
equation = "PR"

[feed.fed]
T = "300 K"
P = "10 bar"
flow = "100 mol/s"
mole_fractions = { n-butane = 0.4, n-pentane = 0.6 }

[unit.valve]
type = "valve"
in = "fed"
out = "low"
outlet_P = "2 bar"

[unit.drum]
type = "flash_drum"
in = "low"
vapour = "gas"
liquid = "liquid"
T = "310 K"
P = "2 bar"
'

fn reading_of(text string) !Measurement {
	l := load_text(reconcile_base +
		'\n[reconcile.r]\nreadings = [{ ${text} }]\nvary = [{ key = "feed.fed.flow" }]\n')!
	return l.reconciliations[0].readings[0]
}

// A reading's value and error in SI, by every way a file may write them. An error is a
// difference: 0.5 degC is half a kelvin, not 273.65 of them, and 0.1 bar of gauge
// pressure is 0.1 bar.
fn test_values_and_errors_in_si() {
	for text, want in {
		'of = "gas.F", value = "40 mol/s", error = "1 mol/s"':       [40.0, 1.0]
		'of = "gas.F", value = "144 kmol/h", error = "3.6 kmol/h"':  [40.0, 1.0]
		'of = "gas.F", value = "40 mol/s", error = "2 %"':           [40.0, 0.8]
		'of = "gas.T", value = "310 K", error = "0.5 K"':            [310.0, 0.5]
		'of = "gas.T", value = "36.85 degC", error = "0.5 degC"':    [310.0, 0.5]
		'of = "gas.T", value = "98.33 degF", error = "0.9 degF"':    [310.0, 0.5]
		'of = "gas.P", value = "1 barg", error = "0.1 bar"':         [201325.0, 1e4]
		'of = "gas.P", value = "2 bar", error = "10 kPa"':           [2e5, 1e4]
		'of = "fed.P - gas.P", value = "8 bar", error = "1 %"':      [8e5, 8e3]
		'of = "fed.T - gas.T", value = "-10 K", error = "0.5 degC"': [-10.0, 0.5]
		'of = "gas.y[n-butane]", value = 0.7, error = 0.01':         [0.7, 0.01]
		'of = "gas.y[n-butane]", value = "70 %", error = 0.01':      [0.7, 0.01]
		'of = "drum.duty", value = "-0.2 MW", error = "5 kW"':       [-2e5, 5e3]
		'of = "drum.duty", value = "-0.2 MW", error = "5 %"':        [-2e5, 1e4]
		'of = "gas.F/fed.F", value = 0, error = 0.01':               [0.0, 0.01]
		'of = "(gas.T in degC)", value = 36.85, error = 0.5':        [36.85, 0.5]
		'of = "gas.F", value = "40 mol/s", error = "4e-8 mol/s"':    [40.0, 4e-8]
	} {
		q := reading_of(text.replace('[n-butane]', "['n-butane']")) or {
			assert false, '${text}: ${err.msg()}'
			return
		}
		assert math.abs(q.value - want[0]) <= 1e-13 * math.abs(want[0]) + 1e-12, '${text}: ${q.value}'
		assert math.abs(q.error - want[1]) <= 1e-13 * want[1], '${text}: ${q.error}'
		assert q.used
	}
	assert !reading_of('of = "gas.F", value = "40 mol/s", error = "1 mol/s", use = false')!.used
	assert reading_of('of = "gas.F", value = "40 mol/s", error = "1 mol/s", use = true')!.used
	assert reading_of('of = "gas.T", value = "310 K", error = "1 K"')!.unit == 'K'
	assert reading_of('of = "gas.F/fed.F", value = 0.4, error = 0.01')!.unit == ''
}

fn test_what_may_move_and_how_far() {
	l := load_text(reconcile_base + '
[reconcile.first]
readings = [{ of = "gas.F", value = "40 mol/s", error = "1 mol/s" }]
vary = [
    { key = "feed.fed.flow", least = "0 mol/s" },
    { key = "unit.drum.T", most = "50 degC" },
    { key = "unit.valve.outlet_P", least = "2 bar", most = "3 bar" },
    { key = "feed.fed.T" },
]

[reconcile.second]
readings = []
vary = [{ key = "feed.fed.flow" }]
')!
	assert l.reconciliations.map(it.name) == ['first', 'second']
	v := l.reconciliations[0].vary
	assert v.map(it.input.key) == ['feed.fed.flow', 'unit.drum.T', 'unit.valve.outlet_P', 'feed.fed.T']
	assert v[0].least == 0.0 && math.is_inf(v[0].most, 1) && v[0].unit == 'mol/s'
	assert math.is_inf(v[1].least, -1) && math.abs(v[1].most - 323.15) <= 1e-10
	assert v[2].least == 2e5 && v[2].most == 3e5 && v[2].unit == 'Pa'
	assert math.is_inf(v[3].least, -1) && math.is_inf(v[3].most, 1) && v[3].input.value == 300.0
	assert l.reconciliations[0].line == 29 && l.reconciliations[1].line == 38
	assert l.reconciliations[1].readings.len == 0
	// Written back, it's the same file, reconciliations and all.
	again := load_text(l.write())!
	assert again.reconciliations.map(it.name) == ['first', 'second']
	assert again.reconciliations[0].vary[1].most == v[1].most
	assert again.reconciliations[0].readings[0].value == 40.0
}

// What a file can get wrong, each at its key, with what to do instead.
fn test_what_a_reconciliation_refuses() {
	reading := 'of = "gas.F", value = "40 mol/s", error = "1 mol/s"'
	vary := '{ key = "feed.fed.flow" }'
	for case in [
		// readings, vary, the key at fault, what it says
		['of = "gsa.F", value = "40 mol/s", error = "1 mol/s"', vary, 'readings[0].of', 'column 1: '],
		['value = "40 mol/s", error = "1 mol/s"', vary, 'readings[0]', 'of is missing'],
		['of = "gas.F", error = "1 mol/s"', vary, 'readings[0]', 'value is missing'],
		['of = "gas.F", value = "40 mol/s"', vary, 'readings[0]', 'error is missing'],
		['of = "gas.F", value = 40, error = "1 mol/s"', vary, 'readings[0].value',
			'a value of gas.F needs its unit, in quotes, as "40 mol/s"'],
		['of = "gas.F", value = "40 K", error = "1 mol/s"', vary, 'readings[0].value', 'gas.F'],
		['of = "gas.F", value = "40 mol/s", error = "1 kg/s"', vary, 'readings[0].error', 'gas.F'],
		['of = "gas.F", value = "40 mol/s", error = "0 mol/s"', vary, 'readings[0].error',
			'it must be above 0'],
		['of = "gas.F", value = "40 mol/s", error = "-1 mol/s"', vary, 'readings[0].error',
			'it must be above 0'],
		['of = "gas.F", value = "40 mol/s", error = "0 %"', vary, 'readings[0].error',
			'it must be above 0'],
		['of = "gas.F", value = "0 mol/s", error = "2 %"', vary, 'readings[0].error',
			'it must be above 0'],
		['of = "gas.F", value = "40 mol/s", error = "3e-8 mol/s"', vary, 'readings[0].error',
			'under a billionth of the reading'],
		['of = "drum.duty", value = "-40 W", error = "3e-8 W"', vary, 'readings[0].error',
			'under a billionth of the reading'],
		['of = "gas.F", value = "40 mol/s", error = "2%"', vary, 'readings[0].error',
			'put a space between the number and its unit: "2 %"'],
		['of = "gas.F", value = "40 mol/s", error = "two %"', vary, 'readings[0].error', 'two'],
		['of = "gas.F/fed.F", value = "40 %", error = "2 %"', vary, 'readings[0].error',
			'it could be 2 % of the reading or of the whole: give it as a plain number, 0.02 for 2 % of the whole'],
		// A difference of temperatures or pressures has no zero of its own to read from.
		['of = "fed.T - gas.T", value = "-10 degC", error = "1 K"', vary, '', ''],
		['of = "fed.P - gas.P", value = "8 barg", error = "1 bar"', vary, 'readings[0].value',
			'barg'],
		['of = "gas.T", value = "-300 degC", error = "1 K"', vary, 'readings[0].value', 'absolute zero'],
		['${reading}, use = "no"', vary, 'readings[0].use', 'true or false'],
		['${reading}, uses = false', vary, 'readings[0].uses', 'no key uses here'],
		[reading, '', 'vary', 'a reconciliation lets at least one input move'],
		[reading, '{ least = "1 mol/s" }', 'vary[0]', 'key is missing'],
		[reading, '{ key = "feed.fed.flw" }', 'vary[0].key', 'flw'],
		[reading, '${vary}, ${vary}', 'vary[1].key', 'feed.fed.flow is varied twice'],
		[reading, '{ key = "feed.fed.flow", least = "200 mol/s", most = "100 mol/s" }', 'vary[0].least',
			'the least value must be below the most'],
		[reading, '{ key = "feed.fed.flow", least = "100 mol/s", most = "100 mol/s" }', 'vary[0].least',
			'the least value must be below the most'],
		[reading, '{ key = "feed.fed.flow", least = "101 mol/s" }', 'vary[0].least',
			"the file's feed.fed.flow, 100 mol/s, is outside it"],
		[reading, '{ key = "feed.fed.flow", most = "99 mol/s" }', 'vary[0].most',
			"the file's feed.fed.flow, 100 mol/s, is outside it"],
		[reading, '{ key = "feed.fed.flow", most = "99 K" }', 'vary[0].most', ''],
		[reading, '{ key = "feed.fed.flow", between = ["1 mol/s", "200 mol/s"] }', 'vary[0].between',
			'no key between here'],
	] {
		text := reconcile_base +
			'\n[reconcile.r]\nreadings = [{ ${case[0]} }]\nvary = [${case[1]}]\n'
		if l := load_text(text) {
			// One of them reads: a difference's °C is K.
			assert case[2] == '' && l.reconciliations[0].readings[0].value == -10.0, '${case} loaded'
			continue
		} else {
			assert err is FlowsheetError, err.msg()
			e := err as FlowsheetError
			assert e.key == 'reconcile.r.${case[2]}', '${case}: ${e.key}: ${e.reason}'
			assert e.reason.contains(case[3]), '${case}: ${e.reason}'
			// An empty list has no place of its own in V's parser: its table's line.
			line := if case[2] == 'vary' {
				29
			} else if case[2].starts_with('vary') {
				31
			} else {
				30
			}
			assert e.line == line, '${case}: line ${e.line}'
		}
	}
	rest := '\n[reconcile.r]\nreadings = [{ ${reading} }]\nvary = [${vary}]\n'
	whole := reconcile_base + rest
	for bad in [
		[whole.replace('format = 10', 'format = 9'), 'reconcile',
			'reconciliations need format 10 (M13), and this file is format 9'],
		[whole.replace('readings = [{ ${reading} }]\n', ''), 'reconcile.r', 'readings is missing'],
		[whole.replace('vary = [${vary}]\n', ''), 'reconcile.r', 'vary is missing'],
		[whole + 'chunk = 3\n', 'reconcile.r.chunk', 'no key chunk here'],
		[whole.replace('[{ ${reading} }]', '["gas.F"]'), 'reconcile.r.readings',
			'it should be a list of tables'],
		[
			reconcile_base +
				'\n[spec.half]\nvary = "feed.fed.flow"\nbetween = ["50 mol/s", "200 mol/s"]\nuntil = "gas.F = 50 mol/s"\n' +
				rest,
			'reconcile.r.vary[0].key',
			"spec half varies feed.fed.flow, to meet its target, so a reconciliation can't",
		],
	] {
		if _ := load_text(bad[0]) {
			assert false, bad[2]
		} else {
			e := err as FlowsheetError
			assert e.key == bad[1] && e.reason.contains(bad[2]), '${e.key}: ${e.reason}, not ${bad[1]}: ${bad[2]}'
		}
	}
}
