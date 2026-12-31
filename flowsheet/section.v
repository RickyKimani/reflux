module flowsheet

import expr
import math
import quantity
import strconv
import toml.ast

// Section is one table of a flowsheet file as it's read. Reading a key marks
// it used, finish refuses any key left over, and every failure names its key
// and line. It's what a Maker reads a unit's specification from.
pub struct Section {
pub:
	path string // 'unit.cooler'
	text string // the whole file
pub mut:
	table      map[string]ast.Value
	name       string   // the unit's name, for a unit
	components []string // the file's, for what goes by component
	spreads    []Spread // and its curves' names, each for its cuts among those (petroleum.v)
	used       []string
	context    Context // the file's species and reactions, for a unit's maker
	// log is every number read, shared with the sections within this one,
	// for a key to be varied by (M8's D4).
	log &Readings = &Readings{}
	// reads is what each key was read as, shared likewise (M14 step 3).
	reads &Reads = &Reads{
		off: true
	}
	// probe runs a maker with no table, its readers answering stand-ins and
	// noting each key, for the keys a unit type reads (keys.v).
	probe Probe
	// lacks are the settings a unit's maker found missing, shared with the
	// sections within this one; off but in a unit's table from format 9
	// (lacks.v).
	lacks &Lacks = &Lacks{
		off: true
	}
}

// Readings are the numbers a maker read, each at its key and in SI: what a
// study or a spec may vary, and the value the maker made of it (M8's D4).
@[heap]
pub struct Readings {
pub mut:
	list []Reading
}

// Reading is one number a maker read: its key, as a study names it
// ('unit.cooler.outlet_T', 'feed.f.molar_flows.methane',
// 'unit.split.fractions[0]'), its value in SI and its dimension.
pub struct Reading {
pub:
	key   string
	value f64
	dim   quantity.Dim
	// named is the dimension it was read as, if it's one of M4's: a
	// temperature or a temperature difference, say.
	named ?quantity.Dimension
}

// record notes a number read at a key.
fn (s Section) record(key string, value f64, d quantity.Dim, named ?quantity.Dimension) {
	s.log.add(Reading{
		key:   key
		value: value
		dim:   d
		named: named
	})
}

// note records a number a maker read itself, at a key of this section, in
// SI: what a study may vary, as a column's spec's right side,
// `unit.col.specs[0]` (M7). The key's value must write back as the number
// (vary.v's written).
pub fn (s Section) note(key string, value f64, d quantity.Dim) {
	s.record(s.full(key), value, d, none)
}

fn (mut r Readings) add(x Reading) {
	r.list << x
}

// Sized is a quantity read as one of two dimensions.
pub struct Sized {
pub:
	value f64
	dim   quantity.Dimension
}

// has is whether a key is there. It doesn't count as reading it.
pub fn (s Section) has(key string) bool {
	if s.probe.on {
		full := s.full(key)
		s.reads.ask(full)
		return full in s.probe.present
	}
	if s.reads.asking {
		s.reads.ask(s.full(key))
	}
	return key in s.table
}

fn (s Section) full(key string) string {
	return if s.path == '' {
		key
	} else if key == '' {
		s.path
	} else {
		'${s.path}.${key}'
	}
}

// line_of is the line a value starts on, or 0 for an empty table or array.
fn line_of(v ast.Value) int {
	return match v {
		ast.Quoted, ast.Number, ast.Bool, ast.Date, ast.Time, ast.DateTime, ast.Null {
			v.pos.line_nr
		}
		[]ast.Value {
			if v.len > 0 { line_of(v[0]) } else { 0 }
		}
		map[string]ast.Value {
			mut line := 0
			for _, x in v {
				line = line_of(x)
				if line > 0 {
					break
				}
			}
			line
		}
	}
}

// header_line is the line of a table's header, if it has one of its own.
fn header_line(text string, path string) int {
	for i, l in text.split_into_lines() {
		t := l.trim_space()
		if t == '[${path}]' || t.starts_with('[${path}] ') {
			return i + 1
		}
	}
	return 0
}

// line is the line to report for a key, or for the table with ''.
fn (s Section) line(key string) int {
	if v := s.table[key] {
		line := line_of(v)
		if line > 0 {
			return line
		}
	}
	return s.line_of_root(s.path)
}

