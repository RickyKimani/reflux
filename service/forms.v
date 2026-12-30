module service

import expr
import flowsheet
import json2
import math
import quantity
import sync

// What the forms for specs, studies and optimisations ask (M15 step 4, D11),
// from the code the solver itself uses. reflux/inputs is every number of the
// file a feed or unit reads, with why one can't be varied alone;
// reflux/variables what an expression over the flowsheet may name; and
// reflux/expression what an expression or an equation is, though it needn't
// be in the file yet: its dimension, its words, how it's typeset and what
// it's worth at the last solve, or why it doesn't read.

// Solved is a document's last solve: the flowsheet it solved and each of its
// variables' values there, for an expression's value. One that failed keeps
// no values.
@[heap]
struct Solved {
	version int
	failed  bool
	loaded  flowsheet.Loaded
	x       []f64
	why     []string
	// found is the value each specification found, in SI, by the input it varies.
	found map[string]f64
}

// Solves are the open documents' last solves, by URI: the worker keeps one
// when it's done, and the reader reads it.
@[heap]
struct Solves {
mut:
	mu   &sync.Mutex = sync.new_mutex()
	open map[string]bool
	last map[string]&Solved
}

// begin begins a document's: nothing solved yet.
fn (mut v Solves) begin(uri string) {
	v.mu.lock()
	v.open[uri] = true
	v.last.delete(uri)
	v.mu.unlock()
}

// forget ends a closed document's, a run's still to come too.
fn (mut v Solves) forget(uri string) {
	v.mu.lock()
	v.open.delete(uri)
	v.last.delete(uri)
	v.mu.unlock()
}

// keep keeps a document's last solve, if it's still open.
fn (mut v Solves) keep(uri string, s &Solved) {
	v.mu.lock()
	if uri in v.open {
		unsafe {
			v.last[uri] = s
		}
	}
	v.mu.unlock()
}

// get is a document's last solve, if it has had one.
fn (mut v Solves) get(uri string) ?&Solved {
	v.mu.lock()
	defer {
		v.mu.unlock()
	}
	return v.last[uri] or { return none }
}

// solve_state is a document's last solve in a word: none, failed, stale (its
// text has changed since) or solved.
fn (mut s Server) solve_state(uri string) string {
	last := s.solves.get(uri) or { return 'none' }
	if last.failed {
		return 'failed'
	}
	doc := s.docs[uri] or { return 'none' }
	return if doc.version == last.version { 'solved' } else { 'stale' }
}

// not_loaded is why a document that has never loaded has nothing to ask of.
fn not_loaded(st &State) string {
	first := st.checked.diagnostics[0] or {
		return 'the file has not loaded yet: its diagnostics say why'
	}
	return 'the file has not loaded yet: ${first.message}'
}

fn is_stale(st &State) bool {
	return if _ := st.checked.loaded { false } else { true }
}

// state_for is a request's document and its last check.
fn (mut s Server) state_for(params json2.Any) !(string, &State) {
	uri := s.uri_of(params)!
	st := s.state(uri) or { return rpc_error(invalid_params, '${uri} is not open') }
	return uri, st
}

// --- reflux/inputs ---

