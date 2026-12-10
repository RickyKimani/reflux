// Binary diagrams (M12 step 11, criterion 9): P–x–y and T–x–y traced on
// NRTL and PSRK, every point checked from scratch, each azeotrope against
// flash's azeotrope_t or azeotrope_p run on its own, the line's extremum
// there, and the ends: the other pure component, a critical point, a
// liquid–liquid split.
import activity
import components
import envelope
import flash
import math
import mixing
import os
import thermo
import x.json2

struct PsrkSub {
	id   int
	name string
	main int
	r    f64
	q    f64
}

struct PsrkMain {
	id   int
	name string
}

struct PsrkTableJson {
	subgroups    []PsrkSub
	mains        []PsrkMain
	interactions [][]f64
}

struct PsrkPure {
	name   string
	c1     f64
	c2     f64
	c3     f64
	groups [][]int
}

struct PsrkJson {
	table PsrkTableJson
	pure  []PsrkPure
}

// psrk is PSRK on its table (testdata/m12_psrk_table.json): Holderbaum
// and Gmehling's Mathias–Copeman constants where their Table 1 has the
// compound, else SRK's Soave α (D11), and the groups given where the
// table has no compound's.
fn psrk(db components.Database, names []string) !thermo.PhaseModel {
	d := json2.decode[PsrkJson](os.read_file(os.join_path(@VMODROOT, 'testdata', 'm12_psrk_table.json'))!)!
	mut subs := map[int]activity.Subgroup{}
	for s in d.table.subgroups {
		subs[s.id] = activity.Subgroup{
			id:   s.id
			name: s.name
			main: s.main
			r:    s.r
			q:    s.q
		}
	}
	mut mains := map[int]string{}
	for m in d.table.mains {
		mains[m.id] = m.name
	}
	mut ia := map[int]activity.Interaction{}
	for r in d.table.interactions {
		ia[activity.interaction_key(int(r[0]), int(r[1]))] = activity.Interaction{r[2], r[3], r[4]}
	}
	table := activity.Table{
		variant:      .original
		subgroups:    subs
		mains:        mains
		interactions: ia
	}
	mut pure := map[string]PsrkPure{}
	for p in d.pure {
		pure[p.name] = p
	}
	// UNIFAC's groups: ethanol CH₃, CH₂, OH; chloroform CHCl₃
	groups := {
		'ethanol':    {
			1:  1
			2:  1
			14: 1
		}
		'chloroform': {
			50: 1
		}
	}
	mut comps := []thermo.Component{}
	mut alphas := []thermo.Alpha{}
	mut gs := []map[int]int{}
	for n in names {
		c := db.find(n)!.component()!
		comps << c
		if p := pure[n] {
			alphas << thermo.Alpha(thermo.MathiasCopeman{
				c1: p.c1
				c2: p.c2
				c3: p.c3
			})
			mut g := map[int]int{}
			for q in p.groups {
				g[q[0]] = q[1]
			}
			gs << g
		} else {
			alphas << thermo.soave_srk(c.omega)
			gs << groups[n] or { return error('no groups for ${n}') }
		}
	}
	ge := activity.new_unifac(table, names, gs)!
	cubic := thermo.new_cubic(.srk, comps, alphas: alphas)!
	m := &mixing.GeCubic{
		...mixing.ge_cubic(cubic, ge, .psrk)!
	}
	return thermo.by_roots(thermo.Model(m))
}

// check_points holds a branch's every point from scratch: the liquid and
// the vapour solved at (T, P), ln(xᵢφᵢ) equal across them for each
// component present. It returns the worst gap.
fn check_points(m thermo.PhaseModel, b envelope.Branch) !f64 {
	mut worst := 0.0
	for p in b.points {
		x, y := p.x, p.y
		sl := m.phase(p.t, p.p, x, .liquid)!
		sv := m.phase(p.t, p.p, y, .vapor)!
		for i in 0 .. 2 {
			if x[i] > 0.0 {
				worst = math.max(worst, math.abs(math.log(x[i]) + sl.ln_phi[i] - math.log(y[i]) - sv.ln_phi[i]))
			} else {
				assert y[i] == 0.0
			}
		}
		assert p.x[0] >= 0.0 && p.x[0] <= 1.0 && p.y[0] >= 0.0 && p.y[0] <= 1.0
	}
	return worst
}