// line_of_root is the line of the table at a path. The file as a whole has
// none.
fn (s Section) line_of_root(path string) int {
	if path == '' {
		return 0
	}
	h := header_line(s.text, path)
	return if h > 0 { h } else { line_of(ast.Value(s.table)) }
}

// fail is a failure at a key, with any suggestions.
pub fn (s Section) fail(key string, reason string, suggestions []string) IError {
	return file_error(s.line(key), s.full(key), reason, suggestions)
}

// located gives an error this section's place, if it has none.
fn (s Section) located(err IError) IError {
	if err is FlowsheetError {
		if err.kind == .bad_file {
			return err
		}
		return FlowsheetError{
			kind:   err.kind
			unit:   err.unit
			reason: err.reason
			cause:  err.cause
			line:   s.line('')
			key:    s.path
		}
	}
	return s.fail('', err.msg(), [])
}

// require is a key's value, marked used.
fn (mut s Section) require(key string) !ast.Value {
	s.used << key
	if s.probe.on {
		s.mark(key, .text)
		return s.fail(key, 'probed', [])
	}
	return s.table[key] or { return s.fail('', '${key} is missing', []) }
}

// text is a string.
pub fn (mut s Section) text(key string) !string {
	if s.probe.on {
		s.mark(key, .text)
		// A component's name, which a key naming one needs, and no worse
		// than nothing for any other.
		return s.components[0] or { '' }
	}
	if s.blank(key) {
		s.mark(key, .text)
		return s.components[0] or { '' }
	}
	v := s.require(key)!
	s.mark(key, .text)
	if v is ast.Quoted {
		return v.text
	}
	return s.fail(key, 'it should be a string', [])
}

// boolean is true or false.
pub fn (mut s Section) boolean(key string) !bool {
	if s.probe.on {
		s.mark(key, .boolean)
		return false
	}
	if s.blank(key) {
		s.mark(key, .boolean)
		return false
	}
	v := s.require(key)!
	s.mark(key, .boolean)
	if v is ast.Bool {
		return v.text == 'true'
	}
	return s.fail(key, 'it should be true or false', [])
}

// number is a TOML number.
pub fn (mut s Section) number(key string) !f64 {
	if s.probe.on {
		s.mark(key, .number)
		return 1.0
	}
	if s.blank(key) {
		s.mark(key, .number)
		return 1.0
	}
	v := s.require(key)!
	s.mark(key, .number)
	if v is ast.Number {
		x := v.f64()
		s.record(s.full(key), x, quantity.Dim{}, none)
		return x
	}
	return s.fail(key, 'it should be a number', [])
}

// integer is a whole number.
pub fn (mut s Section) integer(key string) !i64 {
	if s.probe.on {
		s.mark(key, .number)
		// Three: a column of one stage has no room for its condenser and reboiler.
		return 3
	}
	if s.blank(key) {
		s.mark(key, .number)
		return 3
	}
	v := s.require(key)!
	s.mark(key, .number)
	if v is ast.Number {
		if v.f64() == f64(v.i64()) {
			return v.i64()
		}
	}
	return s.fail(key, 'it should be a whole number', [])
}

// quantity is a number with its unit (D10), in SI.
pub fn (mut s Section) quantity(key string, d quantity.Dimension) !f64 {
	if s.probe.on || s.blank(key) {
		s.mark_named(key, .quantity, d)
		return probe_value(d)
	}
	v := s.require(key)!
	s.mark_named(key, .quantity, d)
	x := s.quantity_of(key, v, d)!
	s.record(s.full(key), x, d.dim(), d)
	return x
}

fn (s Section) quantity_of(key string, v ast.Value, d quantity.Dimension) !f64 {
	if v is ast.Quoted {
		return quantity.parse(v.text, d) or {
			if err is quantity.QuantityError {
				return file_error(v.pos.line_nr, s.full(key), err.reason, err.suggestions)
			}
			return s.fail(key, err.msg(), [])
		}
	}
	return s.fail(key, 'it needs a unit, as a string, such as "${quantity.units(d)[0]}"', [])
}

