module flowsheet

import activity
import components
import kinetics
import math
import numeric
import os
import quantity
import thermo
import toml
import toml.ast
import transport

// The formats this reflux reads (D9): 1, M4's; 2, which adds M9's
// reactions and reactors (D11); 3, which adds M8's specs (D16); 4, which
// adds M6's γ–φ fluids and the decanter (D12); 5, which adds M5b's IF97
// and liquid pairs' Grunberg–Nissan G (D15); 6, which adds M7's columns
// (D14); 7, M10b's (its D11), which the Python package writes, and which
// adds its `python` unit from M10b step 7; 8, M12's equations of state; 9,
// M14's [diagram], the layout (D6); 10, M13's Newton (its D14); and 11, M16's
// closed loops and petroleum cuts (its D5 and D8). A later one comes with a migration.
const file_formats = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]

// known_format refuses a file's format if this reflux doesn't read it.
fn (s &Section) known_format(given i64) ! {
	if given !in file_formats.map(i64(it)) {
		formats := file_formats.map(it.str())
		return s.fail('format', 'this reflux reads format ${formats[..formats.len - 1].join(', ')} or ${formats.last()}, not ${given}',
			[])
	}
}

// How deep arrays and inline tables may nest. No flowsheet goes past 2, and
// V's parser recurses, so it's what stops a file overflowing the stack.
const max_nesting = 32

// LoadParams are load's options.
@[params]
pub struct LoadParams {
pub:
	// db is the component data, if the caller has it: otherwise the data root's
	// (components.data_root()) is read. A file's own data directories go after
	// its root's compounds.
	db ?components.Database
	// dir is what a file's data directories are relative to.
	dir string
	// makers are unit types beyond the built-in ones (D1).
	makers map[string]Maker
	// classes are the units written in another language that a `python`
	// unit may name (M10b's D8): the Python package's, registered with the
	// flowsheet. Without them a file with one is refused.
	classes ?Classes
	// flashes keeps feeds' flashes between loads, for an editor loading a
	// file at each keystroke (M14 step 2); with none, each feed is flashed.
	flashes ?&Flashes
	// reads gets what each key was read as, for the editor (M14 step 3).
	reads ?&Reads
}

// Context is what a unit's maker may need beyond its own table: the file's
// format, its components as reactions know them, with their records, and
// its reactions, built (format 2's, D11), and the classes a `python` unit
// may name (M10b).
pub struct Context {
pub:
	format   int
	species  []kinetics.Species
	records  []components.Record
	kinetics ?kinetics.Kinetics
	classes  ?Classes
	// The transport properties of what flows in a unit (M16's pipe): [model]'s, and those
	// of each model of a unit's own, by its name.
	transport  ?transport.Model
	transports map[string]transport.Model
}

// mass_defect is the furthest a component's molar mass is from its atoms', g/mol.
pub fn (c Context) mass_defect() f64 {
	mut worst := 0.0
	for i, r in c.records {
		f := c.species[i].formula or { continue }
		atoms := f.mass() or { continue }
		mw := r.constants.mw or { continue }
		worst = math.max(worst, 1e3 * math.abs(mw - atoms))
	}
	return worst
}

// Loaded is a flowsheet file, read and checked: ready to solve, or to write
// back.
pub struct Loaded {
pub:
	fluid  thermo.Fluid
	model  ModelReport // how the fluid was built, for the report (M6's D13)
	sheet  Flowsheet
	params SolveParams
	root   map[string]ast.Value // the file, for write
	// For the report: the components as the file names them, each unit's type in
	// the order of sheet.units, and the plan solve will follow.
	names []string
	types []string
	plan  Plan
	// petroleum is the file's cuts and curves (M16's D8), and spreads the curves' names
	// among the components.
	petroleum Petroleum
	spreads   []Spread
	// What remaking a feed or unit needs (M8's D4): the file's text, for its
	// lines, the makers and what they're given.
	text    string
	makers  map[string]Maker
	context Context
	// source is what reading the whole file again needs, for one of the numbers its
	// components are made from.
	source ?&Source
	// What an expression over the flowsheet may name (M8's D3), and the
	// file's specs (D5).
	variables Variables
	specs     []Spec
	studies   []StudyPlan // the file's [study.NAME], for the study module (D16)
	// The file's [optimize.NAME], for the study module (D13).
	optimizations []OptimizePlan
	// The file's [reconcile.NAME], for the study module (M13's D13).
	reconciliations []ReconcilePlan
	// The file's [controller.NAME] and [dynamic.NAME], for the dynamics module
	// (M13's D21 and D22).
	controllers []ControllerPlan
	dynamics    []DynamicPlan
	// What gives each phase in the report its transport (M5b's D16): the
	// fluid's compounds' correlations with the file's pairs, or water's own.
	// A Loaded made by hand may have none, and its phases then have none.
	transport ?transport.Model
	// models are the file's [model.NAME], each a unit's by its `model`
	// (M7's D16); [model] is the flowsheet's own, fluid's.
	models []NamedModel
	// diagram is the file's [diagram], its layout (M14's D6), which solving
	// reads past.
	diagram Diagram
}

// NamedModel is one of a file's [model.NAME] (M7's D16): a model of its
// own, which a unit takes by name, with the same components as [model].
pub struct NamedModel {
pub:
	name      string
	fluid     thermo.Fluid
	report    ModelReport
	transport ?transport.Model
}

// Source is what a file was read with: its options, and its data, open.
@[heap]
struct Source {
	params LoadParams
	data   components.Database
}

// load reads a flowsheet file. See load_text.
pub fn load(path string, params LoadParams) !Loaded {
	text := os.read_file(path) or { return file_error(0, path, "it can't be read: ${err.msg()}", []) }
	return load_text(text, LoadParams{
		...params
		dir: os.dir(path)
	})
}

// load_text reads a flowsheet (D9): docs/flowsheet-format.md describes the
// format. Everything is checked here, each value for its own reason, and the
// streams for joining up, so that a file that loads can only fail in solving.
// Failure is a FlowsheetError of kind .bad_file with the line, or the failure
// of whatever it was building.
pub fn load_text(text string, params LoadParams) !Loaded {
	if mut flashes := params.flashes {
		loaded := load_checked(text, params, mut flashes)!
		flashes.sweep()
		return loaded
	}
	mut none_kept := Flashes{}
	return load_checked(text, params, mut none_kept)
}

// fluid_free are the top-level tables that build no fluid: a change to them
// keeps the feeds' flashes (Flashes).
const fluid_free = ['feed', 'loop', 'unit', 'estimate', 'spec', 'study', 'optimize', 'reconcile',
	'controller', 'dynamic', 'fit', 'solver', 'diagram', 'reaction', 'site', 'definitions']

