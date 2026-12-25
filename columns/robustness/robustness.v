// Package robustness is M7's column sweep (D20, criterion 7): seeded columns
// of three families, each solved by D7's strategy, each answer checked again
// from scratch by D9's check, and each failure classified.
// tools/column_sweep.vsh runs them all and writes docs/column-robustness.md;
// robustness_test.v runs the first ci_count in CI.
//
// The families:
// - hydrocarbons on PR, 2 to 6 of them, 1 to 30 bar;
// - polar mixtures on γ–φ (NRTL where ChemSep's bank has every pair, UNIFAC
//   where it doesn't), 2 to 4 of them, 0.3 to 5 bar;
// - absorbers: water, perhaps with a soluble organic, taking up 1 to 3
//   Henry's-law gases, 1 to 20 bar.
//
// A distillation column has 3 to 80 stages, its feed on any stage between
// the condenser and the reboiler, a total condenser or (one in five) a
// partial one, and one of four spec pairs: (D, R), (B, boilup ratio),
// (R, purity) and (recovery, recovery). The first two are feasible by
// construction, so a failure there is unexplained unless proved otherwise;
// the other two may ask what the column can't give, so each refusal there
// is listed with its reason.
module robustness

import columns
import components
import flash
import math
import thermo

pub const seed = u64(20261130)

// The full sweep, and the part of it CI runs.
pub const full_count = 1200
pub const ci_count = 24

pub const hydrocarbons = ['methane', 'ethane', 'propane', 'n-butane', 'isobutane', 'n-pentane',
	'isopentane', 'n-hexane', 'n-heptane', 'n-octane', 'n-nonane', 'n-decane', 'benzene', 'toluene',
	'ethylene', 'propylene', 'cyclohexane', 'p-xylene']
pub const polar = ['methanol', 'ethanol', '1-propanol', 'isopropanol', 'water', 'acetone',
	'methyl ethyl ketone', 'ethyl acetate', '1-butanol', 'chloroform', 'benzene', 'toluene']
pub const gases = ['nitrogen', 'methane', 'carbon dioxide', 'hydrogen', 'carbon monoxide', 'argon']
pub const solubles = ['acetone', 'methanol', 'ethanol']

// Rng is splitmix64, as M3's sweep's: the same draws on every platform.
pub struct Rng {
mut:
	state u64
}

fn (mut r Rng) u64() u64 {
	r.state += 0x9e3779b97f4a7c15
	mut z := r.state
	z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ^ (z >> 27)) * 0x94d049bb133111eb
	return z ^ (z >> 31)
}

// f64 is uniform in (0, 1), never 0.
fn (mut r Rng) f64() f64 {
	return (f64(r.u64() >> 11) + 0.5) / 9007199254740992.0
}

fn (mut r Rng) below(n int) int {
	return int(r.u64() % u64(n))
}

fn (mut r Rng) between(lo f64, hi f64) f64 {
	return lo + (hi - lo) * r.f64()
}

fn (mut r Rng) log_between(lo f64, hi f64) f64 {
	return math.exp(math.log(lo) + math.log(hi / lo) * r.f64())
}

fn (mut r Rng) pick(pool []string, n int) []string {
	mut picked := []int{}
	for picked.len < n {
		i := r.below(pool.len)
		if i !in picked {
			picked << i
		}
	}
	picked.sort()
	return picked.map(pool[it])
}

fn (mut r Rng) simplex(n int) []f64 {
	w := []f64{len: n, init: -math.log(r.f64())}
	mut total := 0.0
	for x in w {
		total += x
	}
	return w.map(it / total)
}

// Family is a case's kind of column.
pub enum Family {
	hydrocarbon
	polar
	absorber
}

// Pair is a distillation column's two specs, or none for an absorber.
pub enum Pair {
	d_r        // the distillate's flow and the reflux ratio
	b_boilup   // the bottoms' flow and the boil-up ratio
	r_purity   // the reflux ratio and the light key's mole fraction at the top
	recoveries // the light key's recovery at the top, the heavy key's at the bottom
	none
}

// feasible says whether a pair is feasible by construction: a failure
// there is unexplained unless proved otherwise.
pub fn (p Pair) feasible() bool {
	return p in [.d_r, .b_boilup, .none]
}

// str is a pair's name in the report.
pub fn (p Pair) str() string {
	return match p {
		.d_r { '(D, R)' }
		.b_boilup { '(B, boil-up)' }
		.r_purity { '(R, purity)' }
		.recoveries { '(recovery, recovery)' }
		.none { 'none' }
	}
}

