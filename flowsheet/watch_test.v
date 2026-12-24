// M14 step 5 (D14): a solve watched as it goes and stopped. A watcher hears
// every evaluation the history keeps, in order, and changes no bit of the
// answer; told to stop, the solve starts no other pass and says it was
// cancelled; and --trace's live layout is Report.trace's.
import components
import flowsheet { Began, FlowsheetError, Loaded, Pass }
import os

const db = components.load_default() or { panic(err) }

fn flowsheet_text(name string) string {
	return os.read_file(os.join_path(@VMODROOT, 'testdata', 'flowsheets', name)) or { panic(err) }
}

fn load(text string) !Loaded {
	return flowsheet.load_text(text, db: db)!
}

// with_spec is the reference flowsheet in format 3, a spec inside its
// recycle: tears and a spec in one block.
fn with_spec() string {
	return flowsheet_text('reference.toml').replace('format = 1', 'format = 3') + '
[spec.vapour]
vary = "unit.cooler.outlet_T"
between = ["200 K", "260 K"]
until = "gas.F = 60 mol/s"
'
}

// heater_spec is a feed and a heater whose duty a spec sets: a block of
// a spec alone.
const heater_spec = 'format = 3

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

[spec.cool]
vary = "unit.heat.duty"
between = ["-2 MW", "1 MW"]
until = "out.T = 250 K"
'

// two_specs is heater_spec's heater and a trim heater after it, two specs
// on the two in one block, met by Broyden together.
const two_specs = heater_spec.all_before('[spec.cool]') + '[unit.trim]
type = "heater"
in = "out"
out = "trimmed"
duty = "0 W"

[spec.a]
vary = "unit.heat.duty"
between = ["-1 MW", "3 MW"]
until = "trimmed.T = 330 K"

[spec.b]
vary = "unit.trim.duty"
between = ["-1 MW", "1 MW"]
until = "out.T = 350 K"
'

// two_blocks is heater_spec with a trim heater after it whose own spec is
// a block of its own: two blocks iterated, one after the other.
const two_blocks = heater_spec + '
[unit.trim]
type = "heater"
in = "out"
out = "trimmed"
duty = "0 W"

[spec.trim]
vary = "unit.trim.duty"
between = ["-1 MW", "1 MW"]
until = "trimmed.T = 240 K"
'

// Heard is a watcher that keeps all it hears, and stops after a number of
// passes, if it's given one.
struct Heard {
mut:
	began  []Began
	passes []Pass
	ended  []int
	asked  int
	after  int = -1
	// what was heard after it first said stop
	late int
	said bool
}

fn (mut h Heard) began(b Began) {
	h.began << b
}

fn (mut h Heard) passed(p Pass) {
	if h.said {
		h.late++
	}
	h.passes << p
}

fn (mut h Heard) ended(block int) {
	h.ended << block
}

fn (mut h Heard) stop() bool {
	h.asked++
	if h.after >= 0 && h.passes.len >= h.after {
		h.said = true
	}
	return h.said
}

// heard_rows are a block's rows as the watcher heard them: its tears' and
// its specs', each in order.
fn heard_rows(h Heard, block int) ([][]f64, [][]f64) {
	mut tears, mut specs := [][]f64{}, [][]f64{}
	for p in h.passes.filter(it.block == block) {
		if p.tears.len > 0 {
			tears << p.tears
		}
		if p.specs.len > 0 {
			specs << p.specs
		}
	}
	return tears, specs
}

// Every evaluation the history keeps is heard as it's made, in its block
// and in order, each block begun and ended once; and the answer is the
// same bits watched or not: the report, every number, byte for byte.
fn test_a_watcher_hears_every_pass_and_moves_no_bit() {
	for text in [flowsheet_text('reference.toml'), flowsheet_text('saturated_loop.toml'),
		flowsheet_text('interlocking.toml'), with_spec(), heater_spec, two_specs, two_blocks] {
		l := load(text)!
		plain := l.solve()!
		mut h := Heard{}
		watched := l.solve_watched(mut h)!
		assert l.report(watched).json() == l.report(plain).json()
		assert h.late == 0 && h.asked > 0
		mut k := 0
		for i, b in l.plan.blocks {
			if b.tears.len == 0 && b.specs.len == 0 {
				assert !h.began.any(it.block == i)
				continue
			}
			assert h.began[k].block == i && h.ended[k] == i
			assert h.began[k].tears == b.tears
			assert h.began[k].units == b.units.map(l.sheet.units[it].unit.name)
			assert h.began[k].specs == b.specs.map(l.specs[it].name)
			tears, specs := heard_rows(h, i)
			assert tears == watched.history[k].residuals
			assert specs == watched.history[k].spec_residuals
			numbers := h.passes.filter(it.block == i).map(it.number)
			for n, x in numbers {
				assert x == n + 1
			}
			k++
		}
		assert h.began.len == k && h.ended.len == k
	}
}