// inputs_request is reflux/inputs: the numbers the file gives each feed, each
// unit, each closed loop, and each petroleum cut and curve, in the order `Loaded.inputs` has them, which is
// Python's `inputs()`.
fn (mut s Server) inputs_request(params json2.Any) !string {
	uri, st := s.state_for(params)!
	l := st.loaded or {
		return '{"feeds":null,"units":null,"loops":null,"petroleum":null,"stale":true,"why":${str_json(not_loaded(st))}}'
	}
	mut found := map[string]f64{}
	if last := s.solves.get(uri) {
		found = last.found.clone()
	}
	mut feeds := []string{}
	mut units := []string{}
	mut loops := []string{}
	mut petroleum := []string{}
	mut types := map[string]string{}
	for k, p in l.sheet.units {
		types[p.unit.name] = l.types[k] or { '' }
	}
	// A unit's or a feed's own form asks for that one's alone: finding what
	// can't change alone remakes each, which adds up over a large flowsheet.
	of := if v := field(params, 'of') { v.str() } else { '' }
	all := if of == '' { l.inputs() } else { l.inputs_of(of) }
	mut from := 0
	for from < all.len {
		mut to := from
		for to < all.len && all[to].table == all[from].table && all[to].name == all[from].name {
			to++
		}
		these := all[from..to]
		items := these.map(s.input_json(l, it, these, found)).join(',')
		name := these[0].name
		if these[0].table == 'feed' {
			feeds << '{"name":${str_json(name)},"inputs":[${items}]}'
		} else if these[0].table == 'loop' {
			loops << '{"name":${str_json(name)},"inputs":[${items}]}'
		} else if these[0].of_petroleum() {
			petroleum << '{"name":${str_json(name)},"table":${str_json(these[0].table)},"inputs":[${items}]}'
		} else {
			units << '{"name":${str_json(name)},"type":${str_json(types[name])},"inputs":[${items}]}'
		}
		from = to
	}
	// A controller's set point is none of what a spec or a study may vary: a run
	// through time changes it.
	mut controllers := []string{}
	if of == '' {
		for c in l.controllers {
			i := c.input()
			controllers << '{"name":${str_json(c.name)},"inputs":[${s.item_json(l, i, '', '', 'null')}]}'
		}
	}
	return '{"feeds":[${feeds.join(',')}],"units":[${units.join(',')}],"loops":[${loops.join(',')}],"petroleum":[${petroleum.join(',')}],"controllers":[${controllers.join(',')}],"stale":${is_stale(st)}}'
}

// input_json is one input as reflux/inputs gives it: its value as the file
// writes it, in SI and as the session shows it, why it can't be varied, if it
// can't, and what the last solve found it to be, if a specification varies
// it. its is its feed's or unit's.
fn (s &Server) input_json(l flowsheet.Loaded, i flowsheet.Input, its []flowsheet.Input, found map[string]f64) string {
	why, by := fixed(l, i, its)
	met := if by != '' && i.key in found {
		shown_json(i, found[i.key], s.shown_in(i))
	} else {
		'null'
	}
	return s.item_json(l, i, why, by, met)
}

// item_json is an input with why it can't be varied, the spec that varies it, and
// what that found it to be; and of a run through time, why it can't be moved in one,
// and the controller that moves it.
fn (s &Server) item_json(l flowsheet.Loaded, i flowsheet.Input, why string, by string, met string) string {
	mut mover := ''
	for c in l.controllers {
		if c.moves.key == i.key {
			mover = c.name
		}
	}
	// An equation's number, a column's "reflux_ratio = 2", is its right side.
	text := if i.text.contains('=') { i.text.all_after('=').trim_space() } else { i.text }
	si := if i.dim.is_dimensionless() { '' } else { flowsheet.si_text(i.dim) }
	quantity_ := if n := i.named { quantity_key(n) } else { '' }
	return '{"key":${str_json(i.key)},"path":${str_json(i.path)},"text":${str_json(text)},"value":${json_number(i.value)},"unit":${str_json(si)},"quantity":${str_json(quantity_)},"shown":${shown_json(i, i.value, s.shown_in(i))},"why":${str_json(why)},"spec":${str_json(by)},"found":${met},"still":${str_json(l.still_in_a_run(i))},"controller":${str_json(mover)}}'
}

// shown_in is the unit the session shows an input in.
fn (s &Server) shown_in(i flowsheet.Input) string {
	if n := i.named {
		return display_unit(s.units, n)
	}
	return if i.dim.is_dimensionless() { '' } else { flowsheet.si_text(i.dim) }
}

