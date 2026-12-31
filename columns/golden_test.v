// The golden flowsheets with columns (M7, step 8 on): each report in
// testdata/flowsheets/golden/columns/ is tools/golden.vsh's, and solving it
// again gives the same to 1e-9 of each value's scale, as flowsheet's and
// reactors' golden tests hold theirs: T and P of themselves, a flow of the
// feeds, H of RT, S of R and a duty of F·RT; the same warnings; and each
// column's and extractor's stages, T of itself, each fraction to 1e-9, and each shortcut
// column's design to 1e-9 of itself.
import columns
import flowsheet { Report }
import json2
import math
import os
import reactors
import thermo

const golden_dir = os.join_path(@VMODROOT, 'testdata', 'flowsheets', 'golden', 'columns')

fn close(got f64, want f64, scale f64, at string) {
	assert math.abs(got - want) <= 1e-9 * scale, '${at}: ${got} against ${want}'
}

fn makers() map[string]flowsheet.Maker {
	mut m := columns.makers()
	for kind, maker in reactors.makers() {
		m[kind] = maker
	}
	return m
}

fn test_every_golden_flowsheet_with_columns_solves_to_its_results() {
	files := os.ls(golden_dir)!.filter(it.ends_with('.json'))
	assert files.len == 8, '${files}'
	mut extractors := 0
	for f in files {
		want := json2.decode[Report](os.read_file(os.join_path(golden_dir, f))!)!
		assert want.file == 'testdata/flowsheets/${f.all_before('.json')}.toml'
		assert want.reflux == flowsheet.version(), '${f} was written by ${want.reflux}: run tools/golden.vsh for ${flowsheet.version()}'
		l := flowsheet.load(os.join_path(@VMODROOT, want.file), makers: makers())!
		got := l.report(l.solve()!)
		assert got.streams.map(it.name) == want.streams.map(it.name), f
		assert got.units.map(it.name) == want.units.map(it.name), f
		mut feed := 0.0
		for w in want.streams {
			if w.from == none {
				feed += w.molar_flow
			}
		}
		rt := thermo.r_gas * got.streams[0].t
		for k, w in want.streams {
			g := got.streams[k]
			at := '${f} ${w.name}'
			close(g.t, w.t, w.t, '${at} T')
			close(g.p, w.p, w.p, '${at} P')
			close(g.h, w.h, rt, '${at} H')
			close(g.s, w.s, thermo.r_gas, '${at} S')
			for i, x in w.molar_flows {
				close(g.molar_flows[i], x, feed, '${at} flow ${i}')
			}
		}
		for k, w in want.units {
			g := got.units[k]
			assert g.warnings == w.warnings, '${f} ${w.name}: ${g.warnings}'
			for i, e in w.energy {
				close(g.energy[i].rate, e.rate, feed * rt, '${f} ${w.name} ${e.name}')
			}
			if wc := w.column {
				gc := g.column or { panic('${f} ${w.name}: no column') }
				assert gc.stages.len == wc.stages.len
				for j, s in wc.stages {
					close(gc.stages[j].t, s.t, s.t, '${f} ${w.name} stage ${j + 1} T')
					for i, x in s.x {
						close(gc.stages[j].x[i], x, 1.0, '${f} ${w.name} stage ${j + 1} x ${i}')
						close(gc.stages[j].y[i], s.y[i], 1.0, '${f} ${w.name} stage ${j + 1} y ${i}')
					}
				}
			}
			if wx := w.extractor {
				gx := g.extractor or { panic('${f} ${w.name}: no stages') }
				assert gx.stages.len == wx.stages.len
				for j, s in wx.stages {
					at := '${f} ${w.name} stage ${j + 1}'
					close(gx.stages[j].t, s.t, s.t, '${at} T')
					close(gx.stages[j].raffinate, s.raffinate, feed, '${at} raffinate')
					close(gx.stages[j].extract, s.extract, feed, '${at} extract')
					for i, x in s.x {
						close(gx.stages[j].x[i], x, 1.0, '${at} x ${i}')
						close(gx.stages[j].y[i], s.y[i], 1.0, '${at} y ${i}')
					}
				}
				assert gx.taken.map(it.component) == wx.taken.map(it.component)
				assert gx.lost.map(it.component) == wx.lost.map(it.component)
				extractors++
			}
			if ws := w.shortcut {
				gs := g.shortcut or { panic('${f} ${w.name}: no shortcut design') }
				close(gs.n_min, ws.n_min, ws.n_min, '${f} ${w.name} N_min')
				close(gs.r_min, ws.r_min, ws.r_min, '${f} ${w.name} R_min')
				close(gs.n, ws.n, ws.n, '${f} ${w.name} N')
				assert gs.feed_stage == ws.feed_stage
			}
		}
	}
	assert extractors == 2
}