// Told to stop, a solve starts no other pass: it fails cancelled, with the
// passes it made in its history, the watcher having heard none after; and
// told before the first, it makes none.
fn test_a_stopped_solve_is_cancelled_within_a_pass() {
	for text in [flowsheet_text('reference.toml'), with_spec(), heater_spec, two_specs] {
		l := load(text)!
		for after in [0, 1, 3] {
			mut h := Heard{
				after: after
			}
			l.solve_watched(mut h) or {
				e := err as FlowsheetError
				assert e.kind == .cancelled, e.msg()
				// Every pass made: those the history keeps, and where specs'
				// Jacobian is found by differences, its evaluations too.
				assert e.reason.starts_with('cancelled, after ') && e.reason.ends_with(' passes'), e.reason
				made := e.reason.all_after('after ').all_before(' ').int()
				assert made >= after, e.reason
				if text in [flowsheet_text('reference.toml'), heater_spec] {
					assert made == after, e.reason
				}
				assert h.late == 0
				assert h.passes.len == after
				// The history is what was heard, block by block.
				assert e.history.len == h.began.len
				for i, hist in e.history {
					tears, specs := heard_rows(h, h.began[i].block)
					assert hist.residuals == tears && hist.spec_residuals == specs, '${after} ${text.len} ${hist.residuals} ${tears} ${hist.spec_residuals} ${specs}'
				}
				// Each block begun has ended, cancelled or not.
				assert h.ended.len == h.began.len
				continue
			}
			assert false, 'not stopped after ${after}'
		}
	}
}

// StopTrace traces, and stops before the first pass.
struct StopTrace {
mut:
	t flowsheet.Tracing
}

fn (mut s StopTrace) began(b Began) {
	s.t.began(b)
}

fn (mut s StopTrace) passed(p Pass) {
	s.t.passed(p)
}

fn (mut s StopTrace) ended(block int) {
	s.t.ended(block)
}

fn (mut s StopTrace) stop() bool {
	return true
}

// Lines keeps what's printed.
struct Lines {
mut:
	lines []string
}

fn (mut p Lines) line(s string) {
	p.lines << s
}

// --trace as it happens is the report's trace, line for line, where a
// block has tears alone or specs alone; a block with both has a column for
// each, its rows those of the two tables.
fn test_tracing_is_the_reports_trace() {
	for text in [flowsheet_text('reference.toml'), flowsheet_text('no_recycle.toml'), heater_spec,
		flowsheet_text('interlocking.toml')] {
		l := load(text)!
		mut out := Lines{}
		mut t := flowsheet.tracing(mut out)
		sol := l.solve_watched(mut t)!
		t.finish()
		assert out.lines.join('\n') + '\n' == l.report(sol).trace()
	}
	// A failed solve's passes, as main's --trace prints them.
	slow := load(flowsheet_text('reference.toml').replace('method = "wegstein"', 'method = "direct"\nmax_iterations = 3'))!
	mut out := Lines{}
	mut t := flowsheet.tracing(mut out)
	slow.solve_watched(mut t) or {
		t.finish()
		assert out.lines.join('\n') + '\n' == slow.failure(err).trace()
		assert out.lines.len == 5
	}
	// Stopped before its loop's first pass, as the failure's trace.
	mut none_out := Lines{}
	mut st := StopTrace{
		t: flowsheet.tracing(mut none_out)
	}
	ref := load(flowsheet_text('reference.toml'))!
	ref.solve_watched(mut st) or {
		st.t.finish()
		assert none_out.lines.join('\n') + '\n' == ref.failure(err).trace()
		assert none_out.lines.contains('  (no pass finished)')
	}
	// Tears and a spec together: solved by Broyden at once, each row with
	// both; and a target out of reach, whose nested retry's rows have one
	// group each, the other blank.
	out_of_reach := with_spec().replace('gas.F = 60 mol/s', 'gas.F = 200 mol/s')
	mut one_group := 0
	for text in [with_spec(), out_of_reach] {
		l := load(text)!
		mut both := Lines{}
		mut tb := flowsheet.tracing(mut both)
		l.solve_watched(mut tb) or { tb.finish() }
		head := both.lines.filter(it.starts_with('The loop of '))
		assert head.len == 1 && head[0].ends_with(', torn at recycle, with the specs vapour:'), head.str()
		mut h := Heard{}
		l.solve_watched(mut h) or {}
		k := h.began.filter(it.specs.len > 0)[0].block
		rows := both.lines.filter(it.starts_with('  ') && !it.trim_space().starts_with('pass')
			&& !it.trim_space().starts_with('try'))
		assert rows.len == h.passes.len
		// Each row has its pass's numbers alone: a group it hasn't is
		// blank, and nothing trails.
		for i, row in rows {
			p := h.passes[i]
			assert row.fields().len == 1 + p.tears.len + p.specs.len, row
			assert !row.contains('nan') && row == row.trim_right(' '), row
			if p.tears.len == 0 || p.specs.len == 0 {
				one_group++
			}
		}
		assert h.passes.filter(it.block == k).any(it.tears.len > 0 && it.specs.len > 0)
	}
	assert one_group > 0
}