// check_azeotrope holds an azeotrope from scratch, at x = y the liquid's
// and the vapour's ln φ equal, and against flash's search run on its own
// from x = 0.5; then the line's extremum there, every point on the side
// it bounds, and a pair of points with y − x changing sign around it.
fn check_azeotrope(m thermo.PhaseModel, d envelope.BinaryDiagram, a envelope.BinaryAzeotrope) ! {
	x := [a.x, 1.0 - a.x]
	sl := m.phase(a.t, a.p, x, .liquid)!
	sv := m.phase(a.t, a.p, x, .vapor)!
	for i in 0 .. 2 {
		assert math.abs(sl.ln_phi[i] - sv.ln_phi[i]) <= 1e-10
	}
	// two phases, not one root twice
	assert math.abs(sl.v / sv.v - 1.0) > 0.5
	r := if d.kind == .txy {
		flash.azeotrope_t(m, d.at, [0.5, 0.5])!
	} else {
		flash.azeotrope_p(m, d.at, [0.5, 0.5])!
	}
	mut xr := 0.0
	for ph in r.phases {
		if ph.label != .vapor {
			xr = ph.state.n[0] / (ph.state.n[0] + ph.state.n[1])
		}
	}
	assert math.abs(xr - a.x) <= 1e-9, '${xr} ${a.x}'
	assert math.abs(r.t / a.t - 1.0) <= 1e-12 && math.abs(r.p / a.p - 1.0) <= 1e-12
	mut bracketed := false
	for b in d.branches {
		for i, p in b.points {
			// the extremum: a minimum-boiling azeotrope's T the least, its P
			// the most, a maximum-boiling one's the other way
			if d.kind == .txy {
				if a.minimum_boiling {
					assert p.t >= a.t * (1.0 - 1e-12)
				} else {
					assert p.t <= a.t * (1.0 + 1e-12)
				}
			} else {
				if a.minimum_boiling {
					assert p.p <= a.p * (1.0 + 1e-12)
				} else {
					assert p.p >= a.p * (1.0 - 1e-12)
				}
			}
			if i > 0 {
				q := b.points[i - 1]
				if (q.y[0] - q.x[0] > 0.0) != (p.y[0] - p.x[0] > 0.0)
					&& math.min(q.x[0], p.x[0]) <= a.x && a.x <= math.max(q.x[0], p.x[0]) {
					bracketed = true
				}
			}
		}
	}
	assert bracketed
}

// check_ends holds a branch that runs pure to pure: its ends at x = 0 and
// x = 1, each the pure component's saturation point by flash.
fn check_ends(m thermo.PhaseModel, d envelope.BinaryDiagram, b envelope.Branch) ! {
	assert b.end == .pure, b.ended
	first, last := b.points[0], b.points.last()
	assert first.x[0] == 0.0 && first.y[0] == 0.0
	assert last.x[0] == 1.0 && last.y[0] == 1.0
	for e in [first, last] {
		z := e.x
		if d.kind == .txy {
			t := flash.pvf(m, d.at, 0.0, z)!.t
			assert math.abs(e.t / t - 1.0) <= 1e-10, '${e.t} ${t}'
		} else {
			p := flash.tvf(m, d.at, 0.0, z)!.p
			assert math.abs(e.p / p - 1.0) <= 1e-10, '${e.p} ${p}'
		}
	}
}

struct Case {
	names []string
	// the azeotrope's kind, none for none
	minimum_boiling ?bool
}

const cases = [
	Case{
		names: ['methanol', 'water']
	},
	Case{
		names:           ['ethanol', 'water']
		minimum_boiling: true
	},
	Case{
		names:           ['acetone', 'chloroform']
		minimum_boiling: false
	},
]

fn run_cases(model_name string, models []thermo.PhaseModel) ! {
	for ci, c in cases {
		m := models[ci]
		for d in [envelope.txy(m, 101325.0)!, envelope.pxy(m, 340.0)!] {
			at := '${model_name} ${c.names} ${d.kind}'
			assert d.branches.len == 1, at
			b := d.branches[0]
			gap := check_points(m, b)!
			assert gap <= 1e-10, '${at}: ${gap}'
			check_ends(m, d, b)!
			if kind := c.minimum_boiling {
				assert d.azeotropes.len == 1, at
				assert d.azeotropes[0].minimum_boiling == kind, at
				check_azeotrope(m, d, d.azeotropes[0])!
			} else {
				assert d.azeotropes.len == 0, at
			}
			// points, a number that can't grow
			assert b.points.len <= 51, '${at}: ${b.points.len}'
		}
	}
}

