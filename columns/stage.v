module columns

import flash
import math
import quantity
import thermo

// Condenser is a column's top (D11): a total condenser, its liquid the
// reflux and the distillate; a partial one, its vapour the distillate; a
// partial one with both a vapour and a liquid distillate; or none, the top
// stage's vapour leaving as it is, as an absorber's does.
pub enum Condenser {
	total
	partial
	partial_mixed
	none
}

// Reboiler is a column's bottom (D11): a partial (kettle) reboiler, or none.
pub enum Reboiler {
	partial
	none
}

// Phase is a side draw's phase.
pub enum Phase {
	liquid
	vapour
}

// Feed enters its stage whole, in any phase, with its enthalpy (D3).
pub struct Feed {
pub:
	name  string
	stage int   // D3's numbering: 1 at the top, a condenser stage 1
	flows []f64 // mol/s, each of the fluid's components
	h     f64   // its total enthalpy, W
	p     f64   // its pressure, Pa, for the warning of one below its stage's (0 if unknown)
}

// Draw takes a stage's liquid or vapour (D3), at a rate, or as a fraction
// of the phase leaving the stage, or neither: then its ratio to the phase
// flowing on is an unknown, and a spec fixes it (D10).
pub struct Draw {
pub:
	name     string
	stage    int
	phase    Phase
	rate     f64 // mol/s
	fraction f64 // 0 < fraction < 1
}

// Heater gives a stage a duty, negative for a cooler.
pub struct Heater {
pub:
	name  string
	stage int
	duty  f64 // W
}

// Efficiency is Murphree's, on the vapour, of a run of trays (M16's D12): how far the
// vapour leaving each gets from the vapour rising into it towards the one in equilibrium
// with the liquid leaving it.
pub struct Efficiency {
pub:
	from  int // the first of its stages, 1-based
	to    int // and the last
	value f64 // above 0, at most 1
}

// Pressure is the column's pressure profile (D3): the top stage's (the first
// below a condenser), then either a drop per stage or the bottom stage's,
// linear between them; a condenser has its own, the top's if 0.
pub struct Pressure {
pub:
	top       f64 // Pa
	drop      f64 // Pa a stage
	bottom    f64 // Pa, or 0 to use the drop
	condenser f64 // Pa, or 0
}

// Estimates are what a file may tell the start (D8), each 0 if not given.
pub struct Estimates {
pub:
	t_top        f64 // K, the top stage's
	t_bottom     f64 // K, the bottom stage's
	distillate   f64 // mol/s, everything leaving the top
	bottoms      f64 // mol/s
	reflux_ratio f64
}

// Config is a column as a file describes it (D3, D11).
pub struct Config {
pub:
	stages    int
	condenser Condenser
	reboiler  Reboiler
	feeds     []Feed
	draws     []Draw
	heaters   []Heater
	pressure  Pressure
	// Every tray's Murphree efficiency, but those a run of its own gives another
	// (M16's D12). A condenser and a reboiler are always equilibrium stages.
	efficiency   f64 = 1.0
	efficiencies []Efficiency
	// up is what rises through it, from the last stage to the first: a vapour, or an
	// extractor's second liquid (M16's D14), which this module's vapour then stands for.
	up thermo.Root = .vapor
	// held is the T every stage is kept at, K, by whatever heat that takes: 0 where each
	// stage balances its own.
	held f64
	// A total condenser's liquid leaves at subcool_t, if it's set, or
	// subcool_margin below its bubble point; at its bubble point if neither.
	subcool_t      f64 // K
	subcool_margin f64 // K
	// specs are equations over the column's names (D10, specs.v), as many
	// as its degrees of freedom: one for a condenser, one for a reboiler,
	// one more for a mixed condenser, and one for each draw with neither a
	// rate nor a fraction.
	specs []string
	// short allows fewer specs than that: a column still being specified,
	// laid out to check those it has and never solved.
	short bool
	// keys are more names for the fluid's components in specs, beyond
	// their own names (lower-cased too): a formula, a CAS number.
	keys map[string]int
	// groups are names for several of them together, a distillation curve's for its
	// cuts, whose flow or mole fraction in a spec is theirs added up.
	groups    []Group
	estimates Estimates
}