// shown_json is a value an input may have, in SI, in the session's unit for it.
fn shown_json(i flowsheet.Input, si f64, unit string) string {
	x := if n := i.named { in_unit(si, n, unit) or { si } } else { si }
	return '{"value":${json_number(x)},"unit":${str_json(unit)}}'
}

// fixed is why an input can't be varied, '' if it can, and the spec that
// varies it, if that's why. What can't change alone is found as a study
// would find it, by its reader refusing a value a little either side: one of
// a feed's mole fractions, one of a splitter's fractions.
fn fixed(l flowsheet.Loaded, i flowsheet.Input, its []flowsheet.Input) (string, string) {
	for spec in l.specs {
		if spec.input.key == i.key {
			return 'spec ${spec.name} varies it, to meet its target', spec.name
		}
	}
	h := if i.value != 0.0 { 1e-3 * math.abs(i.value) } else { 1e-3 }
	mut reason := ''
	for v in [i.value + h, i.value - h] {
		l.takes(i, v) or {
			reason = if err is flowsheet.FlowsheetError { err.reason } else { err.msg() }
			continue
		}
		return '', ''
	}
	mark := if i.path.ends_with(']') { '[' } else { '.' }
	group := i.path.all_before_last(mark) + mark
	mut sum := 0.0
	mut n := 0
	for other in its {
		if other.path == i.path || other.path.starts_with(group) {
			sum += other.value
			n++
		}
	}
	if i.dim.is_dimensionless() && math.abs(sum - 1.0) <= 1e-6 {
		return if n > 1 {
			"they sum to 1, so one can't change alone"
		} else {
			"it's the whole of it, so it can't change"
		}, ''
	}
	return "it can't change alone: ${reason}", ''
}

// --- reflux/variables ---

// variables_request is reflux/variables: the streams and units an expression
// may name, and the components; or, with `of`, one's own variables, each
// with its value at the last solve.
fn (mut s Server) variables_request(params json2.Any) !string {
	uri, st := s.state_for(params)!
	l := st.loaded or {
		return '{"scopes":null,"stale":true,"why":${str_json(not_loaded(st))}}'
	}
	solve := s.solve_state(uri)
	ctx := l.variables.context
	if of := field(params, 'of') {
		name := of.str()
		mut single := []string{}
		for v in ctx.variables {
			if v.name.all_before_last('.') == name {
				single << s.variable_json(uri, l, spelt(v.name))
			}
		}
		mut families := []string{}
		for f in ctx.families {
			if f.name.all_before_last('.') != name {
				continue
			}
			members := f.members.map(s.variable_json(uri, l, '${spelt(f.name)}[${member_spelt(it)}]'))
			families << '{"name":${str_json(f.name.all_after_last('.'))},"members":[${members.join(',')}]}'
		}
		if single.len == 0 && families.len == 0 {
			return rpc_error(invalid_params, 'of: no stream or unit ${name} has a variable')
		}
		return '{"of":${str_json(name)},"variables":[${single.join(',')}],"families":[${families.join(',')}],"solve":"${solve}","stale":${is_stale(st)}}'
	}
	mut has := map[string]bool{}
	for v in ctx.variables {
		has[v.name.all_before_last('.')] = true
	}
	mut types := map[string]string{}
	for k, p in l.sheet.units {
		types[p.unit.name] = l.types[k] or { '' }
	}
	mut scopes := []string{}
	for scope in ctx.scopes {
		// A unit with no energy stream, a mixer, has nothing to name.
		if scope.name in has {
			scopes << '{"name":${str_json(scope.name)},"what":${str_json(scope.what)},"type":${str_json(types[scope.name])}}'
		}
	}
	return '{"scopes":[${scopes.join(',')}],"components":[${l.names.map(str_json(it)).join(',')}],"solve":"${solve}","stale":${is_stale(st)}}'
}

// spelt is a context's dotted name as an expression writes it: its scope
// quoted where it isn't a word.
fn spelt(name string) string {
	return expression_name(name.all_before_last('.'), `"`) + '.' + name.all_after_last('.')
}