fn test_nrtl() {
	db := components.open(components.data_root(), [])!
	mut models := []thermo.PhaseModel{}
	for c in cases {
		models << db.gamma_phi(c.names)!.fluid.model
	}
	run_cases('NRTL', models)!
}

fn test_psrk() {
	db := components.open(components.data_root(), [])!
	mut models := []thermo.PhaseModel{}
	for c in cases {
		models << psrk(db, c.names)!
	}
	run_cases('PSRK', models)!
}

fn test_a_split() {
	// water–1-butanol on NRTL at 1 atm: from each pure end the liquid
	// splits, at the heteroazeotrope's T, its two liquids the two ends
	db := components.open(components.data_root(), [])!
	m := db.gamma_phi(['water', '1-butanol'])!.fluid.model
	d := envelope.txy(m, 101325.0)!
	assert d.branches.len == 2
	assert d.azeotropes.len == 0
	for b in d.branches {
		assert b.end == .split, b.ended
		assert b.ended.contains('splits')
		gap := check_points(m, b)!
		assert gap <= 1e-10, '${gap}'
		sx := b.split_x or { panic('no split') }
		assert sx == b.points.last().x[0]
	}
	a, b := d.branches[0].points.last(), d.branches[1].points.last()
	// one T, to the bisection's 1e-9 in x
	assert math.abs(a.t / b.t - 1.0) <= 1e-8, '${a.t} ${b.t}'
	// the two liquids in equilibrium with each other
	la := m.phase(a.t, 101325.0, a.x, .liquid)!
	lb := m.phase(b.t, 101325.0, b.x, .liquid)!
	for i in 0 .. 2 {
		gap := math.abs(math.log(a.x[i]) + la.ln_phi[i] - math.log(b.x[i]) - lb.ln_phi[i])
		assert gap <= 1e-7, '${i}: ${gap}'
	}
	// the water-rich and the butanol-rich liquid
	assert math.min(a.x[0], b.x[0]) < 0.7 && math.max(a.x[0], b.x[0]) > 0.95
}

fn test_a_critical_point() {
	// methane–ethane on PR at 250 K, above methane's Tc: from pure ethane
	// the bubble line meets the critical locus, and methane has no branch
	db := components.open(components.data_root(), [])!
	mut comps := []thermo.Component{}
	for n in ['methane', 'ethane'] {
		comps << db.find(n)!.component()!
	}
	cubic := thermo.new_cubic(.pr, comps)!
	m := thermo.by_roots(cubic)
	d := envelope.pxy(m, 250.0)!
	assert d.branches.len == 1
	b := d.branches[0]
	assert b.end == .critical, b.ended
	assert d.notes.len == 1 && d.notes[0].contains('first component')
	gap := check_points(m, b)!
	assert gap <= 1e-10, '${gap}'
	// the critical locus crosses 250 K between the last point and the next:
	// Heidemann and Khalil's critical T at the last point's x is above it,
	// and the line's x stops short of where it's below
	last := b.points.last()
	c := envelope.critical_points(cubic, last.x)!
	assert c.len == 1 && c[0].t > 250.0
	ce := envelope.critical_points(cubic, [last.x[0] + 0.02, last.x[1] - 0.02])!
	assert ce.len == 1 && ce[0].t < 250.0
}

fn test_refusals() {
	db := components.open(components.data_root(), [])!
	m := db.gamma_phi(['methanol', 'water'])!.fluid.model
	for t in [0.0, -1.0, math.nan(), math.inf(1)] {
		if _ := envelope.pxy(m, t) {
			assert false
		} else {
			assert err is envelope.EnvelopeError
		}
		if _ := envelope.txy(m, t) {
			assert false
		} else {
			assert err is envelope.EnvelopeError
		}
	}
	three := db.gamma_phi(['methanol', 'ethanol', 'water'])!.fluid.model
	if _ := envelope.txy(three, 101325.0) {
		assert false
	} else {
		assert err.msg().contains('two components')
	}
	if _ := envelope.txy(m, 101325.0, max_points: 1) {
		assert false
	} else {
		assert err.msg().contains('max_points')
	}
	// a trace held to a few points stops there and says so
	d := envelope.txy(m, 101325.0, max_points: 5)!
	assert d.branches[0].points.len <= 5
	assert d.branches[0].end == .no_answer
}
