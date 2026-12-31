module flowsheet

import quantity
import toml.ast

// Input is a number the file gives a feed or a unit, by its key (M8's D4),
// which a spec, a study or an optimiser may vary: 'feed.syngas.T',
// 'unit.cooler.outlet_T', 'unit.reactor.volume',
// 'feed.syngas.molar_flows.methane', 'unit.split.fractions[0]'; or what goes
// round a closed loop (M16), 'loop.refrigerant.flow'; or what a petroleum cut or a
// curve is made from, 'cut.gas oil.boiling_point', which the whole flowsheet moves
// with. Its value and dimension are as the feed's, unit's, loop's or cut's maker read
// them.
pub struct Input {
pub:
	key   string
	table string // 'feed', 'unit', 'loop', 'cut' or 'assay'
	name  string // the feed's, unit's, loop's, cut's or curve's
	index int    // into the flowsheet's feeds, units or loops, or the file's cuts or curves
	path  string // the key within its table: 'outlet_T', 'fractions[0]'
	dim   quantity.Dim
	value f64    // the file's, in SI
	text  string // the file's, as written
	line  int
	// named is the dimension its maker read it as, if it's one of M4's.
	named ?quantity.Dimension
}

// input is the number at a key, which must be one the file gives and its
// feed's or unit's maker reads as a number (D4). Anything else is refused
// at its line, with the keys like it that can be varied.
pub fn (l Loaded) input(key string) !Input {
	table := key.all_before('.')
	if table !in ['feed', 'unit', 'loop', 'cut', 'assay'] || !key.contains('.') {
		return file_error(0, key, 'a key to vary starts with feed., unit., loop., cut. or assay., as unit.cooler.outlet_T',
			[])
	}
	rest := key.all_after('.')
	names := match table {
		'feed' { l.sheet.feeds.map(it.name) }
		'loop' { l.sheet.loops.map(it.name) }
		'cut' { l.petroleum.cuts.map(it.name) }
		'assay' { l.petroleum.assays.map(it.name) }
		else { l.sheet.units.map(it.unit.name) }
	}
	mut name := ''
	for n in names {
		if rest.starts_with(n + '.') && n.len > name.len {
			name = n
		}
	}
	if name == '' {
		return file_error(0, key, 'no ${table} ${rest.all_before('.')}', quantity.closest(rest.all_before('.'),
			names).map('${table}.${it}.${rest.all_after('.')}'))
	}
	path := rest[name.len + 1..]
	index := names.index(name)
	tree := l.table_of(table, name)
	readings := l.readings(table, name, tree)!
	for r in readings {
		if r.key == key {
			v := value_at(tree, steps(path)) or { ast.Value(ast.Null{}) }
			return Input{
				key:   key
				table: table
				name:  name
				index: index
				path:  path
				dim:   r.dim
				named: r.named
				value: r.value
				text:  text_of(v)
				line:  line_of(v)
			}
		}
	}
	keys := readings.map(it.key)
	if v := value_at(tree, steps(path)) {
		if table == 'loop' && path in loop_guess {
			return file_error(line_of(v), key, "it's a first guess, which no answer depends on, so there's nothing in varying it",
				[])
		}
		return file_error(line_of(v), key, "it isn't a number the ${table} reads as one, so it can't be varied: only its numbers can be",
			quantity.closest(key, keys))
	}
	listed := if keys.len > 0 {
		': it gives ${keys.map(it.all_after('${table}.${name}.')).join(', ')}'
	} else {
		''
	}
	return file_error(0, key, '${table}.${name} has no ${path} in the file${listed}', quantity.closest(key,
		keys))
}

// loop_guess is a closed loop's keys that no answer depends on.
const loop_guess = ['T', 'P']

// with is the file with these inputs at these values, in SI, each feed, unit
// and loop they touch made again by its maker, which checks the values as it
// checks the file (D4). The rest is shared, so remaking costs a maker's
// call and a flash for a feed. Each value is checked to be what the maker
// read, to the bit.
pub fn (l Loaded) with(inputs []Input, values []f64) !Loaded {
	if inputs.len != values.len {
		return bad_spec('', 'got ${values.len} values for ${inputs.len} inputs')
	}
	if inputs.any(it.of_petroleum()) {
		return l.read_again(inputs, values)
	}
	mut root := l.root.clone()
	mut sheet := Flowsheet{
		units: l.sheet.units.clone()
		feeds: l.sheet.feeds.clone()
		loops: l.sheet.loops.clone()
	}
	mut done := []string{}
	for i, input in inputs {
		whose := '${input.table}.${input.name}'
		if whose in done {
			continue
		}
		done << whose
		got := l.remade(input, inputs[i..], values[i..])!
		if input.table == 'feed' {
			sheet.feeds[input.index] = Feed{input.name, got.stream}
		} else if input.table == 'loop' {
			sheet.loops[input.index] = got.loop
		} else {
			made := got.made or { return bad_spec(input.name, '${input.key} made no unit') }
			sheet.units[input.index] = Placed{
				...sheet.units[input.index]
				unit:  made.unit
				lacks: made.lacks
			}
		}
		mut all := (root[input.table] or { ast.Value(map[string]ast.Value{}) }) as map[string]ast.Value
		all = all.clone()
		all[input.name] = ast.Value(got.table)
		root[input.table] = ast.Value(all)
	}
	return Loaded{
		...l
		root:  root
		sheet: sheet
	}
}