// load_checked is load_text, the feeds' flashes kept in flashes when the
// caller keeps them (params.flashes).
fn load_checked(text string, params LoadParams, mut flashes Flashes) !Loaded {
	check_text(text)!
	doc := toml.parse_text(text) or {
		line, reason := syntax_error(err.msg(), text)
		return file_error(line, '', reason, [])
	}
	return load_root(doc.ast.table as map[string]ast.Value, text, params, none, mut flashes)
}

// load_root is load_checked from the file's tables, on data already open if it is: a
// file read, or read again with one of its cuts' numbers another.
fn load_root(root map[string]ast.Value, text string, params LoadParams, opened ?components.Database, mut flashes Flashes) !Loaded {
	keeping := params.flashes != none
	mut top := Section{
		path:  ''
		table: root
		text:  text
		reads: params.reads or {
			&Reads{
				off: true
			}
		}
	}
	given := top.integer('format')!
	top.known_format(given)!
	listed := read_components(mut top, given, params, opened, 'a flowsheet')!
	component_names, db, names_line, spreads := listed.names, listed.db, listed.line, listed.spreads
	if keeping {
		mut models := ['${given}', params.dir]
		for key, v in root {
			if key !in fluid_free {
				models << '[${key}] ${v}'
			}
		}
		flashes.begin(models.join('\n'))
	}
	cache := Kept{
		on:      keeping
		flashes: flashes
	}

	mut model := top.child('model')!
	model.spreads = spreads
	// [model.NAME]: each a model of its own (M7's D16), which a unit takes
	// by name, read before [model]'s own keys.
	mut own := []string{}
	for key, v in model.table {
		if v is map[string]ast.Value {
			own << key
		}
	}
	mut named := []NamedModel{}
	for key in own {
		if given < 6 {
			return model.fail(key, 'a model of its own, [model.${key}], needs format 6 (M7), and this file is format ${given}',
				[])
		}
		mut ms := model.child(key)!
		ms.spreads = spreads
		m := listed.noted(read_model(mut ms, db, component_names, names_line, int(given))!)
		named << NamedModel{
			name:      key
			fluid:     m.fluid
			report:    ModelReport{
				...m.report
				transport: transport_report(m.transport, component_names, [])
			}
			transport: m.transport
		}
	}
	modelled := listed.noted(read_model(mut model, db, component_names, names_line, int(given))!)
	fl := modelled.fluid
	mut transported := modelled.transport
	mut given_pairs := []GivenPair{}
	if top.has('transport') {
		if given < 5 {
			return top.fail('transport', 'transport needs format 5 (M5b), and this file is format ${given}',
				[])
		}
		mut ts := top.child('transport')!
		given_pairs = read_transport(mut ts, component_names)!
		if given_pairs.len > 0 {
			if modelled.transport is transport.Mixture {
				transported = transport.Mixture{
					...modelled.transport
					pairs: given_pairs.map(it.pair)
				}
			} else {
				return ts.fail('pairs', "${modelled.report.equation} has water's own transport, with no pairs",
					[])
			}
		}
	}

	mut transports := map[string]transport.Model{}
	for m in named {
		if moves := m.transport {
			transports[m.name] = moves
		}
	}

	// The file's components as reactions know them, for a reactor's maker,
	// and in format 2 its reactions.
	mut records := []components.Record{}
	mut species := []kinetics.Species{}
	for name in component_names {
		r := db.find(name) or { return file_error(names_line, 'components.names', err.msg(), []) }
		records << r
		species << species_of(r)
	}
	mut built := ?kinetics.Kinetics(none)
	if given >= 2 && (top.has('reaction') || top.has('site') || top.has('definitions')) {
		built = read_reactions(mut top, species)!
	}
	context := Context{
		format:     int(given)
		species:    species
		records:    records
		kinetics:   built
		classes:    params.classes
		transport:  transported
		transports: transports
	}

	mut solver := if top.has('solver') {
		top.child('solver')!
	} else {
		Section{ path: 'solver', text: text }
	}
	settings := read_solver(mut solver, given)!

	mut sheet := Flowsheet{}
	// From format 9 (M14) a flowsheet may have no feed and no unit yet, as a
	// new one has: it loads with no plan, and only a solve refuses it.
	mut feeds := if given >= 9 && !top.has('feed') {
		Section{
			path: 'feed'
			text: text
		}
	} else {
		top.child('feed')!
	}
	for name in feeds.table.keys() {
		mut s := feeds.child(name)!
		s.components, s.spreads = component_names, spreads
		stream := read_stream(mut s, fl, '', cache) or { return s.located(err) }
		sheet.add_feed(name, stream) or { return s.located(err) }
	}

	mut estimates := map[string]Stream{}
	if top.has('estimate') {
		mut es := top.child('estimate')!
		for name in es.table.keys() {
			mut s := es.child(name)!
			s.components, s.spreads = component_names, spreads
			estimates[name] = read_stream(mut s, fl, '', cache) or { return s.located(err) }
		}
	}

	mut makers := built_in_makers()
	for kind, maker in params.makers {
		makers[kind] = maker
	}
	mut units := if given >= 9 && !top.has('unit') {
		Section{
			path: 'unit'
			text: text
		}
	} else {
		top.child('unit')!
	}
	mut types := []string{}
	for name in units.table.keys() {
		mut s := units.child(name)!
		s.components, s.spreads = component_names, spreads
		s.context = context
		types << read_unit(mut s, name, makers, named, mut sheet)!
	}
	// A feed is read in the model of the unit that takes it, and a tear's
	// estimate in that of the unit that makes it (D16): read again where
	// that's a model of its own, of which there are none without [model.NAME]
	// (each feed's taker was a search of every unit: M14 step 17).
	if named.len > 0 {
		for k, f in sheet.feeds {
			if fl2 := sheet.taker_fluid(f.name) {
				mut s := feeds.child(f.name)!
				s.components, s.spreads = component_names, spreads
				sheet.feeds[k] = Feed{f.name, read_stream(mut s, fl2, sheet.taker_model(f.name),
					cache) or { return s.located(err) }}
			}
		}
	}
	if top.has('estimate') && named.len > 0 {
		mut es := top.child('estimate')!
		for name, _ in estimates {
			if fl2 := sheet.maker_fluid(name) {
				mut s := es.child(name)!
				s.components, s.spreads = component_names, spreads
				estimates[name] = read_stream(mut s, fl2, sheet.maker_model(name), cache) or {
					return s.located(err)
				}
			}
		}
	}
	if top.has('loop') {
		if given < 11 {
			return top.fail('loop', 'a closed loop needs format 11 (M16), and this file is format ${given}',
				[])
		}
		mut loops := top.child('loop')!
		for name in loops.table.keys() {
			mut s := loops.child(name)!
			s.components, s.spreads = component_names, spreads
			x := read_loop(mut s, name, fl)!
			made := sheet.stream_order()
			if x.stream !in made {
				return s.fail('stream', 'there is no stream ${x.stream}', quantity.closest(x.stream, made))
			}
			if x.stream in estimates {
				return s.fail('stream', "${x.stream} has an [estimate] too: a closed loop's first guess is its own T and P",
					[])
			}
			sheet.add_loop(name, x.stream, x.flows, t: x.t, p: x.p, line: x.line) or {
				return s.located(err)
			}
		}
	}
	solve_params := SolveParams{
		...settings
		estimates: estimates
	}
	members, keys := member_names(component_names, species)
	mut loaded := Loaded{
		fluid:     fl
		model:     ModelReport{
			...modelled.report
			transport: transport_report(transported, component_names, given_pairs)
		}
		transport: transported
		models:    named
		sheet:     sheet
		params:    solve_params
		root:      root
		names:     component_names
		types:     types
		petroleum: listed.petroleum
		spreads:   spreads
		text:      text
		makers:    makers
		context:   context
		source:    listed.source(params)
		variables: sheet.variables(members, keys, spreads)
	}
	if top.has('spec') {
		if given < 3 {
			return top.fail('spec', 'specs need format 3', [])
		}
		mut specs := top.child('spec')!
		loaded = Loaded{
			...loaded
			specs: read_specs(mut specs, loaded)!
		}
	}
	if top.has('study') {
		if given < 3 {
			return top.fail('study', 'studies need format 3', [])
		}
		mut studies := top.child('study')!
		loaded = Loaded{
			...loaded
			studies: read_studies(mut studies, loaded)!
		}
	}
	if top.has('optimize') {
		if given < 3 {
			return top.fail('optimize', 'optimisations need format 3', [])
		}
		mut tables := top.child('optimize')!
		loaded = Loaded{
			...loaded
			optimizations: read_optimizations(mut tables, loaded)!
		}
	}
	if top.has('reconcile') {
		if given < 10 {
			return top.fail('reconcile', 'reconciliations need format 10 (M13), and this file is format ${given}',
				[])
		}
		mut tables := top.child('reconcile')!
		loaded = Loaded{
			...loaded
			reconciliations: read_reconciliations(mut tables, loaded)!
		}
	}
	for key in ['controller', 'dynamic'] {
		if !top.has(key) {
			continue
		}
		if given < 10 {
			return top.fail(key, 'runs through time need format 10 (M13), and this file is format ${given}',
				[])
		}
		mut tables := top.child(key)!
		if key == 'controller' {
			loaded = Loaded{
				...loaded
				controllers: read_controllers(mut tables, loaded)!
			}
		} else {
			loaded = Loaded{
				...loaded
				dynamics: read_dynamics(mut tables, loaded)!
			}
		}
	}
	if top.has('diagram') {
		if given < 9 {
			return top.fail('diagram', 'a [diagram] needs format 9 (M14), and this file is format ${given}',
				[])
		}
		mut ds := top.child('diagram')!
		loaded = Loaded{
			...loaded
			diagram: read_diagram(mut ds, sheet)!
		}
	}
	top.finish()!

	// A flowsheet with an open port loads, its streams checked, with no plan:
	// its solves are refused at the port (M14, the owner's notes of
	// 2026-12-23), and the service says so at each. One with no unit yet
	// loads with no plan too, a new flowsheet's start.
	if sheet.units.len == 0 {
		return loaded
	}
	// So does one with a feed no unit takes yet (after step 18), from format 9.
	// And one with a unit that lacks a setting (the owner's review).
	// And one with a closed loop that nothing says what goes round (M16).
	if sheet.open_ports().len > 0 || sheet.unfinished()
		|| (given >= 9 && (sheet.untaken_feeds().len > 0 || sheet.unfilled().len > 0)) {
		sheet.graph() or { return located_plan(err, mut units, mut top) }
		return loaded
	}
	mut torn := solve_params.tears.clone()
	torn << estimates.keys()
	plan := sheet.plan(tears: torn, links: loaded.links()!) or {
		return located_plan(err, mut units, mut top)
	}
	return Loaded{
		...loaded
		plan: plan
	}
}