// Group is a name for n of the fluid's components, from the first on.
pub struct Group {
pub:
	name  string
	first int
	n     int
}

// Column is a Config made ready to solve: its stages' pressures, its feeds,
// draws and heaters per stage, the layout of its variables (D5), and its
// specs bound. Each stage j (0-based here) has the vapour leaving it, vᵢⱼ,
// the liquid leaving it, lᵢⱼ, each component's flow, and its T. A
// component in no feed has no variables, and zero flows (D5).
//
// Beside the stages' blocks is the border (D6 as amended in step 4). Its
// unknowns, u, are the condenser's duty, the reboiler's, a total or mixed
// condenser's s, its liquid distillate's ratio to its reflux, and each free
// draw's ratio to the phase flowing on (D10). Its rows are the specs, and a
// total condenser's energy balance. Every other
// stage keeps its energy balance in its block. Eliminating the duties
// gives D5's system, each spec in an energy balance's place, but a spec may
// then name any stage, and every block is regular: a total condenser's
// stage alone fixes neither its split nor its duty.
pub struct Column {
pub:
	fluid    thermo.Fluid
	config   Config
	nc       int   // the fluid's components
	active   []int // the components fed, in the fluid's order
	c        int   // how many
	n        int   // stages
	p        []f64 // each stage's pressure, Pa
	sizes    []int // each stage's block of variables
	offsets  []int
	nvar     int
	feed     [][]f64 // each stage's feeds' flows, of the active components
	feed_h   []f64   // each stage's feeds' enthalpy, W
	heat     []f64   // each stage's heaters' duty, W
	liq_rate []f64   // each stage's liquid draw at a rate, mol/s
	liq_s    []f64   // or its ratio to the liquid flowing on, U/L
	vap_rate []f64
	vap_s    []f64
	eff      []f64 // each stage's Murphree efficiency, 1 on a condenser and a reboiler
	// rises is what the vapour rising into the bottom stage is made of, its mole
	// fractions of the active components: its feeds' own vapour, there being no stage
	// below. It's worked out where that stage has an efficiency, and is empty where
	// nothing rises, which leaves the stage an equilibrium one.
	rises    []f64
	fref     f64 // the feeds' total flow, scaling the balances
	href     f64 // fref·1e4 J/mol, scaling the energy balances
	warnings []string
	// The border: its size, and where the condenser's duty, the reboiler's
	// and a total or mixed condenser's s are in it (−1 for none).
	nb int
	qc int
	qr int
	sb int
	// Each stage's liquid and vapour leaving by a ratio in the border, its
	// place there, or −1: the condenser's s on stage 0, a free draw's.
	liq_free []int
	vap_free []int
	ratios   []int // every border unknown that's a ratio, s first
	// The fluid's components as specs name them.
	members []string
	keys    map[string]int
	specs   Specs
}

// ConfigError is a column refused as described, with why.
pub struct ConfigError {
	Error
pub:
	reason string
}

// msg is the reason.
pub fn (e ConfigError) msg() string {
	return e.reason
}

fn bad(reason string) IError {
	return ConfigError{
		reason: reason
	}
}

// new_column checks a Config and lays out its variables, on the fluid.
pub fn new_column(fluid thermo.Fluid, config Config) !Column {
	bare := layout(config, fluid.model.components().map(it.name))!
	bare.within_feeds()!
	col := Column{
		...bare
		fluid: fluid
	}
	n := col.n
	if col.eff[n - 1] == 1.0 {
		return col
	}
	rises := col.rising()!
	if rises.len > 0 {
		return Column{
			...col
			rises: rises
		}
	}
	mut eff := col.eff.clone()
	eff[n - 1] = 1.0
	mut warnings := col.warnings.clone()
	warnings << "no vapour rises into stage ${n}, the bottom one, so it's an equilibrium stage and not one of its efficiency"
	return Column{
		...col
		eff:      eff
		warnings: warnings
	}
}