// str is a family's name in the report.
pub fn (f Family) str() string {
	return match f {
		.hydrocarbon { 'hydrocarbons, PR' }
		.polar { 'polar, γ–φ' }
		.absorber { "absorbers, Henry's law" }
	}
}

// Case is one column of the sweep, everything needed to build it again:
// its compounds and model, and the column as a Config.
pub struct Case {
pub:
	index  int
	family Family
	names  []string
	liquid string // PR, NRTL or UNIFAC
	henry  []string
	pair   Pair
	config columns.Config
	// The feeds' state, for the report and for ChemSep: each feed's T and
	// vapour fraction.
	feed_t    []f64
	feed_beta []f64
	keys      []int // the light and heavy keys, by the fluid's index, for a distillation
	// values are the pair's two numbers, as its specs give them: D (mol/s)
	// and R; B (mol/s) and the boil-up ratio; R and the light key's mole
	// fraction; the two recoveries.
	values []f64
}

// fluid builds a case's fluid.
pub fn fluid(db components.Database, family Family, names []string, liquid string, henry []string) !thermo.Fluid {
	return match family {
		.hydrocarbon {
			db.fluid(.pr, names)!
		}
		else {
			model := if liquid == 'UNIFAC' {
				components.LiquidModel.unifac
			} else {
				components.LiquidModel.nrtl
			}
			db.gamma_phi(names, liquid: model, henry: henry)!.fluid
		}
	}
}

// Drawn is a case, or why a draw was put back: the feed has no bubble or
// dew point at the pressure drawn, say.
struct Drawn {
	c   Case
	why string
}

// cases draws count cases from seed. A draw whose fluid or feed can't be
// built is put back and drawn again; rejected counts them.
pub fn cases(db components.Database, count int) !([]Case, []string) {
	mut rng := Rng{seed}
	mut out := []Case{}
	mut rejected := []string{}
	for out.len < count {
		d := draw(db, mut rng, out.len)
		if d.why != '' {
			rejected << d.why
			if rejected.len > 20 * count {
				return error('the sweep rejects nearly every draw: ${d.why}')
			}
			continue
		}
		out << d.c
	}
	return out, rejected
}

