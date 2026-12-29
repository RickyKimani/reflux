module dynamics

import encoding.csv
import flowsheet
import json2
import math
import os
import reactors

// The dynamic report (M13's D14): every number of the run in its JSON and its CSV, to
// the bit, a null or NaN where there's none, and why a run stopped or never started.

struct Told {
	l flowsheet.Loaded
	r Result
	w Report
	j map[string]json2.Any
}

fn told(text string, name string) !Told {
	l := flowsheet.load_text(text, makers: reactors.makers())!
	r := run(l, l.dynamics.filter(it.name == name)[0])!
	w := r.report(l, 'here.toml')
	return Told{l, r, w, json2.decode[json2.Any](w.json())!.as_map()}
}

fn short_step() !string {
	text := os.read_file('${@VMODROOT}/testdata/m13_dynamic/separator.toml')!
	return text.replace('lasts = "30 min"', 'lasts = "18 min"').replace('every = "1 min"',
		'every = "2 min"').replace('split = "fuel', 'nothing = "1/(drum.T - drum.T)", split = "fuel')
}

// same is whether a list in the JSON has just these numbers, null for one that isn't.
fn same(got json2.Any, want []f64) bool {
	list := got.as_array()
	if list.len != want.len {
		return false
	}
	for k, x in list {
		if x is json2.Null {
			if math.is_finite(want[k]) {
				return false
			}
		} else if x.f64() != want[k] {
			return false
		}
	}
	return true
}

fn named(list json2.Any, name string) map[string]json2.Any {
	for x in list.as_array() {
		if x.as_map()['name'] or { continue }.str() == name {
			return x.as_map()
		}
	}
	return map[string]json2.Any{}
}

fn test_the_json_has_every_number() {
	x := told(short_step()!, 'step')!
	r, j := x.r, x.j
	assert j['format']!.int() == 1 && j['status']!.str() == 'finished' && j['file']!.str() == 'here.toml'
	assert j['dynamic']!.str() == 'step' && j['from']!.str() == 'steady' && j['reason']!.str() == ''
	assert j['error']! is json2.Null && j['stopped_at']! is json2.Null
	assert j['lasts']!.f64() == 1080.0 && j['tolerance']!.f64() == 1e-6
	// Its step at 5 min is between two of the times asked for: there just before and after.
	assert r.times.len == 12 && same(j['times']!, r.times)
	assert r.times[2..6] == [240.0, 300.0, 300.0, 360.0]

	drum := named(j['vessels']!, 'drum')
	v := r.vessels[0]
	assert drum['type']!.str() == 'flash_drum' && drum['volume']!.f64() == 0.5
	assert same(drum['T']!, v.t) && same(drum['P']!, v.p) && same(drum['level']!, v.level)
	assert same(drum['amount']!, v.amount) && same(drum['vapour_volume']!, v.vapour)
	assert drum['phases']!.as_array().map(it.int()) == v.phases
	holds := drum['holds']!.as_array()
	assert holds.map(it.as_map()['component']!.str()) == x.l.names
	for i, h in holds {
		assert same(h.as_map()['values']!, v.n.map(it[i]))
	}

	assert j['controllers']!.as_array().len == 2
	pressure := named(j['controllers']!, 'pressure')
	c := r.controllers[0]
	assert pressure['reads']!.str() == 'drum.P' && pressure['unit']!.str() == 'Pa'
	assert pressure['moves']!.str() == 'unit.gas_valve.opening' && pressure['moves_unit']!.str() == ''
	assert same(pressure['reading']!, c.reading) && same(pressure['set_point']!, c.set_point)
	assert same(pressure['output']!, c.output) && c.reading == v.p
	assert pressure['limited']!.as_array().map(it.bool()) == c.limited

	gas_valve := named(j['valves']!, 'gas_valve')
	assert gas_valve['sized']!.bool() && gas_valve['kv']!.f64() == r.valves[0].kv
	assert same(gas_valve['opening']!, c.output) && same(gas_valve['flow']!, r.valves[0].flow)
	assert gas_valve['choked']!.as_array().map(it.bool()) == r.valves[0].choked

	assert j['streams']!.as_array().len == r.streams.len
	for s in r.streams {
		got := named(j['streams']!, s.name)
		assert same(got['T']!, s.t) && same(got['P']!, s.p) && same(got['flow']!, s.flow), s.name
		assert same(got['vapour_fraction']!, s.beta), s.name
		for i, f in got['flows']!.as_array() {
			assert same(f.as_map()['values']!, s.flows.map(it[i])), s.name
		}
	}
	duty := j['energies']!.as_array().map(it.as_map())
	assert duty.map(it['unit']!.str()) == r.energies.map(it.unit)
	for k, e in duty {
		assert same(e['rate']!, r.energies[k].rate)
	}

	split, nothing := named(j['records']!, 'split'), named(j['records']!, 'nothing')
	assert split['of']!.str() == x.r.plan.record.filter(it.name == 'split')[0].expr.plain()
	assert split['of']!.str().contains('product.F') && split['note']!.str() == ''
	assert same(split['values']!, r.records.filter(it.name == 'split')[0].value)
	assert nothing['values']!.as_array().all(it is json2.Null) && nothing['note']!.str() != ''

	closure := j['closure']!.as_map()
	assert closure['material']!.f64() == r.closure.component && closure['energy']!.f64() == r.closure.energy
	assert r.closure.component <= 1e-9 && r.closure.energy <= 1e-9
	for i, one in closure['components']!.as_array() {
		m := one.as_map()
		assert m['component']!.str() == x.l.names[i]
		before, after := m['before']!.f64(), m['after']!.f64()
		assert before == v.n[0][i] && math.abs(after / v.n.last()[i] - 1.0) <= 1e-9
		assert math.abs(before + m['in']!.f64() - m['out']!.f64() - after) <= 1e-7 * after
		assert math.abs(m['made']!.f64()) <= 1e-7 * after
	}
	assert j['steps']!.int() == r.steps && j['evaluations']!.int() == r.evaluations
}