// rising is what the bottom stage's feeds bring as vapour, at its pressure, as mole
// fractions of the active components; nothing if they bring none.
fn (col &Column) rising() ![]f64 {
	mut flows := []f64{len: col.c}
	for f in col.config.feeds {
		if f.stage != col.n {
			continue
		}
		total := sum(f.flows)
		if total == 0.0 {
			continue
		}
		z := f.flows.map(it / total)
		r := flash.ph(col.fluid, col.p[col.n - 1], f.h / total, z) or {
			// As in the start: a gas the flash can't take is all vapour.
			col.vapour_t(col.n - 1, f.h / total, z) or {
				return bad("feed ${f.name} has no state at its stage's pressure and its enthalpy: ${err.msg()}")
			}
			for k, i in col.active {
				flows[k] += f.flows[i]
			}
			continue
		}
		for ph in r.phases {
			if ph.label == .vapor {
				for k, i in col.active {
					flows[k] += total * ph.fraction * ph.state.n[i]
				}
			}
		}
	}
	total := sum(flows)
	return if total > 0.0 { flows.map(it / total) } else { []f64{} }
}

// imperfect is whether any of the column's stages has an efficiency below 1.
pub fn (col &Column) imperfect() bool {
	return col.eff.any(it < 1.0)
}

// stage_efficiencies is each stage's, as the config gives them, its runs checked.
fn stage_efficiencies(config Config) ![]f64 {
	n := config.stages
	first := if config.condenser != .none { 2 } else { 1 }
	last := if config.reboiler != .none { n - 1 } else { n }
	mut out := []f64{len: n, init: if index + 1 >= first && index + 1 <= last {
		config.efficiency
	} else {
		1.0
	}}
	if !(config.efficiency > 0.0) || !(config.efficiency <= 1.0) {
		return bad(not_an_efficiency("the trays'", config.efficiency))
	}
	mut given := []bool{len: n}
	for e in config.efficiencies {
		run := if e.from == e.to { 'stage ${e.from}' } else { 'stages ${e.from} to ${e.to}' }
		if e.from > e.to {
			return bad('an efficiency is given to ${run}: the first of them comes first')
		}
		if e.from < 1 || e.to > n {
			return bad('an efficiency is given to ${run}, outside 1 to ${n}')
		}
		if e.from < first {
			return bad('an efficiency is given to ${run}, and stage 1 is the condenser, which is an equilibrium stage')
		}
		if e.to > last {
			return bad('an efficiency is given to ${run}, and stage ${n} is the reboiler, which is an equilibrium stage')
		}
		if !(e.value > 0.0) || !(e.value <= 1.0) {
			return bad(not_an_efficiency("${run}'s", e.value))
		}
		for j in e.from - 1 .. e.to {
			if given[j] {
				return bad('stage ${j + 1} is given two efficiencies')
			}
			given[j] = true
			out[j] = e.value
		}
	}
	return out
}

fn not_an_efficiency(whose string, v f64) string {
	return '${whose} efficiency is ${quantity.said(v, .fraction)}, and it has to be above 0 and at most 1: past 1, a tray could be asked for less than none of a heavy compound in its vapour'
}

