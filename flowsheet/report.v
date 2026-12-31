module flowsheet

import encoding.csv
import flash
import json2
import numeric
import thermo
import transport
import v.vmod

// The report's own format (D11), which docs/report-format.md describes. What
// reads a report can rely on it: it changes only with a new number. Format 2
// (M9) adds a reactor's profile to its unit, and a unit's warnings; format 3
// (M8) adds the specs, and each block's; format 4 (M6) adds the model, and a
// phase may be liquid2; format 5 (M5b) adds each phase's transport, and how
// it was had; format 6 (M7) adds a column's stages, specs and solve, and a
// shortcut column's design, to its unit; format 9 (M13) adds what each block
// was solved by, and Newton's steps; format 10 (M16) adds the closed loops, and
// each block's.
pub const report_format = 10

// Report is a solve's results, or its failure: what the command line writes as
// JSON and CSV, and prints as a stream table. Every number is SI, and every
// list by component is in the order of components. A failure has no streams or
// units, since nothing unproven is reported (D8), but it keeps the history.
pub struct Report {
pub:
	format     int
	reflux     string // the version that wrote it
	file       string // the flowsheet, as the command line named it
	status     string // 'solved' or 'failed'
	error      ?ErrorReport @[json_null]
	components []ComponentReport
	model      ?ModelReport @[json_null] // how the fluid was built (format 4)
	streams    []StreamReport // the feeds, then each unit's outlets, unit by unit
	units      []UnitReport
	solver     ?SolverReport @[json_null]
	blocks     []BlockReport // in the order they were solved
	notes      []string      // what the plan says about its choices
	balance    ?Balance @[json_null] // of the whole flowsheet
	worst_unit ?Balance @[json_null] // the worst unit's, for each balance
	specs      []SpecReport // each spec as met (format 3)
	loops      []LoopReport // each closed loop (format 10)
	// The distillation curves the components were cut from (format 10, M16's D10): left
	// out where there are none.
	assays ?[]AssayReport
	// The file's [model.NAME], each a unit's by name, and each stream that
	// enters a unit of another model than its own (format 6, M7's D16).
	models    []NamedModelReport
	crossings []CrossingReport
}

// NamedModelReport is one of the file's [model.NAME].
pub struct NamedModelReport {
pub:
	name  string
	model ModelReport
}

// CrossingReport is a stream entering a unit of another model, flashed
// again at its T and P in the unit's: its enthalpy's jump, W into the
// flowsheet, which the whole balance counts.
pub struct CrossingReport {
pub:
	stream string
	from   string // the model it was made in, by name: "" for [model]
	to     string // the model of the unit it enters
	jump   f64
}

// LoopReport is a closed loop (format 10, M16's D6): what goes round it, the state it's
// in at the stream it's known by, and the heat and work it takes on the way.
pub struct LoopReport {
pub:
	name            string
	stream          string
	units           []string // on the way round from the stream
	molar_flow      f64      // mol/s
	t               f64 @[json: 'T'] // K
	p               f64 @[json: 'P'] // Pa
	vapour_fraction f64
	energy          []LoopEnergy // W, into what goes round
	sum             f64          // W, all of energy: nothing, to what the loop was closed to
}

// SpecReport is a spec as met (format 3): the key it varied and the value
// it took there, in SI, its equation and its two sides, and how far apart
// they are as a fraction of their scale.
pub struct SpecReport {
pub:
	name     string
	vary     string
	value    f64
	unit     string // value's, in SI: '' for a pure number
	until    string
	lhs      f64
	rhs      f64
	residual f64
}

// ModelReport is how the file's fluid was built (format 4, M6's D13): an
// equation of state, or a γ–φ fluid's activity model, vapour, Poynting and
// Henry's-law solutes; and each pair's parameters with their source, as an
// expression in T, or kᵢⱼ as a number.
pub struct ModelReport {
pub:
	equation string   // an equation of state, or '' for a γ–φ fluid
	liquid   string   // a γ–φ fluid's activity model, or ''
	vapour   string   // a γ–φ fluid's vapour, 'ideal gas' or an equation, or ''
	poynting bool     // whether a γ–φ liquid has the Poynting correction
	solutes  []string // a γ–φ fluid's Henry's-law solutes
	pairs    []PairReport
	notes    []string // where a value was taken from, beyond the pairs
	warnings []string // what the answers should be read with: a pair given none
	// How each phase's transport is had (format 5, M5b's D16).
	transport ?TransportReport @[json_null]
	// How one of format 8's models was built (M12's D16): left out for the
	// others, so their reports are as before.
	eos ?EosReport
}