fn test_the_csv_is_the_same_numbers() {
	x := told(short_step()!, 'step')!
	r := x.r
	mut reader := csv.new_reader(x.w.csv())
	mut rows := [][]string{}
	for {
		rows << reader.read() or { break }
	}
	assert rows.len == r.times.len + 1
	head := rows[0]
	assert rows.all(it.len == head.len)
	column := fn [rows, head] (name string) []f64 {
		at := head.index(name)
		assert at >= 0, name
		return rows[1..].map(it[at].f64())
	}
	drum := r.vessels[0]
	fuel := r.streams.filter(it.name == 'fuel')[0]
	for name, want in {
		'time [s]':                  r.times
		'gas [mol/s]':               r.records[0].value
		'drum.T [K]':                drum.t
		'drum.P [Pa]':               drum.p
		'drum.level':                drum.level
		'drum.amount [mol]':         drum.amount
		'drum.vapour_volume [m^3]':  drum.vapour
		'drum.holds.n-hexane [mol]': drum.n.map(it[2])
		'pressure.reading [Pa]':     r.controllers[0].reading
		'pressure.set_point [Pa]':   r.controllers[0].set_point
		'level.output':              r.controllers[1].output
		'oil_valve.opening':         r.valves[1].opening
		'oil_valve.flow [mol/s]':    r.valves[1].flow
		'fuel.T [K]':                fuel.t
		'fuel.P [Pa]':               fuel.p
		'fuel.F [mol/s]':            fuel.flow
		'fuel.vapour_fraction':      fuel.beta
		'fuel.n.methane [mol/s]':    fuel.flows.map(it[0])
		'drum.duty [W]':             r.energies.filter(it.unit == 'drum')[0].rate
	} {
		assert column(name) == want, name
	}
	at := head.index('nothing [${r.records[1].unit}]')
	assert at > 0 && rows[1..].all(it[at] == 'NaN')
}