// measure is a number with a unit of any dimension, read as an expression
// reads one (M9): a volume, a length or a density, which M4's named
// dimensions haven't. what is what it's for, as a message says it.
pub fn (mut s Section) measure(key string, d quantity.Dim, what string) !f64 {
	if s.probe.on || s.blank(key) {
		s.mark_dim(key, .expression, d)
		return 1.0
	}
	text := s.text(key)!
	s.mark_dim(key, .expression, d)
	defs := expr.Definitions{}
	mut v := 0.0
	if e := expr.parse(expr.Context{}, &defs, text) {
		e.must_be(d, what) or { return s.fail_expression(key, err) }
		v = e.eval(&defs, []f64{})
	} else {
		v = plain_quantity(text, d) or { return s.fail_expression(key, err) }
	}
	if !math.is_finite(v) {
		return s.fail(key, '${text} is ${v}', [])
	}
	s.record(s.full(key), v, d, none)
	return v
}

// plain_quantity is a number, a space and a unit, where the unit's name is a constant's
// too, so that an expression would ask which: 1 h is an hour to a time.
fn plain_quantity(text string, d quantity.Dim) ?f64 {
	parts := text.fields()
	if parts.len != 2 {
		return none
	}
	x := strconv.atof64(parts[0]) or { return none }
	u := quantity.unit(parts[1]) or { return none }
	if !u.dim.eq(d) || u.gauge || u.pre != 0.0 || u.post != 0.0 {
		return none
	}
	return x * u.scale
}

// any_quantity is a number of any dimension (M10b's python unit): a
// number, dimensionless, or a string with its unit as an expression reads
// one, "2.5 m^3" or "4 kJ/mol", or a temperature on an offset scale,
// "80 degC". It's recorded in SI with its dimension, so a study may vary it.
pub fn (mut s Section) any_quantity(key string) !f64 {
	if s.probe.on || s.blank(key) {
		s.mark(key, .expression)
		return 1.0
	}
	v := s.require(key)!
	s.mark(key, .expression)
	if v is ast.Number {
		x := v.f64()
		if !math.is_finite(x) {
			return s.fail(key, 'it is ${x}: a number should be finite', [])
		}
		s.record(s.full(key), x, quantity.Dim{}, none)
		return x
	}
	if v is ast.Quoted {
		defs := expr.Definitions{}
		e := expr.parse(expr.Context{}, &defs, v.text) or {
			// A temperature on an offset scale, which an expression reads
			// only as (T in degC).
			if t := quantity.parse(v.text, .temperature) {
				s.record(s.full(key), t, quantity.Dimension.temperature.dim(), .temperature)
				return t
			}
			return s.fail_expression(key, err)
		}
		x := e.eval(&defs, []f64{})
		if !math.is_finite(x) {
			return s.fail(key, '${v.text} is ${x}', [])
		}
		s.record(s.full(key), x, e.dim, none)
		return x
	}
	return s.fail(key, 'it should be a number, or a quantity with its unit as a string', [])
}

// expression reads an expression in a context, with its definitions (M9
// step 10): a number, or a string the expression language reads, such as
// "0.85 - 0.0018*(T in degC)", of dimension d. what is what it's for, as a
// message says it.
pub fn (mut s Section) expression(key string, ctx expr.Context, defs &expr.Definitions, d quantity.Dim, what string) !expr.Expr {
	if s.probe.on || s.blank(key) {
		s.mark_dim(key, .expression, d)
		return expr.parse(expr.Context{}, &expr.Definitions{}, '1')
	}
	v := s.require(key)!
	s.mark_dim(key, .expression, d)
	text := match v {
		ast.Quoted { v.text }
		ast.Number { v.text }
		else { return s.fail(key, 'it should be a number, or an expression in quotes', []) }
	}
	e := expr.parse(ctx, defs, text) or { return s.fail_expression(key, err) }
	e.must_be(d, what) or { return s.fail_expression(key, err) }
	// A constant may be varied as a number; an expression in T may not.
	if e.nodes.all(it.kind !in [expr.Kind.var, .member, .def]) {
		s.record(s.full(key), e.eval(defs, []f64{}), d, none)
	}
	return e
}