// EosReport is how one of M12's models was built (report format 8): a
// cubic's EoS/Gᴱ rule, CPA's combining rule, each component's parameters
// with their source, and each pair's kᵢⱼ or cross association with its
// source (Wong–Sandler's kᵢⱼ for a cubic).
pub struct EosReport {
pub:
	mixing     string // "HV", "MHV1", "MHV2", "WS", or ''
	rule       string // CPA's "CR-1" or "ECR", or ''
	components []EosComponentReport
	pairs      []PairReport
}

// EosComponentReport is a component's parameters in one of M12's models,
// as text, and where they came from.
pub struct EosComponentReport {
pub:
	name       string
	parameters string
	source     string
}

// TransportReport is how a fluid's phases have their transport (format 5):
// each property's method, and each liquid pair's Grunberg–Nissan G with its
// source, the file's or "none listed: 0".
pub struct TransportReport {
pub:
	methods []MethodReport
	pairs   []PairReport
}

// MethodReport is how one property is had, for the phases it names:
// 'vapour', 'liquid' (liquid2 too) or 'any'.
pub struct MethodReport {
pub:
	property string
	phase    string
	method   string
}

// PairReport is one pair's parameters, a before b, and where they came from:
// a bank's line, the file, or none listed.
pub struct PairReport {
pub:
	a          string
	b          string
	parameters []ParameterReport
	source     string
}

// ParameterReport is a parameter by the file's name for it, as written.
pub struct ParameterReport {
pub:
	name string
	text string
}

pub struct ComponentReport {
pub:
	name       string     // as the file names it
	compound   string     // as the database does
	molar_mass f64        // kg/mol
	cut        ?CutReport // what a petroleum cut is (format 10, M16's D8)
}

// CutReport is a petroleum cut as the flowsheet had it: what was measured, and what was
// estimated from it.
pub struct CutReport {
pub:
	assay                string // the curve it was cut from, or ''
	boiling_point        f64    // K, at 1 atm
	specific_gravity     f64    // at 60 °F
	watson_k             f64
	critical_temperature f64 // K
	critical_pressure    f64 // Pa
	acentric_factor      f64
	estimated            []string // those of its numbers that are, by their names here
}

// AssayReport is a distillation curve and what it was cut into (format 10, M16's D10).
pub struct AssayReport {
pub:
	name             string
	kind             string // 'TBP' or 'D86'
	specific_gravity f64
	watson_k         f64
	molar_mass       f64 // kg/mol
	// The curve as it was measured, and the true boiling points it was cut up by, from
	// nothing distilled to all of it.
	distilled         []f64
	temperatures      []f64 // K
	true_distilled    []f64
	true_temperatures []f64 // K
	cuts              []AssayCutReport
	notes             []string
}

// AssayCutReport is one of a curve's cuts, by its component's name.
pub struct AssayCutReport {
pub:
	name          string
	from          f64 // the volume distilled where it begins
	to            f64
	mass_fraction f64 // of the whole
	mole_fraction f64
}

// StreamReport is a stream: its state and flows, on both bases (D9).
pub struct StreamReport {
pub:
	name            string
	from            ?string @[json_null] // the unit it leaves, or none for a feed
	to              ?string @[json_null] // the unit it enters, or none for a product
	t               f64     @[json: 'T'] // K
	p               f64     @[json: 'P'] // Pa
	vapour_fraction f64
	molar_flow      f64 // mol/s
	mass_flow       f64 // kg/s
	volume_flow     f64 // m³/s, at its T and P
	h               f64 @[json: 'H'] // J/mol
	s               f64 @[json: 'S'] // J/(mol·K)
	v               f64 @[json: 'V'] // m³/mol
	molar_flows     []f64 // mol/s
	mass_flows      []f64 // kg/s
	// An empty stream keeps the composition it was given, so it has fractions
	// though its flows are 0.
	mole_fractions []f64
	mass_fractions []f64
	phases         []PhaseReport // the less dense first
}