// of_petroleum is whether an input is one the file's components are made from.
pub fn (i Input) of_petroleum() bool {
	return i.table in petroleum_tables
}

// read_again is `with` where a cut's or a curve's number is among the inputs. Every
// stream and unit rests on the components, so the whole file is read again at these
// values, on data that's open.
fn (l Loaded) read_again(inputs []Input, values []f64) !Loaded {
	source := l.source or { return bad_spec('', "it wasn't read from a file") }
	mut root := l.root.clone()
	for i, input in inputs {
		mut all := (root[input.table] or { ast.Value(map[string]ast.Value{}) }) as map[string]ast.Value
		all = all.clone()
		own := all[input.name] or { return file_error(0, input.key, 'it is not in the file', []) }
		old := value_at(own, steps(input.path)) or {
			return file_error(0, input.key, 'it is not in the file', [])
		}
		all[input.name] = replaced(own, steps(input.path), written(old, values[i], input.dim))!
		root[input.table] = ast.Value(all)
	}
	mut none_kept := Flashes{}
	out := load_root(root, l.text, source.params, source.data, mut none_kept)!
	for i, input in inputs {
		got := out.readings(input.table, input.name, out.table_of(input.table, input.name))!.filter(it.key == input.key)
		if got.len == 0 || got.any(it.value != values[i]) {
			return bad_spec(input.name, '${input.key} was made ${got.map(it.value)} from ${values[i]}')
		}
	}
	// What a caller has set since, a tolerance for one, stays set.
	return Loaded{
		...out
		params: l.params
	}
}

// takes is whether an input can be this value with every other as it is: its
// maker's refusal if not, as `with` gives it. It remakes that one feed or
// unit and copies nothing else, so a form can ask it of every input there is.
pub fn (l Loaded) takes(input Input, value f64) ! {
	l.remade(input, [input], [value])!
}

// Remade is a feed, a unit or a loop read again at other values: its table, and
// the stream, the unit or the loop it gives.
struct Remade {
	table  map[string]ast.Value
	stream Stream
	made   ?Made
	loop   Loop
}

// remade reads whose feed, unit or loop again, with the values of those of
// inputs that are its own.
fn (l Loaded) remade(whose Input, inputs []Input, values []f64) !Remade {
	mut tree := ast.Value(l.table_of(whose.table, whose.name))
	for j, other in inputs {
		if other.table == whose.table && other.name == whose.name {
			old := value_at(tree, steps(other.path)) or {
				return file_error(0, other.key, 'it is not in the file', [])
			}
			tree = replaced(tree, steps(other.path), written(old, values[j], other.dim))!
		}
	}
	table := tree as map[string]ast.Value
	mut s := l.section(whose.table, whose.name, table)
	mut stream := Stream{}
	mut made := ?Made(none)
	mut loop := Loop{}
	if whose.table == 'cut' {
		read_cut(mut s, whose.name)!
	} else if whose.table == 'assay' {
		read_assay(mut s, whose.name)!
	} else if whose.table == 'loop' {
		loop = read_loop(mut s, whose.name, l.fluid)!
	} else if whose.table == 'feed' {
		stream = read_stream(mut s, l.sheet.taker_fluid(whose.name) or { l.fluid }, '', unkept()) or {
			return s.located(err)
		}
	} else {
		made = make_unit(mut s, whose.name, l.makers)!
	}
	for j, other in inputs {
		if other.table == whose.table && other.name == whose.name {
			got := s.log.list.filter(it.key == other.key)
			if got.len == 0 || got.any(it.value != values[j]) {
				return bad_spec(whose.name, '${other.key} was made ${got.map(it.value)} from ${values[j]}')
			}
		}
	}
	return Remade{table, stream, made, loop}
}

// table_of is a feed's, unit's or loop's table in the file.
fn (l Loaded) table_of(table string, name string) map[string]ast.Value {
	all := l.root[table] or { return map[string]ast.Value{} }
	if all is map[string]ast.Value {
		t := all[name] or { return map[string]ast.Value{} }
		if t is map[string]ast.Value {
			return t
		}
	}
	return map[string]ast.Value{}
}

