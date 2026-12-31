module service

import dynamics
import fit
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

// stream_tables are a solve's streams: their state, each compound's flows
// and fractions, and each phase any stream has, its share, properties and
// composition (null in a stream without it).
fn stream_tables(r flowsheet.Report, set UnitSet) []string {
	cols := [col('T', 'K'), col('P', 'Pa'), Column{
		name: 'vapour fraction'
	}, col('molar flow', 'mol/s'), col('mass flow', 'kg/s'), col('volume flow', 'm3/s'),
		col('H', 'J/mol'), col('S', 'J/(mol K)'), col('V', 'm3/mol')]
	mut rows := [][]f64{}
	for s in r.streams {
		rows << [s.t, s.p, s.vapour_fraction, s.molar_flow, s.mass_flow, s.volume_flow, s.h, s.s,
			s.v]
	}
	labels := r.streams.map(it.name)
	compounds := r.components.map(it.name)
	mut out := [table_json('streams', 'stream', cols, labels, rows, set)]
	out << table_json('component flows', 'stream', compounds.map(col(it, 'mol/s')), labels,
		r.streams.map(it.molar_flows), set)
	out << table_json('mass flows', 'stream', compounds.map(col(it, 'kg/s')), labels,
		r.streams.map(it.mass_flows), set)
	out << table_json('mole fractions', 'stream', compounds.map(col(it, '')), labels,
		r.streams.map(it.mole_fractions), set)
	out << table_json('mass fractions', 'stream', compounds.map(col(it, '')), labels,
		r.streams.map(it.mass_fractions), set)
	phase_cols := [col('fraction', ''), col('H', 'J/mol'), col('S', 'J/(mol K)'), col('V', 'm3/mol'),
		col('viscosity', 'Pa s'), col('thermal conductivity', 'W/(m K)'),
		col('surface tension', 'N/m')]
	for phase in ['vapour', 'liquid', 'liquid2'] {
		if !r.streams.any(phase in phases_of(it)) {
			continue
		}
		mut props := [][]f64{}
		mut fractions := [][]f64{}
		for s in r.streams {
			k := phases_of(s).index(phase)
			if k < 0 {
				props << []f64{len: phase_cols.len, init: math.nan()}
				fractions << []f64{len: compounds.len, init: math.nan()}
				continue
			}
			q := s.phases[k]
			props << [q.fraction, q.h, q.s, q.v, q.viscosity or { math.nan() }, q.thermal_conductivity or {
				math.nan()
			}, q.surface_tension or { math.nan() }]
			fractions << q.mole_fractions
		}
		out << table_json(phase, 'stream', phase_cols, labels, props, set)
		out << table_json('${phase} mole fractions', 'stream', compounds.map(col(it, '')), labels,
			fractions, set)
	}
	return out
}

// energy_tables are each unit's heat and work, positive into its material:
// a row for each unit with any, a column for each name the units give theirs
// (`duty`, `work`, a column's `condenser`, `reboiler` and side heaters) in the
// order they come, null where a unit has none by that name, and `exchanged`,
// what a heat exchanger's hot side gives its cold. None where no unit has any.
fn energy_tables(r flowsheet.Report, set UnitSet) []string {
	mut kinds := []string{}
	for u in r.units {
		for e in u.energy {
			if e.name !in kinds {
				kinds << e.name
			}
		}
		if u.exchanger != none && 'exchanged' !in kinds {
			kinds << 'exchanged'
		}
	}
	mut labels := []string{}
	mut rows := [][]f64{}
	for u in r.units {
		mut row := []f64{len: kinds.len, init: math.nan()}
		for e in u.energy {
			row[kinds.index(e.name)] = e.rate
		}
		if x := u.exchanger {
			row[kinds.index('exchanged')] = x.duty
		}
		if row.any(!math.is_nan(it)) {
			labels << u.name
			rows << row
		}
	}
	if rows.len == 0 {
		return []
	}
	return [table_json('energy', 'unit', kinds.map(col(it, 'W')), labels, rows, set)]
}