// fail_expression is an expression's failure at a key: its reason, without
// its place in the string, which the key's line gives a message, and its
// place as a number for the service's diagnostics (M14 step 2).
fn (s Section) fail_expression(key string, err IError) IError {
	if err is expr.ExprError {
		if err.definition == '' {
			return FlowsheetError{
				kind:   .bad_file
				reason: err.reason
				line:   s.line(key)
				key:    s.full(key)
				place:  expression_place(err)
			}
		}
	}
	return s.fail(key, reason_of(err), [])
}

// expression_place is where an expression's error is, as the rune from 1
// in its whole text, every line's counted with its newline.
fn expression_place(e expr.ExprError) int {
	mut place := 0
	for k, line in e.text.split('\n') {
		if k + 1 == e.line {
			return place + e.column
		}
		place += line.runes().len + 1
	}
	return 0
}

// reason_of is an expression's failure without its place in the string,
// which the key's line already gives.
fn reason_of(err IError) string {
	if err is expr.ExprError {
		return err.reason
	}
	return err.msg()
}

// quantity_either is a number with a unit of either dimension, such as a flow
// by moles or by mass.
pub fn (mut s Section) quantity_either(key string, a quantity.Dimension, b quantity.Dimension) !Sized {
	if s.probe.on || s.blank(key) {
		s.mark_named(key, .quantity, a)
		return Sized{probe_value(a), a}
	}
	v := s.require(key)!
	s.mark_named(key, .quantity, a)
	if x := s.quantity_of(key, v, a) {
		s.record(s.full(key), x, a.dim(), a)
		return Sized{x, a}
	}
	s.mark_named(key, .quantity, b)
	x := s.quantity_of(key, v, b)!
	s.record(s.full(key), x, b.dim(), b)
	return Sized{x, b}
}

// fraction is a plain number or a percentage.
pub fn (mut s Section) fraction(key string) !f64 {
	if s.probe.on || s.blank(key) {
		s.mark_named(key, .quantity, .fraction)
		return 0.5
	}
	v := s.require(key)!
	s.mark_named(key, .quantity, .fraction)
	x := s.fraction_of(key, v)!
	s.record(s.full(key), x, quantity.Dim{}, quantity.Dimension.fraction)
	return x
}

// share is a fraction of something, from none to all of it.
fn (mut s Section) share(key string) !f64 {
	x := s.fraction(key)!
	if !(x >= 0.0 && x <= 1.0) {
		return s.fail(key, "it's from 0 to 1, not ${x}", [])
	}
	return x
}

fn (s Section) fraction_of(key string, v ast.Value) !f64 {
	if v is ast.Number {
		return v.f64()
	}
	return s.quantity_of(key, v, .fraction)
}

// fractions is a list of fractions.
pub fn (mut s Section) fractions(key string) ![]f64 {
	if s.probe.on || s.blank(key) {
		s.mark_named(key, .quantity, .fraction)
		return [0.5, 0.5]
	}
	v := s.require(key)!
	s.mark_named(key, .quantity, .fraction)
	if v is []ast.Value {
		mut out := []f64{cap: v.len}
		for i, x in v {
			if s.blank_at('${key}[${i}]', x) {
				out << 1.0 / f64(v.len)
				continue
			}
			out << s.fraction_of(key, x)!
			s.record('${s.full(key)}[${i}]', out[i], quantity.Dim{}, quantity.Dimension.fraction)
		}
		return out
	}
	return s.fail(key, 'it should be a list of fractions', [])
}

// strings is a list of strings. A single string is a list of one.
pub fn (mut s Section) strings(key string) ![]string {
	if s.probe.on {
		s.mark(key, .list)
		return ['a', 'b']
	}
	if s.blank(key) {
		s.mark(key, .list)
		return []
	}
	v := s.require(key)!
	s.mark(key, .list)
	if v is ast.Quoted {
		return [v.text]
	}
	if v is []ast.Value {
		mut out := []string{cap: v.len}
		for x in v {
			if x is ast.Quoted {
				out << x.text
			} else {
				return s.fail(key, 'it should be a list of strings', [])
			}
		}
		return out
	}
	return s.fail(key, 'it should be a list of strings', [])
}