// located_plan places a failure of the plan, or of the streams' checks: at
// its unit's table, a spec's own, or the file's.
fn located_plan(err IError, mut units Section, mut top Section) IError {
	if err is FlowsheetError && err.unit != '' {
		mut s := units.child(err.unit) or { return err }
		return s.located(err)
	}
	if err is FlowsheetError && (err.key.starts_with('spec.') || err.key.starts_with('loop.')) {
		return err
	}
	return top.located(err)
}

// check_text refuses, each at its line, what V's parser misreads or refuses
// with no line of its own (M15 step 2, for V 0.5.3):
//   - a number with something after it, or an exponent with no digits. V reads
//     `1e5x` as 100000 and `1e` as 0, without a word, and until 0.5.3 read `1x`
//     as 1. A whole number past 64 bits, which V refuses, has the way to
//     write it;
//   - a key of digits and a dash that isn't a bare key with its = (or its . or
//     a header's ]) right after it, as `1-butanol  0.2`. Until 0.5.3 V read
//     such a key up to the next =, or past the end of the text for ever; now
//     it refuses most of them, but with no line, in its parser's own words;
//   - a second key on a line, or a header or a key after one, as `a = "x"b = "y"`. V
//     reads these in a table such as [[model.pairs]], which TOML doesn't (M16 step 14);
//   - nesting past max_nesting. V stops at 1024, with no line.
// It walks strings and comments as TOML has them, and knows where a key may
// start: a line's start outside any brackets, after { or , in an inline
// table, and in a header. Until M15 it refused every \u escape too, which
// could bring V's checker down.
pub fn check_text(text string) ! {
	mut line := 1
	mut i := 0
	// open is the brackets open, innermost last: `[` an array, `{` an inline
	// table, `h` a header's.
	mut open := []u8{}
	// keying is whether a key is being read; prev the last character outside
	// strings, comments and blanks since a key could start (0 there).
	mut keying := true
	mut prev := u8(0)
	// full is whether the line has a key and its = already, or a header.
	mut full := false
	for i < text.len {
		c := text[i]
		match c {
			`\n` {
				line++
				keying = open.len == 0
				if open.len == 0 {
					full = false
				}
				prev = 0
				i++
			}
			`#` {
				for i < text.len && text[i] != `\n` {
					i++
				}
			}
			`'` {
				i, line = skip_literal(text, i, line)
				prev = c
			}
			`"` {
				i, line = skip_basic(text, i, line)
				prev = c
			}
			`[`, `{` {
				if full && open.len == 0 && prev != `=` {
					return file_error(line, '', second_on_a_line, [])
				}
				header := c == `[` && ((open.len == 0 && prev == 0)
					|| (open.len == 1 && open[0] == `h` && prev == `[`))
				open << if header { u8(`h`) } else { c }
				if open.len > max_nesting {
					return file_error(line, '', 'it nests more than ${max_nesting} deep', [])
				}
				keying = header || c == `{`
				prev = c
				i++
			}
			`]`, `}` {
				if open.len > 0 {
					full = full || open.last() == `h`
					open.delete_last()
				}
				keying = false
				prev = c
				i++
			}
			`=` {
				if open.len == 0 {
					if full {
						return file_error(line, '', second_on_a_line, [])
					}
					full = true
				}
				keying = false
				prev = c
				i++
			}
			`,` {
				keying = open.len > 0 && open.last() == `{`
				prev = c
				i++
			}
			else {
				if keying && c.is_digit() && prev in [u8(0), `{`, `,`, `[`, `.`] {
					mut j := i
					for j < text.len && text[j].is_digit() {
						j++
					}
					if j < text.len && text[j] == `-` {
						for j < text.len && (text[j].is_letter() || text[j].is_digit()
							|| text[j] == `_` || text[j] == `-`) {
							j++
						}
						for j < text.len && (text[j] == ` ` || text[j] == `\t`) {
							j++
						}
						in_header := open.len > 0 && open.last() == `h`
						if j >= text.len || !(text[j] == `=` || text[j] == `.`
							|| (in_header && text[j] == `]`)) {
							return file_error(line, '', 'a key of digits and a dash needs its = right after it',
								[])
						}
					}
					prev = text[j - 1]
					i = j
					continue
				}
				if !keying && prev in [u8(0), `=`, `[`, `,`] && (c.is_digit()
					|| (c in [`+`, `-`] && i + 1 < text.len && text[i + 1].is_digit())) {
					mut j := i + 1
					for j < text.len && (text[j].is_letter() || text[j].is_digit()
						|| text[j] in [`_`, `.`, `+`, `-`]) {
						j++
					}
					why := number_fault(text[i..j])
					if why != '' {
						return file_error(line, '', why, [])
					}
					prev = text[j - 1]
					i = j
					continue
				}
				if c != ` ` && c != `\t` && c != `\r` {
					prev = c
				}
				i++
			}
		}
	}
}

