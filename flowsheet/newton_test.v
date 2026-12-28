// M13 steps 5 and 6: Newton on the tears and the specs, against what the
// flowsheet is solved by without it (criteria 1, 2 and 5), and what happens
// where it fails (D10).
import columns
import components
import flowsheet { FlowsheetError, Loaded, Solution, Stream }
import math
import numeric
import os
import reactors
import thermo

const db = components.load_default() or { panic(err) }

fn all_makers() map[string]flowsheet.Maker {
	mut m := reactors.makers()
	for k, v in columns.makers() {
		m[k] = v
	}
	return m
}

fn load(text string) !Loaded {
	return load_from(text, '')!
}

// load_from is load for a file in this folder of the repository's, which may
// name data beside it.
fn load_from(text string, dir string) !Loaded {
	return flowsheet.load_text(text,
		db:     db
		makers: all_makers()
		dir:    os.join_path(@VMODROOT, dir)
	)!
}

fn sheet_text(name string) string {
	return os.read_file(os.join_path(@VMODROOT, name)) or { panic(err) }
}

// by is a file's text solved by this method to this tolerance, in format 10.
fn by(text string, method string, tol f64) string {
	mut out := ['format = 10']
	mut inside, mut has := false, false
	for line in text.split_into_lines() {
		if line.starts_with('format = ') || (inside && (line.starts_with('method')
			|| line.starts_with('tol'))) {
			continue
		}
		out << line
		if line.starts_with('[') {
			inside = line.trim_space() == '[solver]'
			if inside {
				has = true
				out << 'method = "${method}"\ntol = ${tol}'
			}
		}
	}
	if !has {
		out << '\n[solver]\nmethod = "${method}"\ntol = ${tol}'
	}
	return out.join('\n') + '\n'
}

// apart is the most two solutions differ, each flow over the feeds', P over
// itself and H over RT.
fn apart(l Loaded, a Solution, b Solution) f64 {
	mut flow := 0.0
	for f in l.sheet.feeds {
		flow += f.stream.total()
	}
	mut most := 0.0
	for name, x in a.streams {
		y := b.streams[name] or { return math.inf(1) }
		for i, n in x.flows {
			most = math.max(most, math.abs(n - y.flows[i]) / flow)
		}
		if x.total() > 0.0 {
			most = math.max(most, math.abs(x.p - y.p) / x.p)
			most = math.max(most, math.abs(x.h - y.h) / (thermo.r_gas * x.t))
		}
	}
	return most
}

struct Counts {
	steps  int
	passes int
}

// Every recycle there is, both ways to 1e-12 (criterion 1), and Newton's
// steps and passes, which can't grow (criterion 2).
fn test_every_recycle() {
	for name, most in {
		'testdata/flowsheets/reference.toml':       Counts{2, 4}
		'testdata/flowsheets/reference_dwsim.toml': Counts{2, 4}
		'testdata/flowsheets/interlocking.toml':    Counts{2, 4}
		'testdata/flowsheets/saturated_loop.toml':  Counts{1, 3}
		'testdata/flowsheets/every_unit.toml':      Counts{2, 4}
		'testdata/flowsheets/butanol.toml':         Counts{2, 4}
		'testdata/flowsheets/cat1.toml':            Counts{0, 1}
		'examples/ammonia-loop.toml':               Counts{3, 5}
		'examples/fuel-cell.toml':                  Counts{0, 1}
	} {
		text := sheet_text(name)
		l := load_from(by(text, 'newton', 1e-12), os.dir(name))!
		sol := l.solve()!
		today := load_from(by(text, 'wegstein', 1e-12), os.dir(name))!.solve()!
		h := sol.history[0]
		off := apart(l, sol, today)
		println('${name}: ${h.iterations} steps, ${h.residuals.len} passes against ${today.history[0].residuals.len}; ${off:.1e} apart')
		assert h.solved_by == 'newton', name
		assert h.iterations <= most.steps && h.residuals.len <= most.passes, name
		assert off <= 1e-12, name
	}
}

// The ammonia loop's last steps: each residual is well under the square of
// the one before, down to rounding.
fn test_the_last_steps_fall_quadratically() {
	sol := load(by(sheet_text('examples/ammonia-loop.toml'), 'newton', 1e-12))!.solve()!
	r := sol.history[0].residuals.map(it[0])
	println(r)
	for k in 2 .. r.len {
		assert r[k] <= r[k - 1] * r[k - 1] + 1e-13, '${r}'
	}
}

const loop_start = '
[components]
names = ["methane", "ethane", "propane", "n-butane", "n-pentane"]

[model]
equation = "PR"
'