// one_of is which of these keys is given: exactly one must be (D3).
pub fn (mut s Section) one_of(keys []string) !string {
	if s.probe.on {
		s.reads.choose(keys.map(s.full(it)))
		return keys[s.probe.pick % keys.len]
	}
	given := keys.filter(s.has(it))
	if given.len == 0 {
		why := 'a specification is missing: give one of ${keys.join(', ')}'
		if s.lacks.off {
			return s.fail('', why, [])
		}
		// Noted here, with every key that would do, before the first's reader
		// finds it missing.
		s.lacks.add(Lack{
			key:    s.full(keys[0])
			reason: why
			one_of: keys
		})
		// What a misspelt one may have meant (finish).
		s.used << keys
		return keys[0]
	}
	if given.len > 1 {
		return s.fail(given[1], 'give only one of ${keys.join(', ')}, not ${given.join(' and ')}',
			[])
	}
	return given[0]
}

// child is a table within this one, as a section of its own.
pub fn (mut s Section) child(key string) !Section {
	if s.probe.on {
		s.used << key
		s.mark(key, .table)
		// One stand-in key, for a maker that reads each of a table's keys.
		return Section{
			path:       s.full(key)
			text:       s.text
			table:      {
				'x': ast.Value(ast.Null{})
			}
			log:        s.log
			reads:      s.reads
			probe:      s.probe
			components: s.components
			spreads:    s.spreads
			context:    s.context
		}
	}
	if s.blank(key) {
		s.mark(key, .table)
		return Section{
			path:  s.full(key)
			text:  s.text
			log:   s.log
			reads: s.reads
			lacks: s.lacks
		}
	}
	v := s.require(key)!
	s.mark(key, .table)
	if v is map[string]ast.Value {
		return Section{
			path:  s.full(key)
			text:  s.text
			table: v
			log:   s.log
			reads: s.reads
			lacks: s.lacks
		}
	}
	return s.fail(key, 'it should be a table', [])
}

// tables is a list of tables, as sections.
pub fn (mut s Section) tables(key string) ![]Section {
	if s.probe.on {
		s.used << key
		s.mark(key, .table)
		return [
			Section{
				path:       '${s.full(key)}[0]'
				text:       s.text
				log:        s.log
				reads:      s.reads
				probe:      s.probe
				components: s.components
				spreads:    s.spreads
				context:    s.context
			},
		]
	}
	if s.blank(key) {
		s.mark(key, .table)
		return []
	}
	v := s.require(key)!
	if v is []ast.Value {
		mut out := []Section{cap: v.len}
		for i, x in v {
			if x is map[string]ast.Value {
				out << Section{
					path:  '${s.full(key)}[${i}]'
					text:  s.text
					table: x
					log:   s.log
					reads: s.reads
					lacks: s.lacks
				}
			} else {
				return s.fail(key, 'it should be a list of tables', [])
			}
		}
		return out
	}
	return s.fail(key, 'it should be a list of tables', [])
}

// by_component reads a table with a value per component, in the components'
// order. A component left out is 0. Fractions may be plain numbers. A distillation
// curve's name is all of its cuts (petroleum.v).
pub fn (mut s Section) by_component(key string, d quantity.Dimension) ![]f64 {
	if s.probe.on || s.blank(key) {
		s.mark_named(key, .by_species, d)
		return []f64{len: s.components.len, init: probe_value(d)}
	}
	v := s.require(key)!
	s.mark_named(key, .by_species, d)
	if v is map[string]ast.Value {
		mut out := []f64{len: s.components.len}
		mut by := []string{len: s.components.len} // who gave each one
		for name, x in v {
			mut first, mut shares := s.components.index(name), [1.0]
			for spread in s.spreads {
				if spread.name == name {
					first, shares = spread.first, spread.shares(key)
				}
			}
			if first < 0 {
				mut known := s.components.clone()
				known << s.spreads.map(it.name)
				return file_error(line_of(x), s.full(key), '${name} is not one of the components',
					quantity.closest(name, known))
			}
			for k in 0 .. shares.len {
				if by[first + k] != '' {
					return file_error(line_of(x), s.full(key), "${s.components[first + k]} is one of a curve's cuts, and both it and the curve are here: ${by[first + k]} and ${name}", [])
				}
				by[first + k] = name
			}
			if s.blank_at('${key}.${name}', x) {
				for k in 0 .. shares.len {
					out[first + k] = probe_value(d)
				}
				continue
			}
			value := if d == .fraction {
				s.fraction_of(key, x)!
			} else {
				s.quantity_of(key, x, d)!
			}
			for k, share in shares {
				out[first + k] = value * share
			}
			s.record('${s.full(key)}.${name}', value, d.dim(), d)
		}
		return out
	}
	return s.fail(key, 'it should be a table with a value for each component', [])
}