// PhaseReport is one of a stream's phases, per mole of the phase, and its
// transport (format 5, M5b's D16): each a number, or null with why in
// transport_notes.
pub struct PhaseReport {
pub:
	phase                string // 'vapour', 'liquid' or 'liquid2', as the flash labels it (M6's D9)
	fraction             f64    // of the stream's moles
	mole_fractions       []f64
	h                    f64  @[json: 'H'] // J/mol
	s                    f64  @[json: 'S'] // J/(mol·K)
	v                    f64  @[json: 'V'] // m³/mol
	viscosity            ?f64 @[json_null] // Pa·s
	thermal_conductivity ?f64 @[json_null] // W/(m·K)
	surface_tension      ?f64 @[json_null] // N/m, a liquid's; null for a vapour
	// Why each null but a vapour's surface tension, the compounds a liquid's
	// rules left out, and the values taken beyond their correlations' ranges.
	transport_notes []string
}

pub struct UnitReport {
pub:
	name    string
	kind    string @[json: 'type'] // as the file gives it
	inlets  []string // stream names, in port order
	outlets []string
	energy  []EnergyStream // W, into the unit's material
	// balance is on the inlets it was calculated from, which for a tear's
	// consumer are a pass behind the stream reported. A reactor's is on its
	// elements.
	balance Balance
	// profile is a reactor's state along it, if it has one (format 2).
	profile ?[]ProfileReport @[json_null]
	// warnings are what its results should be read with, though they stand,
	// such as a conversion past equilibrium (format 2).
	warnings []string
	// column is a column's answer, and shortcut a shortcut column's design
	// (format 6).
	column   ?ColumnReport   @[json_null]
	shortcut ?ShortcutReport @[json_null]
	// exchanger is a heat exchanger's answer (format 6).
	exchanger ?ExchangerReport @[json_null]
	// extractor is an extractor's answer (format 10).
	extractor ?ExtractorReport @[json_null]
	// pipe is a pipe's answer (format 10).
	pipe ?PipeReport @[json_null]
	// yields are what a yield reactor made (format 10).
	yields ?YieldReport @[json_null]
}

// YieldReport is what a yield reactor made (format 10, M16's D15), and how each element
// comes out of it: none where something it made or used has no formula, which are named.
pub struct YieldReport {
pub:
	mass       f64 // kg/s that its yields are of
	made       []MadeReport
	elements   []ElementReport
	no_formula []string
}

// MadeReport is how much of a component a yield reactor made, by its yield.
pub struct MadeReport {
pub:
	component string
	rate      f64 // kg/s
}

// ElementReport is one element's atoms into a unit and out of it.
pub struct ElementReport {
pub:
	element string
	into    f64 @[json: 'in'] // mol/s of atoms
	out     f64
}

// ExtractorReport is an extractor's answer (format 10, M16's D14): each stage, from the one
// its feed enters, what the solvent takes and what of it is lost, and how it was solved.
pub struct ExtractorReport {
pub:
	stages []ExtractorStageReport
	// how much of each component that comes mostly with the feed leaves in the extract, and
	// of each that comes mostly with the solvent in the raffinate, of all of it that's fed
	taken      []ShareReport
	lost       []ShareReport
	iterations int
	residuals  []f64  // the worst row over the size of its terms, at each iteration and the end
	start      string // what it was solved from
}

// ExtractorStageReport is one stage of an extractor.
pub struct ExtractorStageReport {
pub:
	t         f64 @[json: 'T'] // K
	p         f64 @[json: 'P'] // Pa
	raffinate f64   // the raffinate leaving it, for the next stage, mol/s
	extract   f64   // the extract leaving it, for the one before
	x         []f64 // each component's mole fraction in the raffinate
	y         []f64 // in the extract
	k         []f64 @[json: 'K'] // y/x, 0 for a component in neither inlet
	duty      f64 // W, what holds it at its T, 0 where no heat is added
}

// ShareReport is how much of a component does something, as a part of all that's fed.
pub struct ShareReport {
pub:
	component string
	fraction  f64
}

// PipeReport is a pipe's answer (format 10, M16's D13): where its pressure went, and
// what flows along it, from the inlet.
pub struct PipeReport {
pub:
	friction     f64 // Pa lost to friction, its fittings' among it
	rise         f64 // Pa lost to the rise; below 0, gained by going down
	acceleration f64 // Pa lost to speeding up
	points       []PipePointReport
}

// PipePointReport is a pipe at one place along it.
pub struct PipePointReport {
pub:
	length          f64 // m from the inlet
	t               f64 @[json: 'T'] // K, of what flows as it flows
	p               f64 @[json: 'P'] // Pa
	vapour_fraction f64
	speed           f64    // m/s: two phases', their volumes together
	liquid_holdup   f64    // the share of the pipe that's full of liquid
	flow            string // liquid, gas, or two phases' pattern
	reynolds        f64
	friction_factor f64 // Darcy's
}