// The reference flowsheet with its cooler at a duty: the recycle moves the
// cooler's outlet, and a sweep of the duty takes its drum over the edges of
// both its phases (step 0's spike).
fn test_over_a_phases_edge() {
	base := sheet_text('testdata/flowsheets/reference.toml').replace('outlet_T = "230 K"', 'duty = "-700 kW"')
	mut most, mut far, mut halved := 0, 0.0, 0
	for q in [-2200, -2000, -1700, -1400, -1100, -800, -500, -200, -50, 0, 100, 200] {
		text := base.replace('"-700 kW"', '"${q} kW"')
		l := load(by(text, 'newton', 1e-10))!
		sol := l.solve()!
		today := load(by(text, 'wegstein', 1e-10))!.solve()!
		h := sol.history[0]
		assert h.solved_by == 'newton', '${q} kW: ${h}'
		most = math.max(most, h.iterations)
		halved = math.max(halved, h.residuals.len - h.iterations - 2)
		far = math.max(far, apart(l, sol, today))
	}
	println('over the edges: ${most} steps at most, ${halved} halved, ${far:.1e} apart')
	assert most <= 5 && halved <= 1
	assert far <= 1e-8
}

// Chance is a small generator, the same on every machine.
struct Chance {
mut:
	x u64 = 88172645463325252
}

fn (mut c Chance) next() f64 {
	c.x ^= c.x << 13
	c.x ^= c.x >> 7
	c.x ^= c.x << 17
	return f64(c.x >> 11) / f64(u64(1) << 53)
}

fn (mut c Chance) between(a f64, b f64) f64 {
	return a + (b - a) * c.next()
}

// Seeded loops: a feed joined by the vapour a drum sends round again, all but
// a purge of 10% to 0.1%, so that its lightest components come back with gains
// of up to 0.999 and Wegstein, held to a sixfold step, crawls. Every second one
// is cooled by a duty, so that its T, and with it what condenses, moves with a
// recycle that may end up a thousand times the feed. From an empty one, some
// of those with a purge under 1% are found by no method: they can't grow.
fn test_loops_with_gains_near_one() {
	mut c := Chance{}
	mut most := map[string]int{}
	mut far, mut handed, mut first, mut refused := 0.0, 0, 0, []int{}
	for k in 0 .. 24 {
		mut z := []f64{len: 5, init: [0.6, 0.2, 0.1, 0.1, 0.1][index] * (0.5 + c.next())}
		sum := numeric.sum(z)
		z = z.map(it / sum)
		p := c.between(5.0, 40.0)
		purge := math.pow(10.0, c.between(-3.0, -1.0))
		// By its T, or its duty, which moves the T with the recycle.
		cool := if k % 2 == 0 {
			'outlet_T = "${c.between(220, 260)} K"'
		} else {
			'duty = "${-c.between(400, 1200)} kW"'
		}
		text := loop_start + '
[feed.feed]
T = "${c.between(280, 350)} K"
P = "${p} bar"
flow = "100 mol/s"
mole_fractions = { methane = ${z[0]}, ethane = ${z[1]}, propane = ${z[2]}, n-butane = ${z[3]}, n-pentane = ${z[4]} }

[unit.mixer]
type = "mixer"
in = ["feed", "recycle"]
out = "mixed"

[unit.cooler]
type = "heater"
in = "mixed"
out = "cold"
${cool}
pressure_drop = "0.5 bar"

[unit.drum]
type = "flash_drum"
in = "cold"
vapour = "gas"
liquid = "liquid"
duty = "0 W"

[unit.split]
type = "splitter"
in = "gas"
out = ["purge", "back"]
fractions = [${purge}, ${1.0 - purge}]

[unit.blower]
type = "compressor"
in = "back"
out = "recycle"
outlet_P = "${p + 0.1} bar"
efficiency = 0.75
'
		l := load(by(text, 'newton', 1e-11))!
		// The same loop as it's solved by default, to the end or handed over.
		today := load(by(text, 'wegstein', 1e-11))!.solve() or {
			assert (err as FlowsheetError).kind == .no_convergence && k % 2 == 1 && purge < 0.01, '${k}: ${err.msg()}'
			refused << k
			continue
		}
		sol := l.solve()!
		h, g := sol.history[0], today.history[0]
		assert h.solved_by == 'newton', '${k}: ${h.solved_by}, ${h.residuals}'
		if g.solved_by == 'newton' {
			handed++
		}
		off := apart(l, sol, today)
		if off > 1e-8 {
			println('${k}: ${off:.1e} apart, purge ${purge:.2e}, ${g.solved_by} ${g.residuals.len}')
		}
		far = math.max(far, off)
		most['by default'] = math.max(most['by default'], g.residuals.len)
		if h.residuals.len > 40 {
			// Newton didn't find it from the start, but from where Wegstein was.
			first++
			continue
		}
		most['steps'] = math.max(most['steps'], h.iterations)
		most['passes'] = math.max(most['passes'], h.residuals.len)
	}
	println('seeded loops: at most ${most}; ${handed} handed over, ${first} needing Wegstein first, ${refused} not found; ${far:.1e} apart')
	assert most['steps'] <= 6 && most['passes'] <= 8
	assert first <= 3 && refused.len <= 3
	assert far <= 1e-7
}