// member_spelt is a family's member as an expression writes it.
fn member_spelt(name string) string {
	word := name != '' && name.bytes().all(it.is_letter() || it.is_digit() || it == `_`)
	return if word { name } else { "'${name}'" }
}

// variable_json is one variable, by the text that names it.
fn (mut s Server) variable_json(uri string, l flowsheet.Loaded, text string) string {
	e := l.expression(text) or {
		return '{"name":${str_json(text)},"why":${str_json(err.msg())}}'
	}
	name, component := variable_of(e, l)
	return '{"name":${str_json(name)},"component":${str_json(component)},"text":${str_json(e.plain())},"words":${str_json(words_of(e, l))},"quantity":${str_json(quantity_of(e))},${s.worth(uri, e, text)}}'
}

// --- reflux/expression ---

// expression_request is reflux/expression: an expression, or with `equation`
// an equation or a constraint, over the document's flowsheet.
fn (mut s Server) expression_request(params json2.Any) !string {
	uri, st := s.state_for(params)!
	text := need_string(params, '', 'text')!
	l := st.loaded or {
		return '{"reads":false,"why":${str_json(not_loaded(st))},"column":0,"suggestions":[]}'
	}
	equation := if v := field(params, 'equation') { v is bool && v as bool } else { false }
	if text.trim_space() == '' {
		return '{"reads":false,"why":"nothing is typed yet","column":0,"suggestions":[]}'
	}
	if !equation {
		e := l.expression(text) or { return unread(err) }
		return '{"reads":true,${s.expression_json(uri, l, e, text)},"solve":"${s.solve_state(uri)}"}'
	}
	q := expr.equation(l.variables.context, &expr.Definitions{}, text) or { return unread(err) }
	left, right := equation_sides(q)
	sign := match q.relation {
		.eq { '=' }
		.le { '<=' }
		.ge { '>=' }
	}
	target := if t := target_of(q, left) {
		'{"text":${str_json(t.text)},"number":${str_json(t.number)},"unit":${str_json(t.unit)}}'
	} else {
		'null'
	}
	return '{"reads":true,"relation":"${sign}","left":{${s.expression_json(uri, l, q.lhs, left)}},"right":{${s.expression_json(uri, l, q.rhs, right)}},"target":${target},"latex":${str_json(q.latex())},"met":${s.met(uri, text)},"solve":"${s.solve_state(uri)}"}'
}

// unread is the answer to a text that doesn't read, and where it went wrong.
fn unread(err IError) string {
	if err is expr.ExprError {
		return '{"reads":false,"why":${str_json(err.reason)},"column":${err.column},"suggestions":[${err.suggestions.map(str_json(it)).join(',')}]}'
	}
	return '{"reads":false,"why":${str_json(err.msg())},"column":0,"suggestions":[]}'
}

// expression_json is what an expression is: its text as given, whether it's
// one variable alone, its words, LaTeX and dimension, the units a number
// compared with it may take, the streams and units it reads, and its worth.
fn (mut s Server) expression_json(uri string, l flowsheet.Loaded, e expr.Expr, text string) string {
	streams, units := reads_of(e, l)
	name, _ := variable_of(e, l)
	return '"text":${str_json(text)},"variable":${name != ''},"words":${str_json(words_of(e, l))},"latex":${str_json(e.latex())},"quantity":${str_json(quantity_of(e))},"units":[${s.target_units(e).map(str_json(it)).join(',')}],"names":{"streams":[${streams.map(str_json(it)).join(',')}],"units":[${units.map(str_json(it)).join(',')}]},${s.worth(uri, e, text)}'
}