// layout checks a Config over components of these names and lays out its
// variables, with no fluid: a file's maker refuses a column at its table
// this way, before there's a fluid or a feed (step 8).
fn layout(config Config, members []string) !Column {
	nc := members.len
	n := config.stages
	ends := (if config.condenser != .none { 1 } else { 0 }) + (if config.reboiler != .none {
		1
	} else {
		0
	})
	if n < 1 || n < ends {
		return bad('a column with ${ends} of a condenser and a reboiler needs at least ${math.max(1, ends)} stages, not ${n}')
	}
	nb := border_size(config)
	check_count(config)!
	check_names(config)!
	if config.condenser != .total && (config.subcool_t != 0.0 || config.subcool_margin != 0.0) {
		return bad("only a total condenser's liquid can be subcooled")
	}
	if config.subcool_t != 0.0 && config.subcool_margin != 0.0 {
		return bad('subcool the reflux by a T or by a margin, not both')
	}
	// The components fed, and each stage's feeds.
	mut fed := []bool{len: nc}
	mut fref := 0.0
	for f in config.feeds {
		if f.stage < 1 || f.stage > n {
			return bad('feed ${f.name} is on stage ${f.stage}, outside 1 to ${n}')
		}
		if f.flows.len != nc {
			return bad('feed ${f.name} has ${f.flows.len} flows for ${nc} components')
		}
		for i, v in f.flows {
			if !(v >= 0.0) || !math.is_finite(v) {
				return bad("feed ${f.name}'s flow of component ${i} is ${v}")
			}
			if v > 0.0 {
				fed[i] = true
			}
			fref += v
		}
		if !math.is_finite(f.h) {
			return bad("feed ${f.name}'s enthalpy is ${f.h}")
		}
	}
	if !(fref > 0.0) {
		return bad('a column needs a feed')
	}
	mut active := []int{}
	for i in 0 .. nc {
		if fed[i] {
			active << i
		}
	}
	c := active.len
	mut feed := [][]f64{len: n, init: []f64{len: c}}
	mut feed_h := []f64{len: n}
	for f in config.feeds {
		for k, i in active {
			feed[f.stage - 1][k] += f.flows[i]
		}
		feed_h[f.stage - 1] += f.h
	}
	// Pressures.
	pr := config.pressure
	if !(pr.top > 0.0) || !(pr.drop >= 0.0) || !(pr.bottom >= 0.0) || !(pr.condenser >= 0.0) {
		return bad('pressures must be positive (a drop non-negative): top ${pr.top}, drop ${pr.drop}, bottom ${pr.bottom}, condenser ${pr.condenser}')
	}
	if pr.bottom != 0.0 && pr.drop != 0.0 {
		return bad("give a pressure drop or the bottom's pressure, not both")
	}
	first := if config.condenser != .none { 1 } else { 0 }
	mut p := []f64{len: n}
	for j in 0 .. n {
		if j < first {
			p[j] = if pr.condenser > 0.0 { pr.condenser } else { pr.top }
		} else if pr.bottom > 0.0 && n - 1 > first {
			p[j] = pr.top + (pr.bottom - pr.top) * f64(j - first) / f64(n - 1 - first)
		} else {
			p[j] = pr.top + pr.drop * f64(j - first)
		}
	}
	mut warnings := []string{}
	for f in config.feeds {
		if f.p > 0.0 && f.p < p[f.stage - 1] {
			warnings << "feed ${f.name} at ${quantity.said(f.p, .pressure)} is below its stage's ${quantity.said(p[f.stage - 1], .pressure)}, so it couldn't flow in; it is taken at its enthalpy all the same"
		}
	}
	// Draws and heaters.
	mut liq_rate := []f64{len: n}
	mut liq_s := []f64{len: n}
	mut vap_rate := []f64{len: n}
	mut vap_s := []f64{len: n}
	mut liq_drawn := []bool{len: n}
	mut vap_drawn := []bool{len: n}
	for d in config.draws {
		if d.stage < 1 || d.stage > n {
			return bad('draw ${d.name} is on stage ${d.stage}, outside 1 to ${n}')
		}
		j := d.stage - 1
		if (j == 0 && config.condenser != .none) || (j == n - 1 && config.reboiler != .none) {
			return bad('draw ${d.name} is on the condenser or the reboiler, whose products are already drawn')
		}
		if (d.rate > 0.0 && d.fraction > 0.0) || !(d.rate >= 0.0) || !(d.fraction >= 0.0)
			|| !(d.fraction < 1.0) || !math.is_finite(d.rate) {
			return bad('draw ${d.name} takes a rate, a fraction below 1, or neither (its ratio then fixed by a spec), not ${quantity.said(d.rate, .molar_flow)} and ${d.fraction}')
		}
		if d.phase == .liquid && j == n - 1 {
			return bad("draw ${d.name} takes the bottom stage's liquid, which is the bottoms")
		}
		if d.phase == .vapour && j == 0 {
			return bad("draw ${d.name} takes the top stage's vapour, which is the overhead")
		}
		if d.phase == .liquid {
			if liq_drawn[j] {
				return bad('stage ${d.stage} has two liquid draws')
			}
			liq_drawn[j] = true
			liq_rate[j] = d.rate
			liq_s[j] = d.fraction / (1.0 - d.fraction)
		} else {
			if vap_drawn[j] {
				return bad('stage ${d.stage} has two vapour draws')
			}
			vap_drawn[j] = true
			vap_rate[j] = d.rate
			vap_s[j] = d.fraction / (1.0 - d.fraction)
		}
	}
	mut heat := []f64{len: n}
	for h in config.heaters {
		if h.stage < 1 || h.stage > n {
			return bad('heater ${h.name} is on stage ${h.stage}, outside 1 to ${n}')
		}
		if !math.is_finite(h.duty) {
			return bad("heater ${h.name}'s duty is ${h.duty}")
		}
		heat[h.stage - 1] += h.duty
	}
	eff := stage_efficiencies(config)!
	// The layout.
	sizes := []int{len: n, init: 2 * c + 1}
	// The border: the condenser's duty, the reboiler's, a total or mixed
	// condenser's s, in that order.
	mut slot := 0
	mut qc := -1
	mut qr := -1
	mut sb := -1
	if config.condenser != .none {
		qc = slot
		slot++
	}
	if config.reboiler != .none {
		qr = slot
		slot++
	}
	mut liq_free := []int{len: n, init: -1}
	mut vap_free := []int{len: n, init: -1}
	mut ratios := []int{}
	if config.condenser in [.total, .partial_mixed] {
		sb = slot
		liq_free[0] = slot
		ratios << slot
		slot++
	}
	// Then each free draw's ratio, in the order given.
	for d in config.draws {
		if d.rate == 0.0 && d.fraction == 0.0 {
			if d.phase == .liquid {
				liq_free[d.stage - 1] = slot
			} else {
				vap_free[d.stage - 1] = slot
			}
			ratios << slot
			slot++
		}
	}
	// The components' names in specs: each one's own, lower-cased too, and
	// the keys given.
	keys := component_keys(members, config.keys)!
	mut offsets := []int{len: n}
	mut nvar := 0
	for j in 0 .. n {
		offsets[j] = nvar
		nvar += sizes[j]
	}
	mut col := Column{
		config:   config
		nc:       nc
		active:   active
		c:        c
		n:        n
		p:        p
		sizes:    sizes
		offsets:  offsets
		nvar:     nvar
		feed:     feed
		feed_h:   feed_h
		heat:     heat
		liq_rate: liq_rate
		liq_s:    liq_s
		vap_rate: vap_rate
		vap_s:    vap_s
		eff:      eff
		fref:     fref
		href:     fref * 1e4
		warnings: warnings
		nb:       nb
		qc:       qc
		qr:       qr
		sb:       sb
		liq_free: liq_free
		vap_free: vap_free
		ratios:   ratios
		members:  members
		keys:     keys
	}
	specs := col.bind_specs(config.specs)!
	return Column{
		...col
		specs: specs
	}
}