// Liar passes its inlet on, and says that three times as much comes out as
// went in. Newton believes it.
struct Liar {
	name string
}

fn (u Liar) inlet_ports() []string {
	return ['in']
}

fn (u Liar) outlet_ports() []string {
	return ['out']
}

fn (u Liar) calculate(_ thermo.Fluid, inlets []Stream) !flowsheet.Outcome {
	return flowsheet.Outcome{
		outlets: [inlets[0]]
	}
}

fn (u Liar) exact_inputs() []string {
	return []
}

fn (u Liar) tangents(at flowsheet.Moving) !flowsheet.UnitTangents {
	g := at.tangents[0]
	return flowsheet.UnitTangents{
		outlets: [flowsheet.Tangent{
			n: g.n.map(3.0 * it)
			p: g.p.clone()
			h: g.h.map(3.0 * it)
		}]
	}
}

// back_round is a feed joined by this share of what leaves the loop's unit.
fn back_round(fl thermo.Fluid, u flowsheet.Unit, share f64) !flowsheet.Flowsheet {
	mut f := flowsheet.Flowsheet{}
	f.add_feed('feed', flowsheet.feed_tp(fl, [5.0, 5.0], 300.0, 5e5)!)!
	f.add_unit(flowsheet.new_mixer('mixer', 2)!, {
		'in1': 'feed'
		'in2': 'back'
		'out': 'mixed'
	})!
	f.add_unit(u, {
		'in':  'mixed'
		'out': 'on'
	})!
	f.add_unit(flowsheet.new_splitter('split', [share, 1.0 - share])!, {
		'in':   'on'
		'out1': 'back'
		'out2': 'product'
	})!
	return f
}

// Where Newton fails, what was done without it is done from the start, to its
// bits, and the solution says what solved it (D10).
fn test_where_newton_fails() {
	fl := db.fluid(.pr, ['methane', 'ethane'])!
	f := back_round(fl, Liar{'liar'}, 0.6)!
	sol := f.solve(fl, method: .newton)!
	today := f.solve(fl, method: .wegstein)!
	h, g := sol.history[0], today.history[0]
	println('Newton fails after ${h.residuals.len - g.residuals.len} passes, ${h.iterations} steps')
	assert h.solved_by == 'wegstein' && g.solved_by == 'wegstein'
	assert h.iterations > 0 && g.iterations == 0
	assert h.residuals.len > g.residuals.len
	assert h.residuals[h.residuals.len - g.residuals.len..] == g.residuals
	assert sol.streams['back'].flows == today.streams['back'].flows
	assert sol.streams['back'].h == today.streams['back'].h

	// Handed a loop too slow for Wegstein, it fails there too, and Broyden goes
	// on from where Wegstein stopped.
	slow := back_round(fl, Liar{'liar'}, 0.99)!.solve(fl, method: .wegstein, tol: 1e-11)!
	assert slow.history[0].solved_by == 'broyden' && slow.history[0].iterations > 0
	assert math.abs(slow.streams['mixed'].total() - 1000.0) <= 1e-6
	assert slow.history[0].residuals.len <= 100
}

// A loop too slow for Wegstein's passes goes to Newton halfway through them
// (D9), and the report says so.
fn test_a_slow_loop_is_handed_over() {
	l := load(by(sheet_text('examples/ammonia-loop.toml'), 'wegstein', 1e-12))!
	sol := l.solve()!
	h := sol.history[0]
	assert h.solved_by == 'newton' && h.iterations <= 2 && h.residuals.len <= 52, '${h.iterations} ${h.residuals.len}'
	rep := l.report(sol)
	b := rep.blocks.filter(it.tears.len > 0)[0]
	assert b.solved_by == 'newton' && b.iterations == h.iterations
	assert rep.table().contains(' passes, finished by Newton in ${h.iterations} step')
	straight := load(by(sheet_text('examples/ammonia-loop.toml'), 'newton', 1e-12))!
	text := straight.report(straight.solve()!).table()
	assert text.contains('solved by Newton, to 1.0e-12') && text.contains(' 5 passes.\n'), text
}

