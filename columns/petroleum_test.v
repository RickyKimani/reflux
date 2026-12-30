module columns

import flowsheet
import flowsheet.tangentcheck
import math
import os

// Columns on petroleum cuts (M16's step 10): the two of Seader, Henley and Roper's that
// M7 left for want of a cut, each product beside the book's; a distillation curve's name
// in a column's specifications, which is its cuts' together; and the way in from an
// easier specification for a column with one end (continuation.v).

const oil_lbmol_h = 0.45359237 / 3.6 // mol/s

const oil_folder = os.join_path(@VMODROOT, 'testdata', 'flowsheets')

fn oil_file(name string) !flowsheet.Loaded {
	return flowsheet.load(os.join_path(oil_folder, '${name}.toml'), makers: makers())
}

fn oil_fahrenheit(t f64) f64 {
	return (t - 273.15) * 1.8 + 32.0
}

// oil_beside holds each component's flow, lbmol/h, to within its limit of the book's.
fn oil_beside(what string, s flowsheet.Stream, book []f64, limits []f64) {
	for i, want in book {
		got := s.flows[i] / oil_lbmol_h
		assert math.abs(got - want) <= limits[i], '${what}, component ${i}: ${got} lbmol/h, and the book has ${want}'
	}
}

// Example 10.4 (Figure 10.17), solved there by the sum-rates method, and Example 10.8
// (Table 10.2), by hand and by two programs. The book says neither the oil's boiling
// point nor its density, so the file's are ours, and its models are other ones: the
// limits are how far reflux's answers are from the book's, which can't grow.
fn test_seaders_absorbers() {
	l := oil_file('oil_absorber')!
	sol := l.solve()!
	dry, rich := sol.streams['dry gas'], sol.streams['rich']
	oil_beside('lean gas', dry, [147.64, 276.03, 105.42, 1.18, 0.21, 0.05], [0.5, 2.3, 2.1, 0.6,
		0.06, 0.33])
	oil_beside('rich oil', rich, [12.36, 93.97, 134.58, 23.87, 5.57, 164.12], [0.5, 2.3, 2.1, 0.6,
		0.06, 0.33])
	assert math.abs(oil_fahrenheit(dry.t) - 150.0) <= 0.1
	assert math.abs(oil_fahrenheit(rich.t) - 143.7) <= 0.1

	// Table 10.2's overhead by its three ways: tabulated K's, Chao and Seader's, SRK.
	over, bottoms := sol.streams['overhead'], sol.streams['rich oil']
	assert math.abs(bottoms.total() / oil_lbmol_h - 770.0) <= 1e-7
	book := [[159.99, 337.96, 31.79, 0.04, 0.17, 0.05], [159.98, 333.52, 36.08, 0.06, 0.21, 0.15],
		[159.99, 341.57, 28.12, 0.04, 0.18, 0.10]]
	for i in 0 .. 6 {
		got := over.flows[i] / oil_lbmol_h
		low := math.min(book[0][i], math.min(book[1][i], book[2][i]))
		high := math.max(book[0][i], math.max(book[1][i], book[2][i]))
		// Within the spread of the book's own three, but for the oil.
		slack := if i == 5 { 0.1 } else { 0.01 }
		assert got >= low - slack && got <= high + slack, 'component ${i}: ${got}'
	}
	// 11,350,000, 10,980,000 and 15,640,000 Btu/h, at 346.4, 338.5 and 380.8 °F.
	duty := sol.units.filter(it.name == 'reboiled absorber')[0].energy[0].rate * 3600.0 / 1055.05585262
	assert math.abs(duty - 11350000.0) <= 100000.0, '${duty} Btu/h'
	assert math.abs(oil_fahrenheit(bottoms.t) - 346.4) <= 2.0, '${oil_fahrenheit(bottoms.t)} °F'
}

// oil_column is a file's column as its unit builds it, at specs of the test's own.
fn oil_column(l flowsheet.Loaded, name string, specs []string) !Column {
	mut fed := map[string]flowsheet.Stream{}
	for f in l.sheet.feeds {
		fed[f.name] = f.stream
	}
	for p in l.sheet.units {
		if p.unit is ColumnUnit && p.unit.name == name {
			mut u := p.unit as ColumnUnit
			u = ColumnUnit{
				...u
				config: Config{
					...u.config
					specs: specs
				}
			}
			return u.column(l.fluid, p.inlets.map(fed[it]))!
		}
	}
	return error('no column ${name}')
}