const second_on_a_line = 'a key or a table begins a line of its own, and there is something before it on this one'

// number_fault is why a bare value that begins like a number isn't one, or ''.
// A date, a time and a hexadecimal, octal or binary number are V's to judge,
// and so is what V refuses with an excerpt, which has its line: `01`, `1.`.
fn number_fault(t string) string {
	if t.len > 4 && t[4] == `-` && t[..4].bytes().all(it.is_digit()) {
		return ''
	}
	body := if t[0] in [`+`, `-`] { t[1..] } else { t }
	if body.len > 1 && body[0] == `0` && body[1] in [`x`, `o`, `b`] {
		return ''
	}
	plain := body.replace('_', '')
	if plain.bytes().all(it.is_digit()) {
		// i64's least below zero, u64's greatest above it: what V reads.
		most := if t[0] == `-` { '9223372036854775808' } else { '18446744073709551615' }
		if plain.len > most.len || (plain.len == most.len && plain > most) {
			return '`${t}` is too long for a whole number: write it as ${t}.0'
		}
		return ''
	}
	return if decimal(plain) { '' } else { '`${t}` is not a number' }
}

// decimal is whether s is digits, with a point or an exponent of digits.
fn decimal(s string) bool {
	mut i := past_digits(s, 0)
	if i < s.len && s[i] == `.` {
		i = past_digits(s, i + 1)
	}
	if i < s.len && s[i] in [`e`, `E`] {
		i++
		if i < s.len && s[i] in [`+`, `-`] {
			i++
		}
		first := i
		i = past_digits(s, i)
		if i == first {
			return false
		}
	}
	return i == s.len
}

fn past_digits(s string, from int) int {
	mut i := from
	for i < s.len && s[i].is_digit() {
		i++
	}
	return i
}

// skip_literal is past a literal string, single or triple quoted.
fn skip_literal(text string, start int, first int) (int, int) {
	mut line := first
	triple := starts_at(text, start, "'''")
	mut i := start + if triple { 3 } else { 1 }
	for i < text.len {
		if text[i] == `\n` {
			line++
			if !triple {
				return i, line - 1
			}
		}
		if triple && starts_at(text, i, "'''") {
			return i + 3, line
		}
		if !triple && text[i] == `'` {
			return i + 1, line
		}
		i++
	}
	return i, line
}

// skip_basic is past a basic string, single or triple quoted.
fn skip_basic(text string, start int, first int) (int, int) {
	mut line := first
	triple := starts_at(text, start, '"""')
	mut i := start + if triple { 3 } else { 1 }
	for i < text.len {
		c := text[i]
		if c == `\\` {
			i += 2
			continue
		}
		if c == `\n` {
			line++
			if !triple {
				return i, line - 1
			}
		}
		if triple && starts_at(text, i, '"""') {
			return i + 3, line
		}
		if !triple && c == `"` {
			return i + 1, line
		}
		i++
	}
	return i, line
}

// syntax_error is the line and reason in an error from V's parser or
// checker. Most look like `checker.Checker.check_number numbers like
// "01" can not start with a zero in ... = 2\nc = 01...`: no line, but an
// excerpt, the text 10 bytes either side of the token's position (its
// scanner's excerpt(pos, 10)), newlines written \n. Found once in the text,
// it gives the line (M14 step 2: the line was read from a position in
// brackets, which only an escape's error has, and that's inside its string,
// so such an error was put on line 1). The reason is the message without
// the excerpt or that position.
fn syntax_error(message string, text string) (int, string) {
	mut reason := message.all_after(' ').all_before('\n')
	mut line := 0
	close := reason.last_index('...') or { -1 }
	open := if close > 0 { reason[..close].last_index('...') or { -1 } } else { -1 }
	if open >= 0 {
		excerpt := reason[open + 3..close].replace(r'\n', '\n')
		if at := text.index(excerpt) {
			if excerpt.len > 0 && (text.index_after(excerpt, at + 1) or { -1 }) < 0 {
				// V's pos is one past the token's first byte (step 0).
				pos := if at > 0 || at + excerpt.len >= text.len {
					at + 10
				} else {
					excerpt.len - 10
				}
				first := if pos - 1 > 0 { pos - 1 } else { 0 }
				line = text[..if first < text.len { first } else { text.len }].count('\n') + 1
			}
		}
		mut cut := reason[..open]
		for tail in [' in this (excerpt): "', ' in this text "', ' in '] {
			if cut.ends_with(tail) {
				cut = cut[..cut.len - tail.len]
				break
			}
		}
		reason = cut
	}
	// An escape's (line,col) is inside its string: not the file's.
	if p := reason.last_index(' (') {
		if reason.ends_with(')') && reason[p + 2..reason.len - 1].split(',').all(it.int() > 0
			|| it == '0') {
			reason = reason[..p]
		}
	}
	return line, reason.trim_space()
}