// ExchangerReport is a heat exchanger's answer (format 6, M7's D17).
pub struct ExchangerReport {
pub:
	duty         f64 // W, from the hot side to the cold
	ua           f64 @[json: 'UA'] // W/K, by zones along the curves
	min_approach f64 // K, the least of hot less cold along the curves
	approach_at  f64 // its place, as a fraction of the duty from the hot inlet
	curves       []ExchangerPointReport
}

// ExchangerPointReport is a point along an exchanger's curves.
pub struct ExchangerPointReport {
pub:
	duty   f64 // W exchanged from the hot inlet to here
	t_hot  f64 @[json: 'T_hot'] // K
	t_cold f64 @[json: 'T_cold']
}

// ColumnReport is a column's answer (format 6, M7's D15): each stage from
// the top, each spec as met, and how it was solved.
pub struct ColumnReport {
pub:
	stages     []StageReport
	specs      []ColumnSpecReport
	method     string // the method that finished it
	iterations int    // its iterations
	// the worst row over the size of its terms at each iteration, and at
	// the end
	residuals []f64
	// inside-out's outer and inner iterations, 0 if it didn't run, and why
	// it didn't give the start, if it didn't
	outer    int
	inner    int
	fallback string
}

// StageReport is one stage of a column, from the top.
pub struct StageReport {
pub:
	t        f64 @[json: 'T'] // K
	p        f64 @[json: 'P'] // Pa
	v        f64 @[json: 'V'] // the vapour leaving it, the draws apart, mol/s
	l        f64 @[json: 'L'] // the liquid
	x        []f64 // each component's mole fraction in the liquid
	y        []f64 // in the vapour
	k        []f64 @[json: 'K']        // y/x, 0 for a component in no feed
	h_liquid f64   @[json: 'H_liquid'] // J/mol
	h_vapour f64   @[json: 'H_vapour']
	// a tray's Murphree efficiency, left out of an equilibrium stage; its K is then
	// φᴸ/φⱽ, not y/x
	efficiency ?f64
}

// ColumnSpecReport is a column's spec as met: its two sides in SI, and how
// far apart they are over its scale.
pub struct ColumnSpecReport {
pub:
	spec     string
	lhs      f64
	rhs      f64
	residual f64
}

// ShortcutReport is a shortcut column's design (format 6, M7's D4).
pub struct ShortcutReport {
pub:
	n_min      f64 @[json: 'N_min']
	r_min      f64 @[json: 'R_min']
	r          f64 @[json: 'R']
	n          f64 @[json: 'N']            // equilibrium stages, a partial reboiler's among them
	n_rect     f64 @[json: 'N_rectifying'] // Kirkbride's above the feed
	n_strip    f64 @[json: 'N_stripping']
	feed_stage int
	alpha      []f64 // over the heavy key, each component's
	q          f64   // the feed's liquid fraction
	t_top      f64 @[json: 'T_top'] // K
	t_bottom   f64 @[json: 'T_bottom']
}

// ProfileReport is a point of a reactor's profile.
pub struct ProfileReport {
pub:
	volume      f64 // m³ from the inlet
	length      f64 // m from the inlet, for a reactor of known length; else 0
	t           f64 @[json: 'T'] // K
	p           f64 @[json: 'P'] // Pa
	molar_flows []f64 // mol/s
}

pub struct SolverReport {
pub:
	method         Method
	tol            f64
	max_iterations int
}

// BlockReport is a block of the plan, and how its tears converged.
pub struct BlockReport {
pub:
	units  []string // in calculation order
	tears  []string
	cycles int
	// solved_by is what finished it (format 9): 'direct', 'wegstein',
	// 'broyden' or 'newton'; 'brent' for one spec alone, 'nested' for specs met
	// around their tears converged at each try; and '' for a block calculated
	// once, or that failed. iterations are Newton's steps, whichever finished it.
	solved_by  string
	iterations int
	// residuals has a row for each pass, with each tear's largest change as a
	// fraction of its scale (D7). It's empty for a block with no tears, which is
	// calculated once, and for one in which a failure came before a pass finished.
	residuals [][]f64
	// specs are those met with the block, and spec_residuals has a row for each
	// evaluation of them, each one's residual (format 3).
	specs          []string
	spec_residuals [][]f64
	loops          []string // the closed loops in it (format 10)
}