// unit_tables are a solve's units along their length (M14 step 10's
// plots): each PFR's and each pipe's profile, from its inlet; each column's
// stages, from the top, and its liquid's and vapour's mole fractions; each extractor's
// stages, from its feed's end, and its raffinate's and extract's; each heat
// exchanger's curves, from its hot inlet. A table is named by its unit. Then
// what else the unit answers, for the application's right pane: an
// exchanger's UA and least approach (a difference, so in kelvins in every
// set), a shortcut column's design, where a pipe's pressure went, what a
// yield reactor made and how its elements came out, and what an extractor's solvent
// took and what of it was lost.
fn unit_tables(r flowsheet.Report, set UnitSet) []string {
	compounds := r.components.map(it.name)
	mut out := []string{}
	for u in r.units {
		if profile := u.profile {
			mut cols := [col('volume', 'm3'), col('length', 'm'), col('T', 'K'), col('P', 'Pa')]
			cols << compounds.map(col(it, 'mol/s'))
			mut rows := [][]f64{}
			for q in profile {
				mut row := [q.volume, q.length, q.t, q.p]
				row << q.molar_flows
				rows << row
			}
			out << table_json('profile ${u.name}', 'point', cols, []string{len: rows.len, init: index.str()},
				rows, set)
		}
		if x := u.pipe {
			cols := [col('length', 'm'), col('T', 'K'), col('P', 'Pa'), col('vapour fraction', ''),
				col('speed', 'm/s'), col('liquid holdup', ''), col('Reynolds number', ''),
				col('friction factor', '')]
			rows := x.points.map([it.length, it.t, it.p, it.vapour_fraction, it.speed,
				it.liquid_holdup, it.reynolds, it.friction_factor])
			out << table_json('profile ${u.name}', 'point', cols, []string{len: rows.len, init: index.str()},
				rows, set)
			lost := ['friction', 'rise', 'acceleration'].map(col('lost to ${it}', 'Pa'))
			out << table_json('design ${u.name}', 'unit', lost, [u.name], [[
				x.friction,
				x.rise,
				x.acceleration,
			]],
				set)
		}
		if y := u.yields {
			out << table_json('yields ${u.name}', 'component', [col('made', 'kg/s')], y.made.map(it.component),
				y.made.map([it.rate]), set)
			out << table_json('elements ${u.name}', 'element', [col('in', 'mol/s'), col('out',
				'mol/s')], y.elements.map(it.element), y.elements.map([it.into, it.out]), set)
		}
		if c := u.column {
			stages := []string{len: c.stages.len, init: (index + 1).str()}
			mut cols := [col('T', 'K'), col('P', 'Pa'), col('V', 'mol/s'), col('L', 'mol/s'),
				col('H liquid', 'J/mol'), col('H vapour', 'J/mol')]
			mut rows := c.stages.map([it.t, it.p, it.v, it.l, it.h_liquid, it.h_vapour])
			if c.stages.any(it.efficiency != none) {
				cols << col('efficiency', '')
				for i, s in c.stages {
					rows[i] << s.efficiency or { math.nan() }
				}
			}
			out << table_json('column ${u.name}', 'stage', cols, stages, rows, set)
			fractions := compounds.map(col(it, ''))
			out << table_json('column ${u.name} x', 'stage', fractions, stages, c.stages.map(it.x),
				set)
			out << table_json('column ${u.name} y', 'stage', fractions, stages, c.stages.map(it.y),
				set)
		}
		if x := u.extractor {
			stages := []string{len: x.stages.len, init: (index + 1).str()}
			mut cols := [col('T', 'K'), col('P', 'Pa'), col('raffinate', 'mol/s'), col('extract',
				'mol/s')]
			mut rows := x.stages.map([it.t, it.p, it.raffinate, it.extract])
			if u.energy.len > 0 {
				cols << col('duty', 'W')
				for i, s in x.stages {
					rows[i] << s.duty
				}
			}
			out << table_json('extractor ${u.name}', 'stage', cols, stages, rows, set)
			fractions := compounds.map(col(it, ''))
			out << table_json('extractor ${u.name} raffinate', 'stage', fractions, stages,
				x.stages.map(it.x), set)
			out << table_json('extractor ${u.name} extract', 'stage', fractions, stages, x.stages.map(it.y),
				set)
			out << table_json('taken ${u.name}', 'component', [col('in the extract', '')], x.taken.map(it.component),
				x.taken.map([it.fraction]), set)
			out << table_json('lost ${u.name}', 'component', [col('in the raffinate', '')], x.lost.map(it.component),
				x.lost.map([it.fraction]), set)
		}
		if e := u.exchanger {
			out << table_json('exchanger ${u.name}', 'point', [col('duty', 'W'), col('T hot',
				'K'), col('T cold', 'K')], []string{len: e.curves.len, init: index.str()},
				e.curves.map([it.duty, it.t_hot, it.t_cold]), set)
			out << table_json('design ${u.name}', 'unit', [col('UA', 'W/K'), Column{
				name: 'least approach'
				si:   'K'
			}], [u.name], [[e.ua, e.min_approach]], set)
		}
		if c := u.shortcut {
			// As a column's form asks for them: the condenser is stage 1, and the
			// reboiler the last. A total condenser is no equilibrium stage, so N
			// hasn't it; the feed's stage, N_R + 1 without one, says whether there is.
			total := c.feed_stage - 1 - math.round(c.n_rect)
			mut cols := [col('equilibrium stages', ''), col('least stages', ''),
				col('stages in a column', ''), col('feed stage', ''), col('reflux ratio', ''),
				col('least reflux ratio', ''), col('top temperature', 'K'),
				col('bottom temperature', 'K')]
			cols << compounds.map(col('relative volatility of ${it}', ''))
			mut row := [c.n, c.n_min, math.round(c.n) + total, f64(c.feed_stage), c.r, c.r_min,
				c.t_top, c.t_bottom]
			row << c.alpha
			out << table_json('design ${u.name}', 'unit', cols, [u.name], [row], set)
		}
	}
	return out
}