// database is the component data for a file: the caller's, or the data root's
// (components.data_root()), with the file's own data directories after its
// compounds.
fn database(params LoadParams, data []string) !components.Database {
	mut root := components.data_root()
	if db := params.db {
		if data.len == 0 {
			return db
		}
		root = db.root
	}
	mut extra := []string{}
	for d in data {
		extra << if os.is_abs_path(d) { d } else { os.join_path(params.dir, d) }
	}
	return components.open(root, extra)!
}

// Modelled is a file's fluid and how it was built: its report (M6's D13),
// a γ–φ fluid's setup, whose pairs a fit may vary (D16), and its transport,
// without the file's pairs (M5b's D16).
struct Modelled {
	fluid     thermo.Fluid
	report    ModelReport
	gamma_phi ?components.GammaPhiSetup
	transport transport.Model
}

// The equations of state a file names.
const equations = {
	'PR':  thermo.CubicKind.pr
	'SRK': .srk
	'RK':  .rk
	'vdW': .vdw
}

// The activity models a file names (M6's D12).
const liquid_models = {
	'Wilson':          components.LiquidModel.wilson
	'NRTL':            .nrtl
	'UNIQUAC':         .uniquac
	'UNIFAC':          .unifac
	'UNIFAC-LLE':      .unifac_lle
	'UNIFAC-Dortmund': .unifac_dortmund
}

// read_model builds the fluid from [model]: an equation of state, or in
// format 4 a γ–φ fluid, whose liquid is an activity model (D12).
fn read_model(mut s Section, db components.Database, names []string, names_line int, format int) !Modelled {
	s.cuts_allowed(db, names)!
	if s.has('mixing') {
		return read_ge_cubic(mut s, db, names, names_line, format)
	}
	if s.has('equation') && format >= 8 {
		eq := s.text('equation')!
		if eq in eos_models {
			return read_eos_model(mut s, db, names, names_line, format, eq)
		}
		if eq in equations && s.has('liquid') {
			return s.fail('liquid', 'a cubic with a liquid needs its mixing rule, mixing = "HV", "MHV1", "MHV2" or "WS"; a γ–φ fluid has no equation',
				[])
		}
	}
	if s.has('liquid') {
		if format < 4 {
			return s.fail('liquid', 'an activity model needs format 4 (M6), and this file is format ${format}',
				[])
		}
		return read_gamma_phi(mut s, db, names, names_line)
	}
	if format >= 4 && !s.has('equation') {
		return s.fail('', 'a model needs equation, for an equation of state, or liquid, for an activity model',
			[])
	}
	for key in ['vapour', 'poynting', 'henry', 'missing', 'pairs'] {
		if s.has(key) && format >= 4 {
			return s.fail(key, "${key} is a γ–φ fluid's, with an activity model as its liquid", [])
		}
	}
	equation := s.text('equation')!
	if equation in waters {
		return read_water(mut s, db, names, names_line, format, equation)
	}
	if equation in eos_models {
		return read_eos_model(mut s, db, names, names_line, format, equation)
	}
	for key in ['rule', 'eos_pairs'] {
		if s.has(key) {
			return s.fail(key, if key == 'rule' {
				"rule is CPA's combining rule for cross association"
			} else {
				"eos_pairs are format 8's models' (LKP, CPA, PC-SAFT) and Wong–Sandler's"
			}, [])
		}
	}
	kind := equations[equation] or {
		mut known := equations.keys()
		known << waters.keys()
		if format >= 8 {
			known << eos_models
		}
		return s.fail('equation', 'no equation ${equation}', quantity.closest(equation, known))
	}
	mut opts := components.FluidOptions{
		kij:   if s.has('kij') { s.boolean('kij')! } else { true }
		alpha: read_alpha(mut s)!
	}
	mut pairs := []components.Kij{}
	if s.has('kij_overrides') {
		for mut t in s.tables('kij_overrides')! {
			a := t.species('a')!
			b := t.species('b')!
			k := t.number('k')!
			t.finish()!
			for p in s.pairs_of(t, a, b, names)! {
				pairs << components.Kij{
					cas1: (db.find(p[0]) or { return t.fail('a', err.msg(), []) }).ids.cas
					cas2: (db.find(p[1]) or { return t.fail('b', err.msg(), []) }).ids.cas
					k:    k
				}
			}
		}
	}
	s.finish()!
	setup := db.setup(kind, names,
		kij:       opts.kij
		alpha:     opts.alpha
		overrides: pairs
	) or {
		mut hint := []string{}
		if err is components.LookupError {
			hint = err.suggestions.clone()
			return file_error(names_line, 'components.names', 'no compound ${err.query}', hint)
		}
		return s.fail('equation', err.msg(), [])
	}
	return Modelled{
		fluid:     setup.fluid
		report:    cubic_report(equation, setup, names)
		transport: setup.transport() or { return s.fail('equation', err.msg(), []) }
	}
}

// Water's own formulations, the file's format each needs, and the
// milestone that brought it: IAPWS-95 (M5a's D12) and IF97 (M5b's D15).
struct Water {
	format    int
	milestone string
	note      string
}

const waters = {
	'IAPWS-95': Water{4, 'M5a', "IAPWS R6-95(2018), with its own gas constant; H and S on reflux's reference"}
	'IF97':     Water{5, 'M5b', "IAPWS R7-97(2012) with SR3-03 and SR5-05, with its own gas constant; H and S on reflux's reference"}
}