pub struct ErrorReport {
pub:
	kind        string // a Failure, or 'other' for an error from outside this module
	message     string // all of it, as one line
	unit        string
	reason      string
	cause       ?string @[json_null] // the flash's own failure, such as more_phases
	line        int
	key         string
	suggestions []string
}

// version is reflux's own, from v.mod.
pub fn version() string {
	m := vmod.decode(@VMOD_FILE) or { return 'unknown' }
	return m.version
}

// report is a solved flowsheet's report.
pub fn (l Loaded) report(sol Solution) Report {
	streams := l.stream_reports(sol)
	mut units := []UnitReport{}
	for i, p in l.sheet.units {
		units << UnitReport{
			name:      p.unit.name
			kind:      l.types[i] or { '' }
			inlets:    p.inlets
			outlets:   p.outlets
			energy:    sol.units[i].energy
			balance:   sol.units[i].balance()
			profile:   profile_report(sol.units[i].profile)
			warnings:  sol.units[i].warnings
			column:    column_report(sol.units[i].column)
			shortcut:  shortcut_report(sol.units[i].shortcut)
			exchanger: exchanger_report(sol.units[i].exchanger)
			extractor: l.extractor_report(sol.units[i].extractor)
			pipe:      pipe_report(sol.units[i].pipe)
			yields:    l.yield_report(sol.units[i].yields)
		}
	}
	return Report{
		format:     report_format
		reflux:     version()
		status:     'solved'
		components: l.component_reports()
		assays:     l.assay_reports()
		model:      l.model
		streams:    streams
		units:      units
		solver:     l.solver_report()
		blocks:     block_reports(l.sheet, sol.plan, sol.history, l.specs)
		notes:      sol.plan.notes
		balance:    sol.balance
		worst_unit: sol.worst
		specs:      l.spec_reports(sol)
		loops:      sol.loops.map(l.loop_report(it, sol.plan.nets))
		models:     l.models.map(NamedModelReport{it.name, it.report})
		crossings:  sol.crossings.map(CrossingReport{it.stream, it.from, it.to, it.jump})
	}
}

fn (l Loaded) loop_report(x LoopResult, nets []Net) LoopReport {
	mut units := []string{}
	for net in nets {
		if x.stream in net.streams {
			units = net.units.map(l.sheet.units[it].unit.name)
		}
	}
	return LoopReport{
		name:            x.name
		stream:          x.stream
		units:           units
		molar_flow:      x.flow
		t:               x.t
		p:               x.p
		vapour_fraction: x.beta
		energy:          x.energy
		sum:             x.sum
	}
}

// stream_reports is a solution's stream table, as its report has it: the
// feeds, then each unit's outlets. The C API gives it alone, without the
// rest of the report (M10b step 12's fallback).
pub fn (l Loaded) stream_reports(sol Solution) []StreamReport {
	from, to := l.sheet.ends()
	mut streams := []StreamReport{}
	for name in l.sheet.stream_order() {
		streams << stream_report(l.stream_fluid(name), l.stream_transport(name), name, sol.streams[name],
			end(from, name), end(to, name))
	}
	return streams
}

// StreamEnds is a stream's name and the units at its ends, as its report
// gives them.
pub struct StreamEnds {
pub:
	name string
	from ?string @[json_null] // the unit it leaves, or none for a feed
	to   ?string @[json_null] // the unit it enters, or none for a product
}

// Layout is the shape of a flowsheet's stream table, which no solve or
// input changes: its compounds as the file names them, and its streams in
// the report's order.
pub struct Layout {
pub:
	components []string
	streams    []StreamEnds
}

// layout is the flowsheet's stream table's shape.
pub fn (l Loaded) layout() Layout {
	from, to := l.sheet.ends()
	return Layout{
		components: l.component_reports().map(it.name)
		streams:    l.sheet.stream_order().map(StreamEnds{it, end(from, it), end(to, it)})
	}
}

// stream_fluid is the fluid a stream is in (M7's D16): its maker's model's,
// or for a feed its taker's, or the flowsheet's own.
pub fn (l Loaded) stream_fluid(name string) thermo.Fluid {
	for p in l.sheet.units {
		if name in p.outlets {
			return p.fluid or { l.fluid }
		}
	}
	return l.sheet.taker_fluid(name) or { l.fluid }
}