fn phases_of(s flowsheet.StreamReport) []string {
	return s.phases.map(it.phase)
}

// optimize_tables are an optimisation's inputs (their bounds, start and
// value at the optimum), its objective there, each constraint's two sides,
// and its iterates: each a column, in its unit.
fn optimize_tables(r study.OptimizeReport, plan flowsheet.OptimizePlan, set UnitSet) []string {
	inputs := plan.vary.map(input_column(it.input))
	bounds := [r.inputs.map(it.lower), r.inputs.map(it.upper), r.inputs.map(it.start),
		r.inputs.map(it.value)]
	objective := expression_column(r.objective.expression, plan.objective.expr)
	value := r.objective.value or { math.nan() }
	mut iterates := [][]f64{}
	for step in r.iterations {
		mut row := step.inputs.clone()
		row << [step.objective, step.violation, step.stationarity, step.step]
		iterates << row
	}
	mut iterate_cols := inputs.clone()
	iterate_cols << [objective, col('violation', ''), col('stationarity', ''), col('step', '')]
	mut constraints := []Column{}
	for k, c in r.constraints {
		constraints << expression_column(c.equation, plan.constraints[k].lhs)
	}
	return [
		table_json('inputs', 'input', inputs, ['lower', 'upper', 'start', 'optimum'], bounds,
			set),
		table_json('objective', 'objective', [objective], ['optimum'], [[value]], set),
		table_json('constraints', 'side', constraints, ['lhs', 'rhs'], [r.constraints.map(it.lhs or { math.nan() }),
			r.constraints.map(it.rhs or { math.nan() })], set),
		table_json('iterations', 'iteration', iterate_cols, []string{len: iterates.len, init: index.str()},
			iterates, set),
	]
}

// fit_tables are a fit's parameters (start, value, standard error and 95%
// interval, a parameter a column in its unit) and its residuals, measured
// against the model as the report has them.
fn fit_tables(r fit.Report, set UnitSet) []string {
	if r.parameters.len == 0 {
		return []
	}
	ps := r.parameters
	cols := ps.map(col(it.name, it.unit))
	rows := [ps.map(it.start), ps.map(it.value or { math.nan() }),
		ps.map(it.standard_error or { math.nan() }), ps.map(it.lower or { math.nan() }),
		ps.map(it.upper or { math.nan() })]
	labels := ['start', 'value', 'standard error', 'lower', 'upper']
	residuals := r.residuals.map([it.measured, it.model, it.weighted])
	return [
		table_json('parameters', '', cols, labels, rows, set),
		table_json('residuals', 'measurement', [col('measured', ''), col('model', ''),
			col('weighted', '')], r.residuals.map('${it.row} ${it.column}'), residuals, set),
	]
}

