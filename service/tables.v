module service

import flowsheet
import json2
import math
import quantity
import study

// Each run's tables (D12), from its report.

// the dimensions a report's SI unit may convert by, in the order a unit is
// matched: an absolute temperature or pressure before a difference
const convertible = [quantity.Dimension.temperature, .pressure, .molar_flow, .mass_flow, .volume_flow,
	.power, .molar_enthalpy, .specific_enthalpy]

// unit_dimension is the dimension of a report's SI unit, if a set converts
// it; a pure number, or a unit no set shows otherwise, stays SI.
fn unit_dimension(si string) ?quantity.Dimension {
	if si == '' {
		return none
	}
	u := quantity.unit(si) or { return none }
	for d in convertible {
		if u.dim.eq(d.dim()) && u.scale == 1.0 {
			return d
		}
	}
	return none
}

fn col(name string, si string) Column {
	return Column{
		name: name
		dim:  unit_dimension(si)
		si:   si
	}
}

// stream_tables are a solve's streams, and each one's component flows.
fn stream_tables(r flowsheet.Report, set UnitSet) []string {
	cols := [col('T', 'K'), col('P', 'Pa'), Column{
		name: 'vapour fraction'
	}, col('molar flow', 'mol/s'), col('mass flow', 'kg/s'), col('volume flow', 'm3/s'),
		col('H', 'J/mol'), col('S', 'J/(mol K)'), col('V', 'm3/mol')]
	mut rows := [][]f64{}
	mut flows := [][]f64{}
	for s in r.streams {
		rows << [s.t, s.p, s.vapour_fraction, s.molar_flow, s.mass_flow, s.volume_flow, s.h, s.s,
			s.v]
		flows << s.molar_flows
	}
	labels := r.streams.map(it.name)
	flow_cols := r.components.map(col(it.name, 'mol/s'))
	return [table_json('streams', 'stream', cols, labels, rows, set),
		table_json('component flows', 'stream', flow_cols, labels, flows, set)]
}

// study_table is a study's points: each input's value, then each output's.
fn study_table(r study.Report, set UnitSet) string {
	mut cols := r.inputs.map(col(it.key, it.unit))
	cols << r.outputs.map(col(it.name, it.unit))
	mut rows := [][]f64{}
	for p in r.points {
		mut row := p.inputs.clone()
		row << p.outputs.map(it.value or { math.nan() })
		rows << row
	}
	return table_json('points', 'point', cols, r.points.map(it.index.str()), rows, set)
}

// envelope_tables are an envelope's points, from its report.
fn envelope_tables(report string, set UnitSet) []string {
	doc := json2.decode[json2.Any](report) or { return [] }
	points := field(doc, 'points') or { return [] }
	if points !is []json2.Any {
		return []
	}
	pts := points as []json2.Any
	rows := pts.map([number_at(it, 't'), number_at(it, 'p')])
	return [
		table_json('points', 'point', [col('T', 'K'), col('P', 'Pa')], []string{len: rows.len, init: index.str()},
			rows, set),
	]
}

// binary_tables are a binary diagram's branches, each a table.
fn binary_tables(report string, set UnitSet) []string {
	doc := json2.decode[json2.Any](report) or { return [] }
	branches := field(doc, 'branches') or { return [] }
	if branches !is []json2.Any {
		return []
	}
	cols := [Column{
		name: 'x'
	}, Column{
		name: 'y'
	}, col('T', 'K'), col('P', 'Pa')]
	mut out := []string{}
	for b in branches as []json2.Any {
		points := field(b, 'points') or { continue }
		if points !is []json2.Any {
			continue
		}
		pts := points as []json2.Any
		rows := pts.map([number_at(it, 'x'), number_at(it, 'y'), number_at(it, 't'),
			number_at(it, 'p')])
		from := if v := field(b, 'from') { v.str() } else { '' }
		out << table_json('from ${from}', 'point', cols, []string{len: rows.len, init: index.str()},
			rows, set)
	}
	return out
}

// water_tables are a steam table's state: T and P, and per kg h and ρ.
fn water_tables(report string, set UnitSet) []string {
	doc := json2.decode[json2.Any](report) or { return [] }
	per_kg := field(doc, 'per_kg') or { json2.Any(map[string]json2.Any{}) }
	cols := [col('T', 'K'), col('P', 'Pa'), col('h', 'J/kg'), col('s', 'J/(kg K)'),
		col('rho', 'kg/m3')]
	row := [number_at(doc, 'T'), number_at(doc, 'P'), number_at(per_kg, 'h'), number_at(per_kg, 's'),
		number_at(per_kg, 'rho')]
	return [table_json('state', 'state', cols, ['water'], [row], set)]
}

// number_at is a report's number at a key, or NaN where it has none.
fn number_at(v json2.Any, key string) f64 {
	x := field(v, key) or { return math.nan() }
	return match x {
		f64 { x }
		i64 { f64(x) }
		int { f64(x) }
		else { math.nan() }
	}
}