// stream_transport is what gives a stream's phases their transport: its
// model's.
fn (l Loaded) stream_transport(name string) ?transport.Model {
	mut model := ''
	for p in l.sheet.units {
		if name in p.outlets {
			model = p.model
			break
		}
	}
	if model == '' {
		for p in l.sheet.units {
			if name in p.inlets && l.sheet.feeds.any(it.name == name) {
				model = p.model
				break
			}
		}
	}
	if model == '' {
		return l.transport
	}
	for m in l.models {
		if m.name == model {
			return m.transport
		}
	}
	return l.transport
}

// spec_reports is each spec as the solution met it.
fn (l Loaded) spec_reports(sol Solution) []SpecReport {
	mut out := []SpecReport{}
	for r in sol.specs {
		spec := l.specs.filter(it.name == r.name)
		out << SpecReport{
			name:     r.name
			vary:     r.key
			value:    r.value
			unit:     spec.map(if it.input.dim.is_dimensionless() {
				''
			} else {
				si_text(it.input.dim)
			})[0] or {
				''
			}
			until:    spec.map(it.until.plain())[0] or { '' }
			lhs:      r.lhs
			rhs:      r.rhs
			residual: r.residual
		}
	}
	return out
}

// profile_report is a unit's profile as the report gives it, none for a unit
// without one.
fn profile_report(p ?Profile) ?[]ProfileReport {
	pr := p or { return none }
	return pr.points.map(ProfileReport{
		volume:      it.volume
		length:      it.length
		t:           it.t
		p:           it.p
		molar_flows: it.flows
	})
}

// column_report is a column's answer as the report gives it.
fn column_report(c ?ColumnResult) ?ColumnReport {
	r := c or { return none }
	return ColumnReport{
		stages:     r.stages.map(StageReport{
			t:          it.t
			p:          it.p
			v:          it.v
			l:          it.l
			x:          it.x
			y:          it.y
			k:          it.k
			h_liquid:   it.h_liquid
			h_vapour:   it.h_vapour
			efficiency: if it.efficiency < 1.0 { ?f64(it.efficiency) } else { none }
		})
		specs:      r.specs.map(ColumnSpecReport{
			spec:     it.text
			lhs:      it.lhs
			rhs:      it.rhs
			residual: it.residual
		})
		method:     r.method
		iterations: r.iterations
		residuals:  r.norms
		outer:      r.outer
		inner:      r.inner
		fallback:   r.fallback
	}
}

// exchanger_report is a heat exchanger's answer as the report gives it.
fn exchanger_report(x ?ExchangerResult) ?ExchangerReport {
	r := x or { return none }
	return ExchangerReport{
		duty:         r.duty
		ua:           r.ua
		min_approach: r.min_approach
		approach_at:  r.approach_at
		curves:       r.points.map(ExchangerPointReport{it.duty, it.t_hot, it.t_cold})
	}
}

// extractor_report is an extractor's answer as the report gives it, each component by its
// name in the file.
fn (l Loaded) extractor_report(x ?ExtractorResult) ?ExtractorReport {
	r := x or { return none }
	return ExtractorReport{
		stages:     r.stages.map(ExtractorStageReport{
			t:         it.t
			p:         it.p
			raffinate: it.raffinate
			extract:   it.extract
			x:         it.x
			y:         it.y
			k:         it.k
			duty:      it.duty
		})
		taken:      r.taken.map(ShareReport{l.names[it.component], it.fraction})
		lost:       r.lost.map(ShareReport{l.names[it.component], it.fraction})
		iterations: r.iterations
		residuals:  r.norms
		start:      r.start
	}
}

// pipe_report is a pipe's answer as the report gives it.
fn pipe_report(x ?PipeResult) ?PipeReport {
	r := x or { return none }
	return PipeReport{
		friction:     r.friction
		rise:         r.lift
		acceleration: r.acceleration
		points:       r.points.map(PipePointReport{
			length:          it.length
			t:               it.t
			p:               it.p
			vapour_fraction: it.vapour
			speed:           it.speed
			liquid_holdup:   it.holdup
			flow:            it.flow
			reynolds:        it.reynolds
			friction_factor: it.factor
		})
	}
}