// read_water builds water's fluid by one of its own formulations (waters):
// for water alone, with none of a cubic's keys.
fn read_water(mut s Section, db components.Database, names []string, names_line int, format int, equation string) !Modelled {
	w := waters[equation] or { return s.fail('equation', 'no equation ${equation}', []) }
	if format < w.format {
		return s.fail('equation', '${equation} needs format ${w.format} (${w.milestone}), and this file is format ${format}',
			[])
	}
	for key in ['alpha', 'kij', 'kij_overrides'] {
		if s.has(key) {
			return s.fail(key, "${key} is a cubic's, and ${equation} has none", [])
		}
	}
	s.finish()!
	if names.len != 1 {
		return file_error(names_line, 'components.names', "${equation} is water's alone; water with other compounds needs a mixture model, which reflux doesn't have yet",
			[])
	}
	setup := water_setup(db, equation, names[0]) or {
		if err is components.LookupError {
			return file_error(names_line, 'components.names', 'no compound ${err.query}', err.suggestions)
		}
		return file_error(names_line, 'components.names', err.msg(), [])
	}
	return Modelled{
		fluid:     setup.fluid
		report:    ModelReport{
			equation: equation
			notes:    [w.note]
		}
		transport: setup.transport() or { return s.fail('equation', err.msg(), []) }
	}
}

// water_setup is water's fluid by IF97 or IAPWS-95.
fn water_setup(db components.Database, equation string, name string) !components.Setup {
	return if equation == 'IF97' { db.if97(name)! } else { db.iapws95(name)! }
}

// GivenPair is a liquid pair's Grunberg–Nissan G as the file gives it
// (M5b's D15): for the transport, and its names and text for the report.
struct GivenPair {
	a    string
	b    string
	text string
	pair transport.Pair
}

// PairG is a pair's G as an expression in T, dimensionless.
struct PairG {
	p activity.Param
}

fn (g PairG) value(t f64) !f64 {
	return g.p.e.value(&g.p.defs, [t], []string{})
}

// read_transport reads format 5's [transport] (D15): pairs, each liquid
// pair's Grunberg–Nissan G as an expression in T.
fn read_transport(mut s Section, names []string) ![]GivenPair {
	mut out := []GivenPair{}
	if s.has('pairs') {
		for mut t in s.tables('pairs')! {
			a := t.species('a')!
			b := t.species('b')!
			for k, name in [a, b] {
				if name !in names {
					return t.fail(['a', 'b'][k], '${name} is not one of the components',
						quantity.closest(name, names))
				}
			}
			if a == b {
				return t.fail('b', 'a pair is of two components, and this one is ${a} twice', [])
			}
			for o in out {
				if (o.a == a && o.b == b) || (o.a == b && o.b == a) {
					return t.fail('b', '${a} and ${b} are a pair already', [])
				}
			}
			text := t.text('G')!
			g := activity.plain(text, 'G') or { return t.fail('G', err.msg(), []) }
			t.finish()!
			out << GivenPair{
				a:    a
				b:    b
				text: text
				pair: transport.Pair{
					i:      names.index(a)
					j:      names.index(b)
					g:      PairG{g}
					source: 'the file'
				}
			}
		}
	}
	s.finish()!
	return out
}

// transport_report says how the phases' transport is had (D16): each
// method, and every liquid pair's G with its source, the file's or "none
// listed: 0", for a mixture of more than one compound.
fn transport_report(m transport.Model, names []string, given []GivenPair) TransportReport {
	mut pairs := []PairReport{}
	if m is transport.Mixture {
		for i in 0 .. names.len {
			for j in i + 1 .. names.len {
				mut pair := PairReport{
					a:          names[i]
					b:          names[j]
					parameters: [ParameterReport{'G', '0'}]
					source:     'none listed: 0'
				}
				for g in given {
					if (g.pair.i == i && g.pair.j == j) || (g.pair.i == j && g.pair.j == i) {
						pair = PairReport{
							a:          g.a
							b:          g.b
							parameters: [ParameterReport{'G', g.text}]
							source:     g.pair.source
						}
					}
				}
				pairs << pair
			}
		}
	}
	return TransportReport{
		methods: m.methods().map(MethodReport{
			property: it.property
			phase:    it.phase
			method:   it.method
		})
		pairs:   pairs
	}
}

// cubic_report says how an equation of state's fluid was built: each pair's
// kᵢⱼ with its source, and each α not the equation's own.
fn cubic_report(equation string, setup components.Setup, names []string) ModelReport {
	mut pairs := []PairReport{}
	for p in setup.kij.pairs {
		pairs << PairReport{
			a:          names[p.i]
			b:          names[p.j]
			parameters: [ParameterReport{'kij', p.k.str()}]
			source:     match p.source {
				.file {
					if used := p.used {
						'${setup.kij.bank} line ${used.line}: ${used.comment}'
					} else {
						setup.kij.bank
					}
				}
				.override {
					'the file'
				}
				.missing {
					'none listed: 0'
				}
			}
		}
	}
	mut notes := []string{}
	for i, how in setup.alphas {
		if how != "the equation's own" {
			notes << '${names[i]}: α ${how}'
		}
	}
	return ModelReport{
		equation: equation
		pairs:    pairs
		notes:    notes
	}
}

// read_gamma_phi builds a γ–φ fluid from format 4's [model] (D12): liquid,
// the activity model; vapour, "ideal gas" or an equation; poynting; henry,
// solutes beyond those above their Tc; missing, "refuse" or "ideal"; and
// [[model.pairs]], a binary model's pairs in place of the bank's.
fn read_gamma_phi(mut s Section, db components.Database, names []string, names_line int) !Modelled {
	if s.has('equation') {
		return s.fail('equation', 'a γ–φ fluid has its liquid by liquid and its vapour by vapour, not equation',
			[])
	}
	for key in ['alpha', 'kij_overrides'] {
		if s.has(key) {
			return s.fail(key, "${key} is an equation of state's: a γ–φ fluid's vapour takes its equation's own α and the bank's kᵢⱼ",
				[])
		}
	}
	liquid_name := s.text('liquid')!
	liquid := liquid_models[liquid_name] or {
		return s.fail('liquid', 'no activity model ${liquid_name}', quantity.closest(liquid_name,
			liquid_models.keys()))
	}
	mut vapour := ?thermo.CubicKind(none)
	mut vapour_name := 'ideal gas'
	if s.has('vapour') {
		vapour_name = s.text('vapour')!
		if vapour_name != 'ideal gas' {
			vapour = equations[vapour_name] or {
				mut all := ['ideal gas']
				all << equations.keys()
				return s.fail('vapour', 'no vapour ${vapour_name}', quantity.closest(vapour_name,
					all))
			}
		}
	}
	if s.has('kij') && vapour == none {
		return s.fail('kij', "kij is the vapour's equation's, and the vapour is the ideal gas", [])
	}
	kij := if s.has('kij') { s.boolean('kij')! } else { true }
	poynting := if s.has('poynting') { s.boolean('poynting')! } else { true }
	henry := if s.has('henry') { s.strings('henry')! } else { []string{} }
	for name in henry {
		if name !in names {
			return s.fail('henry', '${name} is not one of the components', quantity.closest(name,
				names))
		}
	}
	missing := if s.has('missing') { s.text('missing')! } else { 'refuse' }
	if missing !in ['refuse', 'ideal'] {
		return s.fail('missing', 'missing is "refuse" or "ideal", not ${missing}', quantity.closest(missing,
			['refuse', 'ideal']))
	}
	// The parameters of a binary model's pair, as a file names them (D12).
	keys := components.pair_parameters(liquid)
	overrides := read_liquid_pairs(mut s, db, names, keys)!
	s.finish()!
	setup := db.gamma_phi(names,
		liquid:   liquid
		vapour:   vapour
		kij:      kij
		poynting: poynting
		henry:    henry
		ideal:    missing == 'ideal'
		pairs:    overrides
	) or {
		if err is components.LookupError {
			return file_error(names_line, 'components.names', 'no compound ${err.query}', err.suggestions)
		}
		if err.msg().starts_with('a pair ') || err.msg().starts_with('the pair ') {
			return s.fail('pairs', err.msg(), [])
		}
		return s.fail('liquid', err.msg(), [])
	}
	return Modelled{
		fluid:     setup.fluid
		report:    gamma_phi_report(liquid_name, vapour_name, poynting, setup, names, keys)
		gamma_phi: setup
		transport: components.mixture(setup.records) or { return s.fail('liquid', err.msg(), []) }
	}
}