fn test_the_table_a_person_reads() {
	x := told(short_step()!, 'step')!
	lines := x.w.table().split_into_lines()
	assert lines[0].starts_with('here.toml, run step: 18.000 min from the steady answer, in ${x.r.steps} steps.')
	assert lines[2].contains('drum.T [K]') && lines[2].contains('drum.P [bar]') && lines[2].contains('drum.level')
	assert lines[2].contains('gas_valve.opening') && lines[2].contains('split')
	first := lines[3].fields()
	assert first[0] == '0' && first[2] == '10.000' && first[3] == '0.50000' && first.contains('—')
	assert lines[3 + 11].fields()[0] == '18.000'
	text := lines.join('\n')
	assert text.contains('nothing has no value where it says —: ')
	assert text.contains('gas_valve has a Kv of ') && text.contains(' of its material and ')
}

// A run that stops keeps all it had until then, and says when and why.
fn test_a_run_that_stops() {
	// Its liquid shut in, it fills.
	text := short_step()!.replace('{ at = "5 min", set = "controller.pressure.set_point", to = "12 bar" }',
		'{ at = "5 min", set = "unit.oil_valve.opening", to = 0 }').replace('lasts = "18 min"', 'lasts = "10 h"').replace('every = "2 min"',
		'every = "10 min"')
	level := text.index('[controller.level]') or { -1 }
	assert level > 0
	bare := text[..level] + text[text.index('[dynamic.quiet]') or { -1 }..]
	x := told(bare, 'step')!
	assert x.j['status']!.str() == 'stopped', x.w.table()
	stopped := x.j['stopped_at']!.f64()
	assert x.j['reason']!.str().contains('drum'), x.w.reason
	assert stopped > 300.0 && stopped < 36000.0
	assert x.r.times.last() == stopped && x.r.times.len >= 2
	assert x.w.table().contains("It couldn't go on after ")
	n := x.r.times.len
	for c in x.w.columns() {
		assert c.values.len == n, c.name
	}
}

// A run is told in the unit it's a few to a few hundred of.
fn test_a_runs_clock() {
	for lasts, want in {
		599.0:   's'
		600.0:   'min'
		35999.0: 'min'
		36000.0: 'h'
	} {
		unit, each := clock(lasts)
		assert unit == want && each == {
			's':   1.0
			'min': 60.0
			'h':   3600.0
		}[unit]
	}
	assert !VesselReport{
		level: [1.0, 1.0]
	}.has_level()
	assert VesselReport{
		level: [1.0, 0.5]
	}.has_level()
	assert finite(math.inf(1)) == none && finite(math.nan()) == none && finite(2.0) or { 0.0 } == 2.0
}

fn test_a_run_that_never_started() {
	l := flowsheet.load('${@VMODROOT}/testdata/m13_dynamic/separator.toml',
		makers: reactors.makers()
	)!
	w := failure(l.dynamics[1], 'here.toml', error('why not'))
	j := json2.decode[json2.Any](w.json())!.as_map()
	assert j['status']!.str() == 'failed' && j['reason']!.str() == 'why not' && j['error']! is json2.Null
	assert j['dynamic']!.str() == 'step' && j['times']!.as_array().len == 0 && j['closure']! is json2.Null
	assert w.table() == 'here.toml, run step: no answer: why not\n'
	assert w.csv().trim_space() == 'time [s]'

	flowsheet.load_text('format = 10\n[dynamic.r]\n') or {
		bad := load_failure('there.toml', err)
		k := json2.decode[json2.Any](bad.json())!.as_map()
		assert k['status']!.str() == 'failed' && k['file']!.str() == 'there.toml'
		assert k['error']!.as_map()['message']!.str() != ''
		return
	}
	assert false, 'it loaded'
}