// yield_report is what a yield reactor made as the report gives it: what it has a yield
// for, each component by its name in the file.
fn (l Loaded) yield_report(x ?YieldResult) ?YieldReport {
	r := x or { return none }
	mut made := []MadeReport{}
	for i, rate in r.made {
		if rate > 0.0 {
			made << MadeReport{l.names[i], rate}
		}
	}
	return YieldReport{
		mass:       r.mass
		made:       made
		elements:   r.elements.map(ElementReport{it.symbol, it.into, it.out})
		no_formula: r.uncounted.map(l.names[it])
	}
}

// shortcut_report is a shortcut column's design as the report gives it.
fn shortcut_report(c ?ShortcutResult) ?ShortcutReport {
	r := c or { return none }
	return ShortcutReport{
		n_min:      r.n_min
		r_min:      r.r_min
		r:          r.r
		n:          r.n
		n_rect:     r.n_rect
		n_strip:    r.n_strip
		feed_stage: r.feed_stage
		alpha:      r.alpha
		q:          r.q
		t_top:      r.t_top
		t_bottom:   r.t_bottom
	}
}

// failure is the report of a flowsheet that loaded and failed in solving: the
// error, and the history as far as it got.
pub fn (l Loaded) failure(err IError) Report {
	history := if err is FlowsheetError { err.history } else { []TearHistory{} }
	return Report{
		format:     report_format
		reflux:     version()
		status:     'failed'
		error:      error_report(err)
		components: l.component_reports()
		assays:     l.assay_reports()
		model:      l.model
		solver:     l.solver_report()
		blocks:     block_reports(l.sheet, l.plan, history, l.specs)
		notes:      l.plan.notes
	}
}

// load_failure is the report of a flowsheet that didn't load.
pub fn load_failure(err IError) Report {
	return Report{
		format: report_format
		reflux: version()
		status: 'failed'
		error:  error_report(err)
	}
}

fn (l Loaded) component_reports() []ComponentReport {
	comps := l.fluid.model.components()
	mut out := []ComponentReport{cap: comps.len}
	for i, c in comps {
		out << ComponentReport{
			name:       l.names[i] or { c.name }
			compound:   c.name
			molar_mass: c.mw
			cut:        l.petroleum.report_of(l.names[i] or { c.name })
		}
	}
	return out
}

fn (l Loaded) solver_report() SolverReport {
	return SolverReport{
		method:         l.params.method
		tol:            l.params.tol
		max_iterations: l.params.max_iterations
	}
}

// stream_order is every stream once: the feeds, then each unit's outlets, unit
// by unit, which is the order a reader follows the process in. An open
// outlet has no stream.
fn (f Flowsheet) stream_order() []string {
	mut out := f.feeds.map(it.name)
	for p in f.units {
		out << p.outlets.filter(it != '')
	}
	return out
}

// ends is the unit each stream leaves, and the unit each enters.
fn (f Flowsheet) ends() (map[string]string, map[string]string) {
	mut from, mut to := map[string]string{}, map[string]string{}
	for p in f.units {
		for name in p.outlets {
			from[name] = p.unit.name
		}
		for name in p.inlets {
			to[name] = p.unit.name
		}
	}
	return from, to
}

// end is the unit at a stream's end, or none where it's a feed or a product.
fn end(units map[string]string, stream string) ?string {
	return units[stream] or { return none }
}

fn stream_report(fl thermo.Fluid, tm ?transport.Model, name string, st Stream, from ?string, to ?string) StreamReport {
	comps := fl.model.components()
	z := st.result.z
	mut mass := []f64{len: comps.len}
	mut per_mole := 0.0 // kg/mol of the mixture
	for i, c in comps {
		mass[i] = st.flows[i] * c.mw
		per_mole += z[i] * c.mw
	}
	mut w := []f64{len: comps.len}
	for i, c in comps {
		w[i] = z[i] * c.mw / per_mole
	}
	return StreamReport{
		name:            name
		from:            from
		to:              to
		t:               st.t
		p:               st.p
		vapour_fraction: st.beta
		molar_flow:      st.total()
		mass_flow:       numeric.sum(mass)
		volume_flow:     st.total() * st.v
		h:               st.h
		s:               st.s
		v:               st.v
		molar_flows:     st.flows.clone()
		mass_flows:      mass
		mole_fractions:  z.clone()
		mass_fractions:  w
		phases:          st.result.phases.map(phase_report(fl, tm, st, it))
	}
}