fn draw(db components.Database, mut rng Rng, index int) Drawn {
	u := rng.f64()
	family := if u < 0.4 {
		Family.hydrocarbon
	} else if u < 0.8 {
		Family.polar
	} else {
		Family.absorber
	}
	if family == .absorber {
		return draw_absorber(db, mut rng, index)
	}
	nc := if family == .hydrocarbon { 2 + rng.below(5) } else { 2 + rng.below(3) }
	pool := if family == .hydrocarbon { hydrocarbons } else { polar }
	names := rng.pick(pool, nc)
	z := rng.simplex(nc)
	p := if family == .hydrocarbon {
		rng.log_between(1e5, 30e5)
	} else {
		rng.log_between(0.3e5, 5e5)
	}
	n := 3 + rng.below(78)
	fs := 2 + rng.below(n - 2)
	partial := rng.f64() < 0.2
	beta := if rng.f64() < 0.5 { 0.0 } else { rng.f64() }
	pair := [Pair.d_r, .b_boilup, .r_purity, .recoveries][rng.below(4)]
	// The specs' numbers, drawn whether used or not, so that each pair's
	// cases draw alike.
	frac := rng.between(0.05, 0.95)
	ratio := rng.log_between(0.2, 20.0)
	split := rng.f64()
	target := rng.between(0.3, 0.95)
	r_lk := rng.between(0.7, 0.98)
	r_hk := rng.between(0.7, 0.98)
	mut liquid := 'PR'
	fl := if family == .hydrocarbon {
		fluid(db, family, names, liquid, []) or { return Drawn{ why: 'no fluid: ${err.msg()}' } }
	} else {
		liquid = 'NRTL'
		fluid(db, family, names, liquid, []) or {
			liquid = 'UNIFAC'
			fluid(db, family, names, liquid, []) or {
				return Drawn{
					why: 'no fluid: ${err.msg()}'
				}
			}
		}
	}
	m := fl.model
	total := 100.0
	flows := z.map(it * total)
	// The feed at its stage's pressure, the column's top; its bubble point
	// orders the compounds by K for the keys, and its dew point must exist.
	bub := flash.pvf(m, p, 0.0, z) or { return Drawn{ why: 'no bubble point: ${err.msg()}' } }
	flash.pvf(m, p, 1.0, z) or { return Drawn{ why: 'no dew point: ${err.msg()}' } }
	fr := if beta == 0.0 {
		bub
	} else {
		flash.pvf(m, p, beta, z) or { return Drawn{ why: 'no feed at β = ${beta}: ${err.msg()}' } }
	}
	mut h := 0.0
	for ph in fr.phases {
		h += ph.fraction * total * fl.props(ph.state).h
	}
	// K at the bubble point: the vapour's over the liquid's fractions.
	mut k := []f64{len: nc}
	if bub.phases.len != 2 {
		return Drawn{
			why: 'a bubble point of ${bub.phases.len} phases'
		}
	}
	vap := bub.phases.filter(it.label == .vapor)
	liq := bub.phases.filter(it.label != .vapor)
	if vap.len != 1 || liq.len != 1 {
		return Drawn{
			why: 'a bubble point without one vapour and one liquid'
		}
	}
	for i in 0 .. nc {
		k[i] = vap[0].state.n[i] / liq[0].state.n[i]
	}
	mut order := []int{}
	for i in 0 .. nc {
		order << i
	}
	order.sort_with_compare(fn [k] (a &int, b &int) int {
		return if k[*a] > k[*b] {
			-1
		} else if k[*a] < k[*b] {
			1
		} else {
			0
		}
	})
	s := 1 + int(split * f64(nc - 1))
	lk := order[s - 1]
	hk := order[s]
	top := if partial { 'vapour' } else { 'distillate' }
	// (D, R) and (B, boil-up) feasible by construction: by constant molar
	// overflow, at least 40% of the top's vapour comes up from the reboiler,
	// and at least 40% of it goes back down as reflux, so the column's heat
	// effects can't make either flow vanish.
	d := frac * total
	r_low := beta * total / (0.6 * d) - 1.0
	b := (1.0 - frac) * total
	sb_low := ((total - b) / 0.6 - beta * total) / b
	// The light key's fraction at a perfect split is its share of the
	// compounds as light as it or lighter: a purity is that times a draw in
	// 0.3 to 0.95.
	mut light := 0.0
	for i in order[..s] {
		light += z[i]
	}
	values := match pair {
		.d_r { [d, math.max(ratio, r_low)] }
		.b_boilup { [b, math.max(ratio, sb_low)] }
		.r_purity { [ratio, target * z[lk] / light] }
		.recoveries { [r_lk, r_hk] }
		.none { []f64{} }
	}
	specs := match pair {
		.d_r {
			['${top}.F = ${values[0]} mol/s', 'reflux_ratio = ${values[1]}']
		}
		.b_boilup {
			['bottoms.F = ${values[0]} mol/s', 'boilup_ratio = ${values[1]}']
		}
		.r_purity {
			['reflux_ratio = ${values[0]}', '${top}.x[c${lk}] = ${values[1]}']
		}
		.recoveries {
			['${top}.n[c${lk}] = ${values[0]}*feeds.n[c${lk}]',
				'bottoms.n[c${hk}] = ${values[1]}*feeds.n[c${hk}]']
		}
		.none {
			[]string{}
		}
	}
	mut keys := map[string]int{}
	for i in 0 .. nc {
		keys['c${i}'] = i
	}
	return Drawn{
		c: Case{
			index:     index
			family:    family
			names:     names
			liquid:    liquid
			pair:      pair
			feed_t:    [fr.t]
			feed_beta: [beta]
			keys:      [lk, hk]
			values:    values
			config:    columns.Config{
				stages:    n
				condenser: if partial { .partial } else { .total }
				reboiler:  .partial
				feeds:     [
					columns.Feed{
						name:  'feed'
						stage: fs
						flows: flows
						h:     h
						p:     p
					},
				]
				pressure:  columns.Pressure{
					top: p
				}
				specs:     specs
				keys:      keys
			}
		}
	}
}