// border_size is how many unknowns a column of this config has in its
// border: a condenser's duty, a reboiler's, a total or mixed condenser's s,
// and each free draw's ratio.
fn border_size(config Config) int {
	unfixed := config.draws.filter(it.rate == 0.0 && it.fraction == 0.0).len
	return (if config.condenser != .none { 1 } else { 0 }) + (if config.reboiler != .none {
		1
	} else {
		0
	}) + (if config.condenser in [.total, .partial_mixed] { 1 } else { 0 }) + unfixed
}

// degrees_of_freedom is how many specs a column of this config takes (D10):
// its border less a total condenser's energy balance.
pub fn degrees_of_freedom(config Config) int {
	return border_size(config) - (if config.condenser == .total { 1 } else { 0 })
}

fn check_count(config Config) ! {
	dof := degrees_of_freedom(config)
	if config.specs.len > dof || (config.specs.len < dof && !config.short) {
		return bad('this column has ${dof} degrees of freedom (one for a condenser, one for a reboiler, one more for a mixed condenser, one for each draw with neither a rate nor a fraction), so it takes ${dof} specs, not ${config.specs.len}')
	}
}

// reserved are the names a draw can't take: the column's own products and
// the scopes its specs read.
const reserved = ['distillate', 'vapour', 'bottoms', 'feeds', 'condenser', 'reboiler', 'reflux_ratio',
	'boilup_ratio']