// gamma_phi_report says how a γ–φ fluid was built: its solutes, each pair's
// parameters with their source, its notes, and a warning for each pair given
// none (D13).
fn gamma_phi_report(liquid string, vapour string, poynting bool, setup components.GammaPhiSetup, names []string, keys []string) ModelReport {
	cas := setup.records.map(it.ids.cas)
	pr := liquid_pairs_report(liquid, setup.pairs, setup.model.solvents.map(names[it]), keys)
	return ModelReport{
		liquid:   liquid
		vapour:   vapour
		poynting: poynting
		solutes:  setup.solutes.map(names[cas.index(it)])
		pairs:    pr.pairs
		notes:    setup.notes
		warnings: pr.warnings
	}
}

// LiquidPairs are a binary activity model's pairs as the report gives them,
// and a warning for each pair given none (D13).
struct LiquidPairs {
	pairs    []PairReport
	warnings []string
}

// liquid_pairs_report reports each pair of a binary activity model with its
// source, names[i] naming the model's ith compound.
fn liquid_pairs_report(liquid string, uses []components.PairUse, names []string, keys []string) LiquidPairs {
	bank := match liquid {
		'NRTL' { 'nrtl.ipd' }
		'UNIQUAC' { 'uniquac.ipd' }
		else { 'wilson.ipd' }
	}
	mut pairs := []PairReport{}
	mut warnings := []string{}
	for u in uses {
		a := names[u.i]
		b := names[u.j]
		source := match u.source {
			.bank {
				if l := u.listing {
					'${bank} line ${l.line}: ${l.comment}'
				} else {
					bank
				}
			}
			.file {
				'the file'
			}
			.ideal {
				'none listed: an ideal pair'
			}
			.no_residual {
				'none listed: no residual interaction'
			}
		}
		if u.source in [.ideal, .no_residual] {
			warnings << '${a} with ${b}: ${bank} has no pair, so ${source.all_after(': ')} (missing = "ideal")'
		}
		mut parameters := []ParameterReport{}
		for k, key in keys {
			parameters << ParameterReport{key, u.texts[k] or { '' }}
		}
		pairs << PairReport{
			a:          a
			b:          b
			parameters: parameters
			source:     source
		}
	}
	return LiquidPairs{pairs, warnings}
}

fn read_alpha(mut s Section) !components.AlphaChoice {
	if !s.has('alpha') {
		return .equation
	}
	alpha := s.text('alpha')!
	return match alpha {
		'equation' {
			components.AlphaChoice.equation
		}
		'mathias_copeman' {
			.mathias_copeman
		}
		else {
			s.fail('alpha', 'no alpha ${alpha}', quantity.closest(alpha, ['equation', 'mathias_copeman']))
		}
	}
}

// read_solver reads a file of this format's [solver].
fn read_solver(mut s Section, format i64) !SolveParams {
	mut method := Method.wegstein
	if s.has('method') {
		name := s.text('method')!
		method = match name {
			'direct' {
				Method.direct
			}
			'wegstein' {
				.wegstein
			}
			'broyden' {
				.broyden
			}
			'newton' {
				.newton
			}
			else {
				return s.fail('method', 'no method ${name}', quantity.closest(name, [
					'direct',
					'wegstein',
					'broyden',
					'newton',
				]))
			}
		}
		if method == .newton && format < 10 {
			return s.fail('method', "Newton's method needs format 10 (M13), and this file is format ${format}",
				[])
		}
	}
	defaults := SolveParams{}
	tol := if s.has('tol') { s.number('tol')! } else { defaults.tol }
	if !(tol > 0.0) || !math.is_finite(tol) {
		return s.fail('tol', 'a tolerance of ${tol}', [])
	}
	passes := if s.has('max_iterations') { s.integer('max_iterations')! } else { 100 }
	if passes < 1 || passes > 1000000 {
		return s.fail('max_iterations', '${passes} iterations', [])
	}
	tears := if s.has('tears') { s.strings('tears')! } else { []string{} }
	s.finish()!
	return SolveParams{
		method:         method
		tol:            tol
		max_iterations: int(passes)
		tears:          tears
	}
}

// read_stream reads a feed or an estimate: its state (D2), and its flows.
// Kept is the caller's Flashes, if it keeps them.
struct Kept {
	on bool
mut:
	flashes &Flashes
}

// unkept keeps nothing: for a feed read again to vary it.
fn unkept() Kept {
	return Kept{
		flashes: unsafe { nil }
	}
}

// get is a kept flash, if the caller keeps them.
fn (k Kept) get(key string) ?Stream {
	if !k.on {
		return none
	}
	mut f := k.flashes
	return f.get(key)
}

// keep keeps a flash, if the caller keeps them, and is it.
fn (k Kept) keep(key string, s Stream) Stream {
	if k.on {
		mut f := k.flashes
		f.keep(key, s)
	}
	return s
}