// phase_report is a phase, whose state is one mole of it, as of_flash has
// it, with its transport at the stream's T and P (D11: after the solve, so
// nothing else moves).
fn phase_report(fl thermo.Fluid, tm ?transport.Model, st Stream, ph flash.Phase) PhaseReport {
	pr := fl.props(ph.state)
	m := tm or {
		return PhaseReport{
			phase:           ph.label.name()
			fraction:        ph.fraction
			mole_fractions:  ph.state.n.clone()
			h:               pr.h
			s:               pr.s
			v:               ph.state.v
			transport_notes: ['no transport model']
		}
	}
	tr := m.phase(ph.label, st.t, st.p, ph.state.n, ph.state.v)
	mut notes := tr.reasons(ph.label)
	notes << tr.notes
	return PhaseReport{
		phase:                ph.label.name()
		fraction:             ph.fraction
		mole_fractions:       ph.state.n.clone()
		h:                    pr.h
		s:                    pr.s
		v:                    ph.state.v
		viscosity:            reported(tr.viscosity)
		thermal_conductivity: reported(tr.conductivity)
		surface_tension:      reported(tr.surface_tension)
		transport_notes:      notes
	}
}

// reported is a transport value as the report gives it: its number, or none.
fn reported(r transport.Result) ?f64 {
	if r.ok() {
		return r.value
	}
	return none
}

// block_reports is the plan's blocks, each with the history of its tears and
// specs. The history has an entry for each block with tears or specs that
// solve reached, in order.
fn block_reports(f Flowsheet, plan Plan, history []TearHistory, specs []Spec) []BlockReport {
	mut out := []BlockReport{cap: plan.blocks.len}
	mut next := 0
	for b in plan.blocks {
		mut rows := [][]f64{}
		mut spec_rows := [][]f64{}
		mut by, mut iterations := '', 0
		if (b.tears.len > 0 || b.specs.len > 0) && next < history.len {
			rows = history[next].residuals.clone()
			spec_rows = history[next].spec_residuals.clone()
			by, iterations = history[next].solved_by, history[next].iterations
			next++
		}
		out << BlockReport{
			units:          b.units.map(f.units[it].unit.name)
			tears:          b.tears
			cycles:         b.cycles
			solved_by:      by
			iterations:     iterations
			residuals:      rows
			specs:          b.specs.map(specs[it].name)
			spec_residuals: spec_rows
			loops:          b.loops.map(f.loops[it].name)
		}
	}
	return out
}

// error_report is a failure as a report gives it, for the solve's report and a study's.
pub fn error_report(err IError) ErrorReport {
	if err is FlowsheetError {
		return ErrorReport{
			kind:        err.kind.str()
			message:     err.msg()
			unit:        err.unit
			reason:      err.reason
			cause:       if c := err.cause { c.str() } else { none }
			line:        err.line
			key:         err.key
			suggestions: err.suggestions
		}
	}
	return ErrorReport{
		kind:    'other'
		message: err.msg()
		reason:  err.msg()
	}
}

// json is the report as JSON, a value to a line, so that two reports diff well.
// json2 writes each number as the shortest decimal that reads back as the same
// double.
pub fn (r Report) json() string {
	return json2.encode(r, prettify: true, indent_string: '  ') + '\n'
}

// csv is the streams as CSV: a row for each, and a column for each of a
// stream's values in the JSON but its phases, named by its JSON key with its
// unit. Each number reads back as the same double.
pub fn (r Report) csv() string {
	mut head := ['stream', 'from', 'to', 'T [K]', 'P [Pa]', 'vapour_fraction', 'molar_flow [mol/s]',
		'mass_flow [kg/s]', 'volume_flow [m3/s]', 'H [J/mol]', 'S [J/(mol K)]', 'V [m3/mol]']
	for key in ['molar_flows', 'mass_flows', 'mole_fractions', 'mass_fractions'] {
		unit := match key {
			'molar_flows' { ' [mol/s]' }
			'mass_flows' { ' [kg/s]' }
			else { '' }
		}
		for c in r.components {
			head << '${key}.${c.name}${unit}'
		}
	}
	mut w := csv.new_writer()
	w.write(head) or {}
	for s in r.streams {
		mut row := [s.name, s.from or { '' }, s.to or { '' }]
		for x in [s.t, s.p, s.vapour_fraction, s.molar_flow, s.mass_flow, s.volume_flow, s.h, s.s,
			s.v] {
			row << x.str()
		}
		for values in [s.molar_flows, s.mass_flows, s.mole_fractions, s.mass_fractions] {
			for x in values {
				row << x.str()
			}
		}
		w.write(row) or {}
	}
	return w.str()
}