// section is a feed's, unit's or loop's table as its maker reads it.
fn (l Loaded) section(table string, name string, tree map[string]ast.Value) Section {
	return Section{
		path:       '${table}.${name}'
		text:       l.text
		table:      tree
		name:       if table == 'unit' { name } else { '' }
		components: l.names
		spreads:    l.spreads
		context:    l.context
		log:        &Readings{}
	}
}

// readings are the numbers a feed's, unit's or loop's maker reads from a table: not a
// loop's first guess, which no answer depends on.
fn (l Loaded) readings(table string, name string, tree map[string]ast.Value) ![]Reading {
	mut s := l.section(table, name, tree)
	if table == 'loop' {
		read_loop(mut s, name, l.fluid)!
		return s.log.list.filter(it.key !in loop_guess.map('loop.${name}.' + it))
	}
	if table == 'cut' {
		read_cut(mut s, name)!
	} else if table == 'assay' {
		read_assay(mut s, name)!
	} else if table == 'feed' {
		read_stream(mut s, l.sheet.taker_fluid(name) or { l.fluid }, '', unkept()) or { return s.located(err) }
	} else {
		make_unit(mut s, name, l.makers)!
	}
	return s.log.list
}

// steps splits a key within a table: 'molar_flows.methane' is two steps,
// 'fractions[0]' one with an index.
fn steps(path string) []string {
	mut out := []string{}
	for part in path.split('.') {
		if part.ends_with(']') && part.contains('[') {
			out << part.all_before('[')
			out << '[' + part.all_after('[')
		} else {
			out << part
		}
	}
	return out
}

// index_of is a step's list index, if it is one.
fn index_of(step string) ?int {
	if step.starts_with('[') && step.ends_with(']') {
		inside := step[1..step.len - 1]
		if inside.len > 0 && inside.bytes().all(it.is_digit()) {
			return inside.int()
		}
	}
	return none
}

// value_at is the value at a path in a table.
fn value_at(v ast.Value, path []string) ?ast.Value {
	if path.len == 0 {
		return v
	}
	if i := index_of(path[0]) {
		if v is []ast.Value {
			if i < v.len {
				return value_at(v[i], path[1..])
			}
		}
		return none
	}
	if v is map[string]ast.Value {
		next := v[path[0]] or { return none }
		return value_at(next, path[1..])
	}
	return none
}

// replaced is a copy of a table with the value at a path replaced; only the
// tables and lists on the path are copied.
fn replaced(v ast.Value, path []string, new ast.Value) !ast.Value {
	if path.len == 0 {
		return new
	}
	if i := index_of(path[0]) {
		if v is []ast.Value {
			mut list := v.clone()
			list[i] = replaced(v[i], path[1..], new)!
			return ast.Value(list)
		}
		return error('no list at ${path[0]}')
	}
	if v is map[string]ast.Value {
		mut t := v.clone()
		t[path[0]] = replaced(v[path[0]] or { return error('no ${path[0]}') }, path[1..],
			new)!
		return ast.Value(t)
	}
	return error('no table at ${path[0]}')
}

// written is a value as the file would give it, where the old one was: a
// pure number as a number, anything else with its SI unit, so that the
// maker reads it back to the bit. Where the old one was an equation,
// "lhs = rhs" (a column's spec, M7), its right side is the number, and its
// left side stays.
fn written(old ast.Value, value f64, d quantity.Dim) ast.Value {
	if old is ast.Quoted && old.text.contains('=') {
		rhs := if d.is_dimensionless() { value.str() } else { '${value.str()} ${si_text(d)}' }
		return ast.Value(ast.Quoted{
			pos:   old.pos
			text:  '${old.text.all_before('=').trim_space()} = ${rhs}'
			quote: old.quote
		})
	}
	if d.is_dimensionless() {
		return match old {
			ast.Quoted, ast.Number {
				ast.Value(ast.Number{
					pos:  old.pos
					text: value.str()
				})
			}
			else {
				ast.Value(ast.Number{
					text: value.str()
				})
			}
		}
	}
	text := '${value.str()} ${si_text(d)}'
	return match old {
		ast.Quoted, ast.Number {
			ast.Value(ast.Quoted{
				pos:   old.pos
				text:  text
				quote: `"`
			})
		}
		else {
			ast.Value(ast.Quoted{
				text:  text
				quote: `"`
			})
		}
	}
}