// reconcile_tables are a reconciliation's readings, each a column in its own
// unit: what was read and what the flowsheet has; how far apart, with their
// errors, as differences; and how far that is in standard errors, a row a
// reading. Then the inputs it moved, and by how much.
fn reconcile_tables(r study.ReconcileReport, plan flowsheet.ReconcilePlan, set UnitSet) []string {
	mut reads := []Column{}
	for k, q in plan.readings {
		reads << expression_column(r.readings[k].of, q.expr)
	}
	moved := plan.vary.map(input_column(it.input))
	none_ := math.nan()
	return [
		table_json('readings', 'reading', reads, ['read', 'reconciled'], [r.readings.map(it.read),
			r.readings.map(it.reconciled or { none_ })], set),
		table_json('differences', 'reading', reads.map(it.difference()), ['error', 'change',
			'standard error'], [r.readings.map(it.error),
			r.readings.map((it.reconciled or { none_ }) - it.read), r.readings.map(it.standard_error or {
				none_
			})], set),
		table_json('checks', 'reading', [col('standard errors', ''), col('check', '')], r.readings.map(it.of),
			r.readings.map([it.standard_errors or { none_ }, it.check or { none_ }]), set),
		table_json('inputs', 'input', moved, ['file', 'least', 'most', 'reconciled', 'lower', 'upper'], [r.inputs.map(it.start),
			r.inputs.map(it.least or { none_ }), r.inputs.map(it.most or { none_ }),
			r.inputs.map(it.value or { none_ }), r.inputs.map(it.lower or { none_ }),
			r.inputs.map(it.upper or { none_ })], set),
		table_json('input differences', 'input', moved.map(it.difference()), ['change', 'standard error'], [r.inputs.map((it.value or { none_ }) - it.start),
			r.inputs.map(it.standard_error or { none_ })], set),
	]
}

// difference is a column for differences between values of one: 1 °C of
// difference is 1 K. A set shows no gauge pressure, so the rest are as they are.
fn (c Column) difference() Column {
	d := c.dim or { return c }
	if d != .temperature {
		return c
	}
	return Column{
		...c
		dim: quantity.Dimension.temperature_difference
	}
}

// run_table is a run through time's, a row for each time it kept and its CSV's
// columns, in the CSV's order.
fn run_table(r dynamics.Report, l flowsheet.Loaded, plan flowsheet.DynamicPlan, set UnitSet) string {
	columns := r.columns()
	// The recorded expressions follow the time. They, and what a controller
	// reads and moves, know whether they're a temperature or a difference.
	mut known := map[string]Column{}
	for c in l.controllers {
		reads := expression_column('', c.reads)
		known['${c.name}.reading'] = reads
		known['${c.name}.set_point'] = reads
		known['${c.name}.output'] = input_column(c.moves)
	}
	mut cols := []Column{}
	for k, c in columns {
		as_read := if k > 0 && k <= plan.record.len {
			expression_column('', plan.record[k - 1].expr)
		} else {
			known[c.name] or { col('', c.unit) }
		}
		cols << Column{
			...as_read
			name: c.name
		}
	}
	mut rows := [][]f64{cap: r.times.len}
	for i in 0 .. r.times.len {
		rows << columns.map(it.values[i])
	}
	return table_json('run', 'time', cols, r.times.map(it.str()), rows, set)
}

// input_column is a column for an input's values, as its reader reads it: a
// temperature difference isn't a temperature, though both are in K.
fn input_column(i flowsheet.Input) Column {
	si := if i.dim.is_dimensionless() { '' } else { flowsheet.si_text(i.dim) }
	named := i.named or {
		return Column{
			name: i.key
			si:   si
		}
	}
	// A pure number stays one, as every table's do.
	if named == .fraction {
		return Column{
			name: i.key
		}
	}
	return Column{
		name: i.key
		dim:  named
		si:   si
	}
}