// read_stream is a feed or an estimate in model's fluid ('' for the file's
// own), its flash kept in cache.
fn read_stream(mut s Section, fl thermo.Fluid, model string, cache Kept) !Stream {
	flows := read_flows(mut s, fl)!
	has_t, has_p := s.has('T'), s.has('P')
	has_h, has_b := s.has('H'), s.has('vapour_fraction')
	given := [has_t, has_p, has_h, has_b].filter(it).len
	if given != 2 || (has_t && has_h) || (!has_p && !has_t) {
		return s.fail('', 'a feed needs T and P, P and H, T and vapour_fraction, or P and vapour_fraction',
			[])
	}
	mut out := Stream{}
	if has_t && has_p {
		t, p := s.quantity('T', .temperature)!, s.quantity('P', .pressure)!
		s.finish()!
		key := flash_key(model, 'tp', flows, t, p)
		out = cache.get(key) or { cache.keep(key, feed_tp(fl, flows, t, p)!) }
	} else if has_p && has_h {
		p, h := s.quantity('P', .pressure)!, s.quantity('H', .molar_enthalpy)!
		s.finish()!
		key := flash_key(model, 'ph', flows, p, h)
		out = cache.get(key) or { cache.keep(key, feed_ph(fl, flows, p, h)!) }
	} else if has_t {
		t, b := s.quantity('T', .temperature)!, s.fraction('vapour_fraction')!
		s.finish()!
		key := flash_key(model, 'tvf', flows, t, b)
		out = cache.get(key) or { cache.keep(key, feed_tvf(fl, flows, t, b)!) }
	} else {
		p, b := s.quantity('P', .pressure)!, s.fraction('vapour_fraction')!
		s.finish()!
		key := flash_key(model, 'pvf', flows, p, b)
		out = cache.get(key) or { cache.keep(key, feed_pvf(fl, flows, p, b)!) }
	}
	why := out.unfinite()
	if why != '' {
		return s.fail('', why, [])
	}
	return out
}

// read_loop reads [loop.NAME] (M16's D5): the stream it's known by, what goes round, as a
// feed gives its flows, and a first guess at that stream's T and P, either or neither.
fn read_loop(mut s Section, name string, fl thermo.Fluid) !Loop {
	stream := s.text('stream')!
	s.mark('stream', .stream)
	flows := read_flows(mut s, fl)!
	check_round(flows) or { return s.fail('', err.msg(), []) }
	mut t, mut p := ?f64(none), ?f64(none)
	if s.has('T') {
		t = s.quantity('T', .temperature)!
	}
	if s.has('P') {
		p = s.quantity('P', .pressure)!
	}
	s.finish()!
	return Loop{
		name:   name
		stream: stream
		flows:  flows
		t:      t
		p:      p
		line:   s.line('')
	}
}

// read_flows is a stream's molar flows, by whichever basis it's given (D9).
fn read_flows(mut s Section, fl thermo.Fluid) ![]f64 {
	comps := fl.model.components()
	bases := ['mole_fractions', 'mass_fractions', 'molar_flows', 'mass_flows']
	basis := s.one_of(bases)!
	mut flows := []f64{len: comps.len}
	match basis {
		'molar_flows' {
			for i, x in s.by_component(basis, .molar_flow)! {
				flows[i] = x
			}
		}
		'mass_flows' {
			for i, x in s.by_component(basis, .mass_flow)! {
				flows[i] = x / comps[i].mw
			}
		}
		else {
			x := s.by_component(basis, .fraction)!
			sum := numeric.sum(x)
			if math.abs(sum - 1.0) > 1e-6 {
				return s.fail(basis, 'they sum to ${to_figures(sum, 12)}, not 1', [])
			}
			// Moles of each component per unit of the mixture.
			mut per := []f64{len: comps.len}
			mut mass := 0.0 // kg/mol of mixture
			mut moles := 0.0 // mol/kg of mixture
			for i, v in x {
				per[i] = v / sum
				mass += per[i] * comps[i].mw
				moles += per[i] / comps[i].mw
			}
			total := s.quantity_either('flow', .molar_flow, .mass_flow)!
			for i in 0 .. x.len {
				flows[i] = match true {
					basis == 'mole_fractions' && total.dim == .molar_flow {
						per[i] * total.value
					}
					basis == 'mole_fractions' {
						per[i] * total.value / mass
					}
					total.dim == .mass_flow {
						per[i] / comps[i].mw * total.value
					}
					else {
						per[i] / comps[i].mw / moles * total.value
					}
				}
			}
		}
	}
	return flows
}

// read_unit builds one unit and adds it to the flowsheet, on its model,
// and returns its type.
fn read_unit(mut s Section, name string, makers map[string]Maker, models []NamedModel, mut sheet Flowsheet) !string {
	made := make_unit(mut s, name, makers)!
	model := made.model
	mut fluid := ?thermo.Fluid(none)
	if model != '' {
		found := models.filter(it.name == model)
		if found.len == 0 {
			listed := if models.len > 0 {
				'its models are ${models.map(it.name).join(', ')}'
			} else {
				'it has no [model.NAME]'
			}
			return s.fail('model', 'no model ${model} in the file: ${listed}', quantity.closest(model,
				models.map(it.name)))
		}
		fluid = found[0].fluid
	}
	sheet.add_unit(made.unit, made.ports) or { return s.located(err) }
	last := sheet.units.len - 1
	sheet.units[last] = Placed{
		...sheet.units[last]
		model: model
		fluid: fluid
		lacks: made.lacks
	}
	return made.kind
}

// Made is a unit as its table gives it: its type, the stream on each port,
// its model's name, '' for [model]'s, and what it still lacks (lacks.v).
struct Made {
	unit  Unit
	kind  string
	ports map[string]string
	model string
	lacks []Lack
}

// make_unit builds a unit from its table by its type's maker. From format 9
// it may lack settings.
fn make_unit(mut s Section, name string, makers map[string]Maker) !Made {
	kind := s.text('type')!
	s.mark('type', .choice)
	maker := makers[kind] or {
		return s.fail('type', 'no unit type ${kind}', quantity.closest(kind, makers.keys()))
	}
	s.name = name
	model := if s.has('model') {
		if s.context.format < 6 {
			return s.fail('model', 'a unit of its own model needs format 6 (M7), and this file is format ${s.context.format}',
				[])
		}
		s.text('model')!
	} else {
		''
	}
	if own := s.context.transports[model] {
		s.context = Context{
			...s.context
			transport: own
		}
	}
	s.lacks = &Lacks{
		off: s.context.format < 9
	}
	u := maker(mut s) or { return s.located(err) }
	ports := s.ports(u)!
	s.finish()!
	return Made{u, kind, ports, model, s.lacks.list}
}

// starts_at is whether text has pat at i, compared in place: a V string
// slice is a copy, and check_text's text[i..].starts_with copied the rest of
// the file at every string, and at every character of a triple-quoted one
// (M14 step 2: 108 ms for check_text on a 1,050-unit file, 1.3 on 105).
fn starts_at(text string, i int, pat string) bool {
	if i < 0 || i + pat.len > text.len {
		return false
	}
	for k in 0 .. pat.len {
		if text[i + k] != pat[k] {
			return false
		}
	}
	return true
}