// inlets are the streams a unit's `in` names, for a type with as many
// inlets as it lists; where `in` is left out of a unit that may be
// unfinished, n open ones.
fn (mut s Section) inlets(n int) ![]string {
	return s.side('in', n)!
}

// outlets are the streams its `out` names, likewise.
fn (mut s Section) outlets(n int) ![]string {
	return s.side('out', n)!
}

fn (mut s Section) side(key string, n int) ![]string {
	if !s.probe.on && !s.lacks.off && s.all_open(key) {
		s.mark(key, .list)
		return []string{len: n}
	}
	return s.strings(key)!
}

// all_open is whether a side's list of streams is left out, or left as "":
// every port of that side open, however many it has.
fn (s Section) all_open(key string) bool {
	return if v := s.table[key] { left_open(v) } else { true }
}

// ports maps a unit's ports to the streams its table names: `in` and `out`
// list them in port order, and a key named for a port gives that port's. A
// port given "", or left out, is open (file format 9: M14, the owner's notes
// and review of 2026-12-23).
fn (mut s Section) ports(u Unit) !map[string]string {
	mut out := map[string]string{}
	s.bind(mut out, 'in', u.inlet_ports())!
	s.bind(mut out, 'out', u.outlet_ports())!
	return out
}

// open_port refuses an open port in a file before format 9.
fn (s Section) open_port(key string, port string) ! {
	if s.context.format < 9 {
		return s.fail(key, 'port ${port} is open, which needs format 9 (M14): name its stream',
			[])
	}
}

fn (mut s Section) bind(mut out map[string]string, key string, ports []string) ! {
	if s.has(key) && !(ports.len > 1 && !s.lacks.off && s.all_open(key)) {
		streams := s.strings(key)!
		s.mark(key, .stream)
		if streams.len != ports.len {
			return s.fail(key, 'it needs ${ports.len} streams, for ${ports.join(', ')}, not ${streams.len}',
				[])
		}
		for i, port in ports {
			if streams[i] == '' {
				s.open_port(key, port)!
			}
			out[port] = streams[i]
		}
		return
	}
	// A side's list left "" is each of its ports open, unless its own key
	// gives it a stream.
	s.used << key
	for port in ports {
		if !s.has(port) && !s.lacks.off {
			// Open, and a key a misspelt one may be suggested (finish).
			s.used << port
			out[port] = ''
			continue
		}
		if !s.has(port) {
			// Name the port, not only the key, when they differ (M14 step 2: a
			// column's feed port left out said `in is missing`).
			why := if port == key {
				'${key} is missing'
			} else {
				'${port} is missing: give it a stream, or ${key} = [...] for ${ports.join(', ')}'
			}
			return s.fail('', why, [])
		}
		out[port] = s.stream(port)!
	}
}

// stream is the stream a key named for a port gives it, '' for one left
// open: never a stand-in, which would be a stream of some other's name.
fn (mut s Section) stream(port string) !string {
	if v := s.table[port] {
		if left_open(v) {
			s.used << port
			s.mark(port, .stream)
			s.open_port(port, port)!
			return ''
		}
	}
	name := s.text(port)!
	s.mark(port, .stream)
	return name
}

// finish refuses a key nothing read (D9). A misspelt key is suggested the keys
// that were read.
pub fn (s Section) finish() ! {
	if s.probe.on {
		return
	}
	for key, _ in s.table {
		if key !in s.used {
			return s.fail(key, 'no key ${key} here', quantity.closest(key, s.used))
		}
	}
}