// text_at is how the file would write this input at a value, in SI: in the
// unit it's written in now and to ten figures, "31 bar" for 3.1e6 Pa where
// the file has "30 bar", so an optimum can be put back as its user would have
// typed it. An equation (a column's spec) keeps its left side.
pub fn (i Input) text_at(value f64) string {
	lead := if i.text.contains('=') { i.text.all_before('=').trim_space() + ' = ' } else { '' }
	unit := unit_after(i.text.all_after('='))
	if unit != '' {
		if d := i.named {
			if x := quantity.to_unit(value, unit, d) {
				return '${lead}${to_figures(x, 10)} ${unit}'
			}
		} else if u := quantity.unit(unit) {
			if u.dim.eq(i.dim) && u.pre == 0.0 && u.post == 0.0 {
				return '${lead}${to_figures(value / u.scale, 10)} ${unit}'
			}
		}
	}
	si := if i.dim.is_dimensionless() { '' } else { ' ${si_text(i.dim)}' }
	return '${lead}${to_figures(value, 10)}${si}'
}

// unit_after is what follows the number a text begins with, "K" of "230 K":
// no unit at all where the text is more than a number and its unit.
fn unit_after(text string) string {
	t := text.trim_space()
	mut n := 0
	for n < t.len && (t[n].is_digit() || t[n] == `.` || (n == 0 && t[n] in [`+`, `-`])) {
		n++
	}
	if n + 1 < t.len && t[n] in [`e`, `E`] {
		mut m := n + 1
		if t[m] in [`+`, `-`] {
			m++
		}
		if m < t.len && t[m].is_digit() {
			for m < t.len && t[m].is_digit() {
				m++
			}
			n = m
		}
	}
	return t[n..].trim_space()
}

// si_text is a dimension's unit in SI, as a file writes it, scale 1: a
// named dimension's own (K, Pa, mol/s, W, J/mol), or else its base units,
// kg/m^3.
pub fn si_text(d quantity.Dim) string {
	named := {
		'K':     quantity.Dimension.temperature
		'Pa':    .pressure
		'mol/s': .molar_flow
		'kg/s':  .mass_flow
		'm^3/s': .volume_flow
		'W':     .power
		'J/mol': .molar_enthalpy
		'J/kg':  .specific_enthalpy
	}
	for text, n in named {
		if d.eq(n.dim()) {
			return text
		}
	}
	symbols := ['kg', 'm', 's', 'K', 'mol', 'A']
	mut top := []string{}
	mut bottom := []string{}
	for i, e in d.exponents() {
		if e.num == 0 {
			continue
		}
		mag := if e.num < 0 { e.neg() } else { e }
		part := if mag.den != 1 {
			'${symbols[i]}^(${mag})'
		} else if mag.num == 1 {
			symbols[i]
		} else {
			'${symbols[i]}^${mag.num}'
		}
		if e.num > 0 {
			top << part
		} else {
			bottom << part
		}
	}
	num := if top.len == 0 { '1' } else { top.join('*') }
	if bottom.len == 0 {
		return num
	}
	return if bottom.len == 1 { '${num}/${bottom[0]}' } else { '${num}/(${bottom.join('*')})' }
}

// text_of is a value as the file writes it, for a message.
fn text_of(v ast.Value) string {
	return match v {
		ast.Quoted, ast.Number { v.text }
		else { '' }
	}
}

// readings_of is every number a feed's, unit's, loop's or cut's maker reads from the
// file, each at its key: what can be varied there.
pub fn (l Loaded) readings_of(table string, name string) []Reading {
	return l.readings(table, name, l.table_of(table, name)) or { []Reading{} }
}

// inputs is every number the file's feeds, units and loops read, each as
// input gives it: the feeds in the file's order, then the units, then the
// loops, then its cuts and curves, each one's in the order its maker reads them. What a study, or a
// caller of with, may vary (M10b step 4).
pub fn (l Loaded) inputs() []Input {
	mut out := []Input{}
	for f in l.sheet.feeds {
		out << l.inputs_in('feed', f.name)
	}
	for p in l.sheet.units {
		out << l.inputs_in('unit', p.unit.name)
	}
	for x in l.sheet.loops {
		out << l.inputs_in('loop', x.name)
	}
	for x in l.petroleum.cuts {
		out << l.inputs_in('cut', x.name)
	}
	for x in l.petroleum.assays {
		out << l.inputs_in('assay', x.name)
	}
	return out
}

// inputs_of is the inputs of one feed or unit, by its name; none for a name
// that's neither.
pub fn (l Loaded) inputs_of(name string) []Input {
	table := if l.sheet.feeds.any(it.name == name) { 'feed' } else { 'unit' }
	return l.inputs_in(table, name)
}

fn (l Loaded) inputs_in(table string, name string) []Input {
	mut out := []Input{}
	for r in l.readings_of(table, name) {
		out << l.input(r.key) or { continue }
	}
	return out
}