// draw_absorber is water, perhaps with a soluble organic, taking up 1 to 3
// gases by Henry's law: the gas into the bottom stage, the solvent onto the
// top, 3 to 30 stages, no condenser or reboiler, so no specs.
fn draw_absorber(db components.Database, mut rng Rng, index int) Drawn {
	ng := 1 + rng.below(3)
	gas_names := rng.pick(gases, ng)
	with_soluble := rng.f64() < 0.5
	soluble := solubles[rng.below(solubles.len)]
	p := rng.log_between(1e5, 20e5)
	t_gas := rng.between(290.0, 340.0)
	t_liq := rng.between(280.0, 320.0)
	n := 3 + rng.below(28)
	l_over_g := rng.log_between(0.5, 5.0)
	zg := rng.simplex(ng)
	y_soluble := rng.between(0.005, 0.05)
	mut names := gas_names.clone()
	if with_soluble {
		names << soluble
	}
	names << 'water'
	fl := fluid(db, .absorber, names, 'NRTL', gas_names) or {
		return Drawn{
			why: 'no fluid: ${err.msg()}'
		}
	}
	nc := names.len
	gas_flow := 100.0
	mut gas := []f64{len: nc}
	for i in 0 .. ng {
		gas[i] = zg[i] * gas_flow * if with_soluble { 1.0 - y_soluble } else { 1.0 }
	}
	if with_soluble {
		gas[ng] = y_soluble * gas_flow
	}
	mut solvent := []f64{len: nc}
	solvent[nc - 1] = l_over_g * gas_flow
	m := fl.model
	// The gas is all vapour (its gases have no liquid without water); the
	// water a liquid below its boiling point.
	sg := m.phase(t_gas, p, gas.map(it / gas_flow), .vapor) or {
		return Drawn{
			why: 'no gas: ${err.msg()}'
		}
	}
	sl := m.phase(t_liq, p, solvent.map(it / solvent[nc - 1]), .liquid) or {
		return Drawn{
			why: 'no solvent: ${err.msg()}'
		}
	}
	return Drawn{
		c: Case{
			index:     index
			family:    .absorber
			names:     names
			liquid:    'NRTL'
			henry:     gas_names
			pair:      .none
			feed_t:    [t_liq, t_gas]
			feed_beta: [0.0, 1.0]
			config:    columns.Config{
				stages:    n
				condenser: .none
				reboiler:  .none
				feeds:     [
					columns.Feed{
						name:  'solvent'
						stage: 1
						flows: solvent
						h:     solvent[nc - 1] * fl.props(sl).h
						p:     p
					},
					columns.Feed{
						name:  'gas'
						stage: n
						flows: gas
						h:     gas_flow * fl.props(sg).h
						p:     p
					},
				]
				pressure:  columns.Pressure{
					top: p
				}
			}
		}
	}
}

// Class is what became of a case.
pub enum Class {
	solved // solved, and D9's check passed again from scratch
	// The explained failures:
	splits  // a stage's liquid splits, proved by the tangent-plane test
	refused // a pair not feasible by construction, refused with its reason
	// Anything else is unexplained.
	unexplained
}

// Outcome is a case's result: its class, how it was solved (the method,
// Naphtali–Sandholm's iterations, inside-out's outer ones), or why not.
pub struct Outcome {
pub:
	c          Case
	class      Class
	method     string
	iterations int
	outer      int
	detail     string
}

// run solves a case and classifies the answer.
pub fn run(db components.Database, c Case) Outcome {
	fl := fluid(db, c.family, c.names, c.liquid, c.henry) or {
		return Outcome{
			c:      c
			class:  .unexplained
			detail: 'no fluid: ${err.msg()}'
		}
	}
	col := columns.new_column(fl, c.config) or {
		return failed(c, err)
	}
	sol := col.solve() or { return failed(c, err) }
	// D9's check, again, from the answer alone.
	col.check(sol.x, sol.u) or {
		return Outcome{
			c:      c
			class:  .unexplained
			detail: 'an answer the check refuses again: ${err.msg()}'
		}
	}
	return Outcome{
		c:          c
		class:      .solved
		method:     sol.method
		iterations: sol.iterations
		outer:      sol.outer
	}
}

// failed classifies a failure: a liquid that splits, proved by the check's
// tangent-plane test; a refusal of a pair not feasible by construction; or
// unexplained.
fn failed(c Case, err IError) Outcome {
	if err is columns.CheckError {
		if err.reason.contains('would split') {
			return Outcome{
				c:      c
				class:  .splits
				detail: err.msg()
			}
		}
	}
	return Outcome{
		c:      c
		class:  if c.pair.feasible() { Class.unexplained } else { .refused }
		detail: err.msg()
	}
}

// Tally counts outcomes by class.
pub struct Tally {
pub mut:
	solved      int
	splits      int
	refused     int
	unexplained int
}

// tally counts outcomes by class.
pub fn tally(outcomes []Outcome) Tally {
	mut t := Tally{}
	for o in outcomes {
		match o.class {
			.solved { t.solved++ }
			.splits { t.splits++ }
			.refused { t.refused++ }
			.unexplained { t.unexplained++ }
		}
	}
	return t
}