// study_table is a study's points: each input's value, then each output's,
// then each derivative it was asked for, in SI (M15 step 4).
fn study_table(r study.Report, plan flowsheet.StudyPlan, set UnitSet) string {
	mut cols := plan.axes.map(input_column(it.input))
	cols << plan.outputs.map(expression_column(it.name, it.expr))
	cols << r.sensitivities.map(Column{
		name: 'd(${it.output})/d(${it.input})'
		si:   it.unit
	})
	mut rows := [][]f64{}
	for p in r.points {
		mut row := p.inputs.clone()
		row << p.outputs.map(it.value or { math.nan() })
		for k in 0 .. r.sensitivities.len {
			d := p.derivatives[k] or { study.DerivativeReport{} }
			row << d.value or { math.nan() }
		}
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
	tp := [col('T', 'K'), col('P', 'Pa')]
	mut crossings := [][]f64{}
	if cs := field(doc, 'criticals') {
		if cs is []json2.Any {
			crossings = cs.map([number_at(it, 't'), number_at(it, 'p')])
		}
	}
	// The line's two sides, dew points first: each crossing ends one side's
	// run of points and begins the other's, a side's runs apart by a null.
	mut sides := [][][]f64{len: 2}
	mut side := 0
	mut crossed := 0
	for i, row in rows {
		for crossed < crossings.len && i > 0 && between(rows[i - 1], row, crossings[crossed]) {
			sides[side] << crossings[crossed]
			side = 1 - side
			if sides[side].len > 0 {
				sides[side] << [math.nan(), math.nan()]
			}
			sides[side] << crossings[crossed]
			crossed++
		}
		sides[side] << row
	}
	mut marks := [][]f64{}
	mut labels := []string{}
	for c in crossings {
		marks << c
		labels << 'critical point'
	}
	for key in ['cricondenbar', 'cricondentherm'] {
		if v := field(doc, key) {
			marks << [number_at(v, 't'), number_at(v, 'p')]
			labels << key
		}
	}
	if cps := field(doc, 'critical_points') {
		if cps is []json2.Any {
			for c in cps {
				if v := field(c, 'stable') {
					if v is bool && !v {
						marks << [number_at(c, 't'), number_at(c, 'p')]
						labels << 'critical point, unstable'
					}
				}
			}
		}
	}
	mut metastable := [][]f64{}
	for i, pt in pts {
		if v := field(pt, 'metastable') {
			if v is bool && v {
				metastable << rows[i]
			}
		}
	}
	return [
		table_json('points', 'point', tp, []string{len: rows.len, init: index.str()}, rows,
			set),
		table_json('dew points', 'point', tp, []string{len: sides[0].len, init: index.str()},
			sides[0], set),
		table_json('bubble points', 'point', tp, []string{len: sides[1].len, init: index.str()},
			sides[1], set),
		table_json('marks', 'mark', tp, labels, marks, set),
		table_json('metastable points', 'point', tp, []string{len: metastable.len, init: index.str()},
			metastable, set),
	]
}

// between is whether a crossing lies between two of the line's points, in
// both T and P, as `reflux envelope` places it in its table.
fn between(a []f64, b []f64, c []f64) bool {
	return (c[0] - a[0]) * (c[0] - b[0]) <= 0.0 && (c[1] - a[1]) * (c[1] - b[1]) <= 0.0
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
	// Each azeotrope, minimum or maximum boiling, x A's mole fraction.
	mut rows := [][]f64{}
	mut labels := []string{}
	if azs := field(doc, 'azeotropes') {
		if azs is []json2.Any {
			for a in azs {
				rows << [number_at(a, 'x'), number_at(a, 't'), number_at(a, 'p')]
				minimum := if v := field(a, 'minimum_boiling') { v is bool && v } else { false }
				labels << if minimum {
					'minimum-boiling azeotrope'
				} else {
					'maximum-boiling azeotrope'
				}
			}
		}
	}
	out << table_json('azeotropes', 'azeotrope', [Column{
		name: 'x'
	}, col('T', 'K'), col('P', 'Pa')], labels, rows, set)
	return out
}

// water_tables are a steam table's state: T and P, then per kg each
// property the report gives, null where it has none (μ and λ beyond IAPWS's
// range).
fn water_tables(report string, set UnitSet) []string {
	doc := json2.decode[json2.Any](report) or { return [] }
	per_kg := field(doc, 'per_kg') or { json2.Any(map[string]json2.Any{}) }
	cols := [col('T', 'K'), col('P', 'Pa'), col('rho', 'kg/m3'), col('v', 'm3/kg'), col('h', 'J/kg'),
		col('s', 'J/(kg K)'), col('u', 'J/kg'), col('cv', 'J/(kg K)'), col('cp', 'J/(kg K)'),
		col('w', 'm/s'), col('mu', 'Pa s'), col('lambda', 'W/(m K)')]
	mut row := [number_at(doc, 'T'), number_at(doc, 'P')]
	for c in cols[2..] {
		row << number_at(per_kg, c.name)
	}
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