// A reboiled absorber asked for its bottoms wanders from its own start, and is reached
// from a boil-up ratio of 1. Its answer is the column's at the duty it found, which it
// finds from its own start.
fn test_from_an_easier_specification() {
	text := os.read_file(os.join_path(oil_folder, 'oil_absorber.toml'))!
	// Fewer stages, so that it's quick: they wander as the thirteen do.
	fewer := text.replace('stages = 13', 'stages = 5').replace('gas = 7 }', 'gas = 3 }')
	assert fewer.contains('stages = 5') && fewer.contains('gas = 3 }')
	l := flowsheet.load_text(fewer, makers: makers())!
	name := 'reboiled absorber'
	asked := oil_column(l, name, ['bottoms.F = 770 lbmol/h'])!
	a := asked.solve()!
	assert a.method == 'Naphtali–Sandholm, from boilup_ratio = 1', a.method
	assert a.fallback == 'nothing reached its spec from its own start'
	assert a.checked.spec <= check_tol
	by_duty := oil_column(l, name, ['reboiler.duty = ${a.u[asked.qr]:.17g} W'])!
	b := by_duty.solve()!
	assert !b.method.contains('from boilup_ratio')
	for q in 0 .. a.x.len {
		assert math.abs(a.x[q] - b.x[q]) <= 1e-8 * math.abs(b.x[q]), 'variable ${q}'
	}
	// Not where it's asked not to.
	mut why := ''
	asked.solve(second_start: false) or { why = err.msg() }
	assert why != '' && !why.contains('boilup_ratio'), why
	// What can't be had at any boil-up is refused as it was, with how far it got.
	why = ''
	oil_column(l, name, ['bottoms.F = 1200 lbmol/h'])!.solve() or { why = err.msg() }
	assert why.contains('; and from boilup_ratio = 1, its spec was met'), why
	assert why.contains(' % of the way'), why
	// An absorber has no spec to be led to, and one with two isn't.
	absorber := oil_column(l, 'absorber', [])!
	none_met := NewtonParams{
		max_iterations: 1
	}
	why = ''
	absorber.solve(newton: none_met) or { why = err.msg() }
	assert why != '' && !why.contains('spec'), why
}

// Where two specifications fix the top's flow by a balance, a curve's cuts are one thing in
// it: what the feeds bring of all of them, less what the bottoms keep, over their fraction.
fn test_a_balance_on_a_curve() {
	l := oil_file('naphtha_stabiliser')!
	fixed := oil_column(l, 'stabiliser', ['distillate.x[naphtha] = 0.01',
		'bottoms.n[naphtha] = 0.997*feeds.n[naphtha]'])!
	assert math.abs(fixed.top_by_balance() - 0.003 * 85.0 / 0.01) <= 1e-9
	// The curve and its first cut begin at one component, and aren't one thing.
	other := oil_column(l, 'stabiliser', ['distillate.x[naphtha] = 0.01',
		'distillate.n[naphtha_1] = 0.2 mol/s'])!
	assert other.top_by_balance() == 0.0
}

const oil_sum = [1, 2, 3, 4, 5, 6]

// oil_written is a curve's cuts added up as a specification writes them out.
fn oil_written(family string) string {
	return '(' + oil_sum.map('${family}[naphtha_${it}]').join(' + ') + ')'
}