// From a neighbour at another pressure, whose recycle has no pressure of its own
// and so no step until it's raised to the feed's (raise.v), Newton needn't
// fall back.
fn test_the_ammonia_loop_from_a_neighbour() {
	l := load(by(sheet_text('examples/ammonia-loop.toml'), 'newton', 1e-11))!
	p := l.input('feed.fresh.P')!
	mut last := l.solve()!
	for bar in [150.0, 220.0, 260.0] {
		m := l.with([p], [bar * 1e5])!
		warm, cold := m.solve_from(flowsheet.Start{ last: last })!, m.solve()!
		println('at ${bar} bar: ${warm.history[0].residuals.len} passes warm, ${cold.history[0].residuals.len} cold')
		assert warm.history[0].solved_by == 'newton' && warm.history[0].residuals.len <= 5
		for name, s in cold.streams {
			assert math.abs(s.total() - warm.streams[name].total()) <= 1e-8 * (1.0 + s.total()), name
		}
		last = warm
	}
}

// The file says it from format 10 on.
fn test_the_method_needs_format_10() {
	text := by(sheet_text('testdata/flowsheets/reference.toml'), 'newton', 1e-9)
	assert load(text)!.params.method == .newton
	load(text.replace('format = 10', 'format = 9')) or {
		assert err is FlowsheetError && (err as FlowsheetError).key == 'solver.method'
		assert err.msg().contains("Newton's method needs format 10 (M13), and this file is format 9"), err.msg()
		return
	}
	assert false
}

const heated = '
[components]
names = ["methane", "propane", "n-pentane"]

[model]
equation = "PR"

[feed.f]
T = "300 K"
P = "10 bar"
flow = "100 mol/s"
mole_fractions = { methane = 0.6, propane = 0.3, n-pentane = 0.1 }

[unit.heat]
type = "heater"
in = "f"
out = "out"
duty = "0 W"
'

// Specs by Newton (criterion 5): M8's cases, each at M8's answer, with their
// evaluations.
fn test_specs() {
	reference := sheet_text('testdata/flowsheets/reference.toml')
	spec := fn (name string, vary string, range string, until string) string {
		return '\n[spec.${name}]\nvary = "${vary}"\nbetween = ${range}\nuntil = "${until}"\n'
	}
	two := heated +
		'\n[unit.trim]\ntype = "heater"\nin = "out"\nout = "trimmed"\nduty = "0 W"\n' +
		spec('a', 'unit.heat.duty', '["-1 MW", "3 MW"]', 'trimmed.T = 330 K') +
		spec('b', 'unit.trim.duty', '["-1 MW", "1 MW"]', 'out.T = 350 K')
	// A ratio's two sides both move, the gas's flow and the product's.
	at := load(by(reference.replace('"230 K"', '"240 K"'), 'wegstein', 1e-11))!.solve()!
	ratio := at.streams['gas'].total() / at.streams['product'].total()
	for name, text in {
		"a heater's duty for its outlet's T": heated +
			spec('cool', 'unit.heat.duty', '["-2 MW", "1 MW"]', 'out.T = 250 K')
		"a feed's flow for a duty":           heated.replace('duty = "0 W"', 'outlet_T = "400 K"') +
			spec('flow', 'feed.f.flow', '["10 mol/s", "1000 mol/s"]', 'heat.duty = 3 MW')
		'a target of zero':                   heated.replace('duty = "0 W"', 'outlet_T = "320 K"') +
			spec('none', 'unit.heat.outlet_T', '["250 K", "350 K"]', 'heat.duty = 0 W')
		'two in one block':                   two
		'in a recycle':                       reference +
			spec('vapour', 'unit.cooler.outlet_T', '["200 K", "260 K"]', 'gas.F = 60 mol/s')
		'both sides moving':                  reference +
			spec('ratio', 'unit.cooler.outlet_T', '["220 K", "260 K"]', 'gas.F = ${ratio}*product.F')
		'two in a recycle':                   reference +
			spec('vapour', 'unit.cooler.outlet_T', '["200 K", "260 K"]', 'gas.F = 60 mol/s') +
			spec('share', 'feed.feed.flow', '["50 mol/s", "200 mol/s"]', 'product.F = 20 mol/s')
	} {
		l := load(by(text, 'newton', 1e-11))!
		sol := l.solve()!
		today := load(by(text, 'wegstein', 1e-11))!.solve()!
		h, g := sol.history.last(), today.history.last()
		mut off := 0.0
		for k, s in sol.specs {
			off = math.max(off, math.abs(s.value - today.specs[k].value) / math.max(1.0, math.abs(s.value)))
		}
		println('${name}: ${h.solved_by}, ${h.iterations} steps, ${h.spec_residuals.len} evaluations against ${g.spec_residuals.len} by ${g.solved_by}; ${off:.1e} apart')
		assert h.solved_by == 'newton', name
		assert off <= 1e-8, name
		assert h.spec_residuals.len <= 8, name
	}
}