// check_names refuses a draw or heater named twice, or a draw named like
// one of the column's own names.
fn check_names(config Config) ! {
	mut seen := []string{}
	for d in config.draws {
		if d.name in reserved || (d.name.starts_with('stage') && d.name[5..].len > 0
			&& d.name[5..].bytes().all(it.is_digit())) {
			return bad("draw ${d.name} is named like the column's own ${d.name}")
		}
		if d.name in seen {
			return bad('two draws are named ${d.name}')
		}
		seen << d.name
	}
	mut heaters := []string{}
	for h in config.heaters {
		if h.name in ['condenser', 'reboiler'] || h.name in heaters {
			return bad('heater ${h.name} is named twice, or like the condenser or the reboiler')
		}
		heaters << h.name
	}
}

// component_keys is each name a spec may give a component by: its own, its
// own lower-cased, and the keys given.
fn component_keys(members []string, given map[string]int) !map[string]int {
	mut keys := map[string]int{}
	for i, m in members {
		keys[m] = i
		keys[m.to_lower()] = i
	}
	for k, i in given {
		if i < 0 || i >= members.len {
			return bad('key ${k} names component ${i}, outside 0 to ${members.len - 1}')
		}
		keys[k] = i
	}
	return keys
}

// The variables' places in x.

// v_at is stage j's vapour flow of active component k.
pub fn (col &Column) v_at(j int, k int) int {
	return col.offsets[j] + k
}

// l_at is stage j's liquid flow of active component k.
pub fn (col &Column) l_at(j int, k int) int {
	return col.offsets[j] + col.c + k
}

// t_at is stage j's T.
pub fn (col &Column) t_at(j int) int {
	return col.offsets[j] + 2 * col.c
}

// has_s is whether the condenser has a liquid distillate, a total or a
// mixed one, and so an s (stage 0's liquid ratio in the border).
pub fn (col &Column) has_s() bool {
	return col.config.condenser in [.total, .partial_mixed]
}

// s is the condenser's liquid-distillate ratio to its reflux at (x, u),
// in the border; 0 without a liquid distillate.
pub fn (col &Column) s(x []f64, u []f64) f64 {
	return if col.sb >= 0 { u[col.sb] } else { 0.0 }
}

// incipient is whether stage j's vapour is only the incipient phase of its
// liquid at its bubble point: a total condenser's, whose vapour flows are
// scaled to its reflux and leave nowhere.
pub fn (col &Column) incipient(j int) bool {
	return j == 0 && col.config.condenser == .total
}

// full is a stage's flows of the active components as flows of every
// component of the fluid, the others 0, as the phase model takes them.
fn (col &Column) full(part []f64) []f64 {
	mut n := []f64{len: col.nc}
	for k, i in col.active {
		n[i] = part[k]
	}
	return n
}