// A curve's name in a column's specifications is its cuts' together: each answer is the
// one with them written out, in as many iterations, since each row and its derivatives
// are the same.
fn test_a_curves_name_is_its_cuts_together() {
	l := oil_file('naphtha_stabiliser')!
	for specs in [
		['distillate.x[naphtha] = 0.01', "bottoms.x['n-butane'] = 0.01"],
		['distillate.n[naphtha] = 0.2 mol/s', 'reflux_ratio = 1.5'],
		['bottoms.n[naphtha] = 0.997*feeds.n[naphtha]', 'bottoms.x[naphtha] = 0.985'],
	] {
		short := oil_column(l, 'stabiliser', specs)!
		long := oil_column(l, 'stabiliser', specs.map(it.replace_each([
			'distillate.x[naphtha]',
			oil_written('distillate.x'),
			'distillate.n[naphtha]',
			oil_written('distillate.n'),
			'bottoms.n[naphtha]',
			oil_written('bottoms.n'),
			'bottoms.x[naphtha]',
			oil_written('bottoms.x'),
			'feeds.n[naphtha]',
			oil_written('feeds.n'),
		])))!
		a, b := short.solve()!, long.solve()!
		for q in 0 .. a.x.len {
			assert math.abs(a.x[q] - b.x[q]) <= 1e-9 * math.abs(b.x[q]), '${specs}, variable ${q}'
		}
		// Each spec's row, and its derivatives by every variable, at one state.
		mut c1, mut d1 := [][]f64{}, [][]f64{}
		mut c2, mut d2 := [][]f64{}, [][]f64{}
		for _ in 0 .. short.nb {
			c1 << []f64{len: short.nvar}
			d1 << []f64{len: short.nb}
			c2 << []f64{len: short.nvar}
			d2 << []f64{len: short.nb}
		}
		first := short.nb - specs.len
		g1 := short.spec_rows(a.x, a.u, true, mut c1, mut d1, first)
		g2 := long.spec_rows(a.x, a.u, true, mut c2, mut d2, first)
		mut moved := 0
		for k in 0 .. specs.len {
			assert math.abs(g1[k] * short.specs.specs[k].scale - g2[k] * long.specs.specs[k].scale) <= 1e-10
			for q in 0 .. short.nvar {
				x := c1[first + k][q] * short.specs.specs[k].scale
				y := c2[first + k][q] * long.specs.specs[k].scale
				assert math.abs(x - y) <= 1e-13, '${specs[k]} by variable ${q}: ${x} ${y}'
				if x != 0.0 {
					moved++
				}
			}
		}
		assert moved > 0
	}
}

// A curve may ask for no more of itself than the feeds bring, and says so by its name.
fn test_what_a_curves_name_cant_ask() {
	l := oil_file('naphtha_stabiliser')!
	for specs, want in {
		'bottoms.n[naphtha] = 90 mol/s|reflux_ratio = 2':   'naphtha is asked for at 90 mol/s, and its feeds bring 85 mol/s of it'
		'bottoms.x[naphtha] = 1.2|reflux_ratio = 2':        'bottoms is asked for with a mole fraction of 1.2 of naphtha'
		'bottoms.F = 95 mol/s|bottoms.x[naphtha] = 0.95':   'bottoms is asked for at 95 mol/s with a mole fraction of 0.95 of naphtha, which takes 90.25 mol/s of it, and its feeds bring 85 mol/s'
		'bottoms.n[naptha] = 80 mol/s|reflux_ratio = 2':    'naphtha'
		'bottoms.n[naphtha_7] = 80 mol/s|reflux_ratio = 2': 'did you mean naphtha_1'
	} {
		col := oil_column(l, 'stabiliser', specs.split('|')) or {
			assert err.msg().contains(want), err.msg()
			continue
		}
		col.solve() or {
			assert err.msg().contains(want), err.msg()
			continue
		}
		assert false, specs
	}
}

// The column's exact derivatives with a curve's name in its specifications, by each
// feed's flows, P and enthalpy and by its table's numbers, against differences.
fn test_a_curves_name_in_the_derivatives() {
	text := os.read_file(os.join_path(oil_folder, 'naphtha_stabiliser.toml'))!.all_before('[study.butane]')
	fewer := text.replace('cuts = 6', 'cuts = 2').replace('stages = 14', 'stages = 7').replace('raw = 6 }',
		'raw = 4 }').replace("bottoms.x['n-butane'] = 0.01", "bottoms.n['n-butane'] = 0.02*feeds.n[naphtha]").replace('distillate.x[naphtha] = 0.01',
		'distillate.x[naphtha] = 0.03')
	assert fewer.contains('0.02*feeds.n[naphtha]') && fewer.contains('= 0.03"')
	tangentcheck.hold(flowsheet.load_text(fewer, makers: makers())!, 'stabiliser', {
		'': tangentcheck.Limits{
			off:      1e-5
			conserve: 1e-12
		}
	})!
}