// worth is an expression's value at the document's last solve: in SI, and as
// the session shows it; or null and why it has none.
fn (mut s Server) worth(uri string, e expr.Expr, text string) string {
	si := if e.dim.is_dimensionless() { '' } else { flowsheet.si_text(e.dim) }
	c := expression_column('', e)
	unit := column_unit(c, s.units)
	mut why := ''
	mut x := math.nan()
	if last := s.solves.get(uri) {
		if last.failed {
			why = 'the last solve failed'
		} else {
			// Read again where it was solved: the text may have changed since,
			// and its variables with it.
			if there := last.loaded.expression(text) {
				if v := there.value(&expr.Definitions{}, last.x, last.why) {
					x = v
				} else {
					why = if err is expr.ExprError { err.reason } else { err.msg() }
				}
			} else {
				why = "the last solve didn't have it"
			}
		}
	} else {
		why = 'nothing is solved yet'
	}
	return '"value":${json_number(x)},"unit":${str_json(si)},"shown":{"value":${json_number(converted(x, c, s.units))},"unit":${str_json(unit)}},"why":${str_json(why)}'
}

// met is whether an equation or a constraint holds at the last solve, to six
// figures of its larger side, or null.
fn (mut s Server) met(uri string, text string) string {
	last := s.solves.get(uri) or { return 'null' }
	if last.failed {
		return 'null'
	}
	defs := expr.Definitions{}
	q := expr.equation(last.loaded.variables.context, &defs, text) or { return 'null' }
	a := q.lhs.value(&defs, last.x, last.why) or { return 'null' }
	b := q.rhs.value(&defs, last.x, last.why) or { return 'null' }
	slack := 1e-6 * math.max(math.abs(a), math.abs(b))
	return match q.relation {
		.eq { math.abs(a - b) <= slack }
		.le { a <= b + slack }
		.ge { a >= b - slack }
	}.str()
}

// expression_column is a table's column for an expression's values. Only a
// stream's own T or P is absolute: a difference or a mean of them isn't a
// temperature a set's °C could show, so it stays in SI's unit.
fn expression_column(name string, e expr.Expr) Column {
	if e.dim.is_dimensionless() {
		return Column{
			name: name
		}
	}
	si := flowsheet.si_text(e.dim)
	c := col(name, si)
	if d := c.dim {
		if d == .temperature && e.nodes[e.root].kind != .var {
			return Column{
				name: name
				si:   si
			}
		}
		if d == .pressure && e.nodes[e.root].kind != .var {
			return Column{
				name: name
				dim:  quantity.Dimension.pressure_difference
				si:   si
			}
		}
	}
	return c
}

// quantity_of is what an expression measures, by a unit set's key for it: ''
// for what no set names, and for a pure number, whose set's % it isn't
// shown in.
fn quantity_of(e expr.Expr) string {
	if e.dim.is_dimensionless() {
		return ''
	}
	return if d := expression_column('', e).dim { quantity_key(d) } else { '' }
}

// target_units are the units a number compared with an expression may be
// typed in, the session's first. Only a stream's own temperature or pressure
// is one to `quantity`, so nothing else is offered a unit with an offset.
fn (s &Server) target_units(e expr.Expr) []string {
	if e.dim.is_dimensionless() {
		return ['', '%']
	}
	c := expression_column('', e)
	d := c.dim or { return [c.si] }
	mut out := [column_unit(c, s.units)]
	for u in quantity.units(d) {
		if u !in out && u.is_ascii() {
			out << u
		}
	}
	return out
}

// Target is an equation as a form shows it: an expression, and the number it
// is to be, or to stay above or below, with its unit.
struct Target {
	text   string
	number string
	unit   string
}

// target_of is an equation as a form's fields, where its right side is a
// number: "product.T = 300 K", or "(product.T in degC) = 25", which is how
// an equation takes a unit with an offset. None where its right side is an
// expression, which a form shows as text.
fn target_of(q expr.Equation, left string) ?Target {
	mut n := q.rhs.nodes[q.rhs.root] or { return none }
	mut sign := ''
	if n.kind == .neg {
		sign = '-'
		n = q.rhs.nodes[n.a] or { return none }
	}
	if n.kind != .num {
		return none
	}
	number := sign + n.text
	r := q.lhs.nodes[q.lhs.root] or { return none }
	if r.kind == .reading {
		inner := q.lhs.nodes[r.a] or { return none }
		if inner.kind == .var {
			if u := quantity.unit(r.unit) {
				if u.pre != 0.0 || u.post != 0.0 {
					return Target{spelt(inner.text), number, r.unit}
				}
			}
		}
	}
	return Target{left, number, n.unit}
}

// equation_sides are an equation's two sides as they're typed.
fn equation_sides(q expr.Equation) (string, string) {
	runes := q.text.runes()
	mut at := 0
	mut line := 1
	for at < runes.len && line < q.line {
		if runes[at] == `\n` {
			line++
		}
		at++
	}
	at += q.column - 1
	width := if at < runes.len && runes[at] in [`<`, `>`] { 2 } else { 1 }
	return runes[..at].string().trim_space(), runes[at + width..].string().trim_space()
}

// variable_of is the variable an expression is, where it's one alone: its
// name without its stream or unit, and its component if it has one.
fn variable_of(e expr.Expr, l flowsheet.Loaded) (string, string) {
	n := e.nodes[e.root]
	if n.kind == .var {
		return n.text.all_after_last('.'), ''
	}
	if n.kind == .member {
		family := e.families[n.a] or { return '', '' }
		return family.all_after_last('.'), l.names[n.b] or { '' }
	}
	return '', ''
}

// words_of is an expression in words, where it's one variable alone or one
// read on a unit's scale: "the mole fraction of methane in product". '' for
// anything else, which is shown typeset.
fn words_of(e expr.Expr, l flowsheet.Loaded) string {
	n := e.nodes[e.root]
	if n.kind == .reading {
		inner := e.nodes[n.a]
		if inner.kind == .var {
			return '${variable_words(inner.text, '')}, in ${n.unit}'
		}
		return ''
	}
	name, component := variable_of(e, l)
	if name == '' {
		return ''
	}
	if n.kind == .member {
		return variable_words(e.families[n.a], component)
	}
	return variable_words(n.text, '')
}

// variable_words is one variable in words, by its dotted name.
fn variable_words(dotted string, component string) string {
	of := dotted.all_before_last('.')
	name := dotted.all_after_last('.')
	return match name {
		'T' { 'the temperature of ${of}' }
		'P' { 'the pressure of ${of}' }
		'F' { 'the molar flow of ${of}' }
		'h' { 'the molar enthalpy of ${of}' }
		'vf' { 'the vapour fraction of ${of}' }
		'level' { 'the level in ${of}' }
		'amount' { 'the amount held in ${of}' }
		'n' { 'the molar flow of ${component} in ${of}' }
		'y' { 'the mole fraction of ${component} in ${of}' }
		'duty' { 'the heat added in ${of}' }
		'work' { 'the work put into ${of}' }
		'condenser' { "the heat added in ${of}'s condenser" }
		'reboiler' { "the heat added in ${of}'s reboiler" }
		else { '${name} of ${of}, heat or work put into it' }
	}
}

// reads_of are the streams and the units whose variables an expression
// reads, each once, in the order it reads them.
fn reads_of(e expr.Expr, l flowsheet.Loaded) ([]string, []string) {
	mut streams := []string{}
	mut units := []string{}
	known := l.sheet.stream_names()
	for n in e.nodes {
		dotted := match n.kind {
			.var { n.text }
			.member { e.families[n.a] or { continue } }
			else { continue }
		}
		of := dotted.all_before_last('.')
		// A stream's own names first: a unit's are its energy streams.
		if dotted.all_after_last('.') in ['T', 'P', 'F', 'h', 'vf', 'n', 'y'] && of in known {
			if of !in streams {
				streams << of
			}
		} else if of !in units {
			units << of
		}
	}
	return streams, units
}
