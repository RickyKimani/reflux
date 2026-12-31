module flowsheet

import components
import quantity
import toml.ast

// Petroleum in a file (M16's D8 to D11, format 11): [cut.NAME], a cut by where it boils
// and how dense it is, and [assay.NAME], a distillation curve cut up. Each is a
// component by its name, listed in [components] beside the rest; a curve's name stands
// for all of its cuts, there and in every table by component. What they're made into is
// the components module's, and nothing after the reader knows a cut from a compound.

// petroleum_format is the file's format they need.
const petroleum_format = 11

// petroleum_tables are the tables of a file that make its components, which the whole
// flowsheet is worked out from.
pub const petroleum_tables = ['cut', 'assay']

// Petroleum is a file's cuts and curves.
pub struct Petroleum {
pub:
	cuts   []components.Cut   // each [cut.NAME]
	assays []components.Assay // each [assay.NAME], cut up
}

// all is every cut there is: the file's own, then each curve's.
pub fn (p Petroleum) all() []components.Cut {
	mut out := p.cuts.clone()
	for a in p.assays {
		out << a.cuts
	}
	return out
}

// Spread is a curve's name in a table by component: the components it stands for, in
// their order, and what share of its moles and of its mass each one is.
pub struct Spread {
pub:
	name  string
	first int
	mole  []f64
	mass  []f64
}

// shares are what each component takes of the curve's value in a table: its share of the
// moles or the mass where the table's an amount, and all of it where it's the same for
// each, as how much of a component leaves by a port is. A yield is by mass.
fn (x Spread) shares(key string) []f64 {
	return match true {
		key.starts_with('mole_') || key.starts_with('molar_') { x.mole }
		key.starts_with('mass_') || key == 'yields' { x.mass }
		else { []f64{len: x.mole.len, init: 1.0} }
	}
}

// Listed is a file's [components], read: every component's name, a curve's cuts in its
// place, and the data they're found in, the file's own cuts among it.
struct Listed {
	names     []string
	line      int // of the list
	spreads   []Spread
	petroleum Petroleum
	data      components.Database // as it was opened, without the file's cuts
	db        components.Database
}

// read_components reads [components], [cut] and [assay]. what is the file, as a message
// that it has no component says it. opened is the data, if it's open already.
fn read_components(mut top Section, given i64, params LoadParams, opened ?components.Database, what string) !Listed {
	mut names := top.child('components')!
	listed := names.strings('names')!
	names.mark('names', .species)
	if listed.len == 0 {
		return names.fail('names', '${what} needs at least one component', [])
	}
	for i, name in listed {
		if name in listed[..i] {
			return names.fail('names', '${name} is listed twice', [])
		}
	}
	data := if names.has('data') { names.strings('data')! } else { []string{} }
	names.finish()!
	db := opened or { database(params, data) or { return top.fail('components', err.msg(), []) } }
	if !petroleum_tables.any(top.has(it)) {
		return Listed{
			names: listed
			line:  names.line('names')
			data:  db
			db:    db
		}
	}
	oil := read_petroleum(mut top, given, db)!
	mut out := []string{}
	mut spreads := []Spread{}
	for name in listed {
		found := oil.assays.filter(it.name == name)
		if found.len == 0 {
			if a := oil.assay_of(name) {
				return names.fail('names', "${name} is one of the curve ${a}'s cuts, which come in by its own name",
					[a])
			}
			out << name
			continue
		}
		spreads << Spread{
			name:  name
			first: out.len
			mole:  found[0].mole
			mass:  found[0].mass
		}
		out << found[0].cuts.map(it.name)
	}
	return Listed{
		names:     out
		line:      names.line('names')
		spreads:   spreads
		petroleum: oil
		data:      db
		db:        db.with_cuts(oil.all())
	}
}

// source is what reading the file again needs.
fn (l Listed) source(params LoadParams) &Source {
	return &Source{
		params: LoadParams{
			...params
			flashes: none
			reads:   none
		}
		data:   l.data
	}
}

// noted is a model with what its report says of the file's cuts.
fn (l Listed) noted(m Modelled) Modelled {
	notes, warnings := l.petroleum.notes(l.names)
	if notes.len == 0 && warnings.len == 0 {
		return m
	}
	mut all, mut warned := m.report.notes.clone(), m.report.warnings.clone()
	all << notes
	warned << warnings
	return Modelled{
		...m
		report: ModelReport{
			...m.report
			notes:    all
			warnings: warned
		}
	}
}

// assay_of is the curve a cut was made from, by the cut's name.
fn (p Petroleum) assay_of(name string) ?string {
	for a in p.assays {
		if a.cuts.any(it.name == name) {
			return a.name
		}
	}
	return none
}

// read_petroleum reads each [cut.NAME] and [assay.NAME], in the list of components or
// not, each by a name nothing else has.
fn read_petroleum(mut top Section, given i64, db components.Database) !Petroleum {
	mut cuts := []components.Cut{}
	mut assays := []components.Assay{}
	mut taken := map[string]string{}
	for table in petroleum_tables {
		if !top.has(table) {
			continue
		}
		if given < petroleum_format {
			kind := if table == 'cut' { 'a petroleum cut' } else { 'a distillation curve' }
			return top.fail(table, '${kind} needs format ${petroleum_format} (M16), and this file is format ${given}',
				[])
		}
		mut all := top.child(table)!
		for name in all.table.keys() {
			mut s := all.child(name)!
			if name.trim_space() == '' {
				return s.fail('', 'it needs a name', [])
			}
			if table == 'cut' {
				cuts << read_cut(mut s, name)!
			} else {
				assays << read_assay(mut s, name)!
			}
			mut own := [name]
			if table == 'assay' {
				own << assays.last().cuts.map(it.name)
			}
			for x in own {
				if other := taken[x] {
					return s.fail('', '${x} is ${other} already', [])
				}
				if r := db.find(x) {
					return s.fail('', '${x} is a compound in the data already, ${r.called()}: a cut needs a name of its own',
						[])
				}
				taken[x] = if x == name {
					if table == 'cut' { 'a cut' } else { 'a curve' }
				} else {
					"one of the curve ${name}'s cuts"
				}
			}
		}
	}
	return Petroleum{cuts, assays}
}

const molar_mass_dim = quantity.dim(1, 0, 0, 0, -1, 0)

// read_cut reads [cut.NAME]: where it boils and how dense it is, then whatever else has
// been measured, each in place of its estimate.
fn read_cut(mut s Section, name string) !components.Cut {
	tb := s.quantity('boiling_point', .temperature)!
	sg := read_density(mut s)!
	mw := if s.has('molar_mass') {
		?f64(s.measure('molar_mass', molar_mass_dim, 'a molar mass')!)
	} else {
		?f64(none)
	}
	tc := if s.has('critical_temperature') {
		?f64(s.quantity('critical_temperature', .temperature)!)
	} else {
		?f64(none)
	}
	pc := if s.has('critical_pressure') {
		?f64(s.quantity('critical_pressure', .pressure)!)
	} else {
		?f64(none)
	}
	omega := if s.has('acentric_factor') {
		?f64(s.number('acentric_factor')!)
	} else {
		?f64(none)
	}
	s.finish()!
	return components.characterise(
		name:  name
		tb:    tb
		sg:    sg
		mw:    mw
		tc:    tc
		pc:    pc
		omega: omega
	) or { return s.not_petroleum(err) }
}

// not_petroleum is why a cut or a curve isn't one, at the key that's to blame if the
// file gives it.
fn (s Section) not_petroleum(err IError) IError {
	key := if err is components.CutError { err.about } else { '' }
	return s.fail(if key != '' && s.has(key) { key } else { '' }, err.msg(), [])
}

// read_density is a cut's or a curve's density at 60 °F over water's, as a specific
// gravity or an API gravity, whichever it was measured as.
fn read_density(mut s Section) !f64 {
	key := s.one_of(['specific_gravity', 'api_gravity'])!
	x := s.number(key)!
	if key == 'specific_gravity' {
		return x
	}
	if !(x > -131.5) {
		return s.fail(key, 'no liquid has an API gravity of ${x}', [])
	}
	return components.sg_of_api(x)
}

// read_assay reads [assay.NAME]: what its temperatures are, how much had distilled at
// each, the whole's density, and how many cuts of the same volume it's to be.
fn read_assay(mut s Section, name string) !components.Assay {
	kinds := components.curve_kinds.keys()
	kind := s.word('kind', kinds)!
	k := components.curve_kinds[kind] or {
		return s.fail('kind', 'no kind of curve ${kind}: it\'s "TBP", true boiling points, or "D86", ASTM D86\'s',
			quantity.closest(kind, kinds))
	}
	distilled := s.fractions('distilled')!
	for x in distilled {
		if x > 1.0 {
			n := '${x}'.trim_string_right('.0')
			return s.fail('distilled', '${n} is more than all of it: ${n} % is written "${n} %" or ${x / 100}',
				[])
		}
	}
	temperatures := s.quantities('temperatures', .temperature)!
	sg := read_density(mut s)!
	cuts := s.integer('cuts')!
	s.finish()!
	return components.cut_up(
		name:         name
		kind:         k
		distilled:    distilled
		temperatures: temperatures
		sg:           sg
		cuts:         int(cuts)
	) or { return s.not_petroleum(err) }
}

// cut_models are the models a petroleum cut works with: those that need no more of a
// compound than its Tc, Pc and acentric factor.
const cut_models = ['PR', 'SRK', 'RK', 'vdW', 'LKP']

// cuts_allowed refuses the models a petroleum cut has no parameters for (D11).
fn (mut s Section) cuts_allowed(db components.Database, names []string) ! {
	mut cut := ''
	for name in names {
		if r := db.find(name) {
			if r.is_cut() {
				cut = name
				break
			}
		}
	}
	if cut == '' {
		return
	}
	key := if s.has('liquid') { 'liquid' } else { 'equation' }
	if !s.has(key) {
		return
	}
	model := s.text(key)!
	if key == 'equation' && (model in cut_models || model !in eos_models) && model !in waters {
		return
	}
	return s.fail(key, '${cut} is a petroleum cut, which has no parameters for ${model}: it works with ${cut_models[..4].join(', ')} and LKP',
		[])
}

// members are the components a name in a pair stands for: a curve's cuts, or itself.
fn (s Section) members(name string, names []string) []string {
	for x in s.spreads {
		if x.name == name {
			return names[x.first..x.first + x.mole.len]
		}
	}
	return [name]
}

// stands_for is members, for a maker beyond flowsheet.
pub fn (s Section) stands_for(name string) []string {
	return s.members(name, s.components)
}

// listed_as is what the file calls its i-th component: a curve's name for one of its
// cuts.
pub fn (s Section) listed_as(i int) string {
	for x in s.spreads {
		if i >= x.first && i < x.first + x.mole.len {
			return x.name
		}
	}
	return s.components[i]
}

// pairs_of are the pairs of components that two names in the table t stand for: a
// curve's name is each of its cuts, against the other.
fn (s Section) pairs_of(t Section, a string, b string, names []string) ![][]string {
	mut sides := [][]string{}
	for k, name in [a, b] {
		sides << s.members(name, names)
		if sides[k][0] !in names {
			mut known := names.clone()
			known << s.spreads.map(it.name)
			return t.fail(['a', 'b'][k], '${name} is not one of the components', quantity.closest(name,
				known))
		}
	}
	if sides[0].any(it in sides[1]) {
		same := if a == b { '${a} twice' } else { '${a} and ${b}, which share a cut' }
		return t.fail('b', 'a pair is of two components, and this one is ${same}', [])
	}
	mut out := [][]string{cap: sides[0].len * sides[1].len}
	for x in sides[0] {
		for y in sides[1] {
			out << [x, y]
		}
	}
	return out
}

// PlacedKey is a key of a table by component, by its component's place, and what share of
// the key's value that component takes.
struct PlacedKey {
	key   string
	share f64
}

// placed is a key by its components' places, as a unit knows them: fractions.methane is
// fractions[0], and a curve's name each of its cuts'. Any other key is itself, a Python
// unit's parameter too, a component's name or not.
fn (l Loaded) placed(path string) []PlacedKey {
	if path.starts_with('parameters.') || !path.contains('.') {
		return [PlacedKey{path, 1.0}]
	}
	base, name := path.all_before('.'), path.all_after('.')
	i := l.names.index(name)
	if i >= 0 {
		return [PlacedKey{'${base}[${i}]', 1.0}]
	}
	for x in l.spreads {
		if x.name == name {
			mut out := []PlacedKey{}
			for k, share in x.shares(base) {
				out << PlacedKey{'${base}[${x.first + k}]', share}
			}
			return out
		}
	}
	return [PlacedKey{path, 1.0}]
}

// notes are what the report's model says of the cuts among a file's components: where
// their constants came from, and what was done to each curve; and warnings, which of
// them is beyond what its estimates were made for.
fn (p Petroleum) notes(names []string) ([]string, []string) {
	mut notes := []string{}
	mut warnings := []string{}
	all := p.all().filter(it.name in names)
	if all.any(it.estimated.any(it in ['tc', 'pc', 'omega'])) {
		notes << "a petroleum cut's Tc, Pc and acentric factor are estimated by Kesler and Lee's correlations (1976) where the file doesn't give them"
	}
	if all.any('mw' in it.estimated) {
		notes << "a petroleum cut's molar mass is estimated by Riazi and Daubert's (1987) where the file doesn't give it"
	}
	if all.len > 0 {
		notes << "a petroleum cut's ideal gas has the heat capacity Kesler and Lee's correlation gives it"
	}
	for a in p.assays {
		if !a.cuts.any(it.name in names) {
			continue
		}
		for x in a.notes {
			notes << '${a.name}: ${x}'
		}
	}
	for c in all {
		for x in c.outside {
			warnings << '${c.name} is beyond what its estimates were made for: ${x}'
		}
	}
	return notes, warnings
}

// quantities is a list of numbers of one dimension, each with its unit.
pub fn (mut s Section) quantities(key string, d quantity.Dimension) ![]f64 {
	if s.probe.on || s.blank(key) {
		s.mark_named(key, .quantity, d)
		return [probe_value(d)]
	}
	v := s.require(key)!
	s.mark_named(key, .quantity, d)
	if v is []ast.Value {
		mut out := []f64{cap: v.len}
		for i, x in v {
			out << s.quantity_of(key, x, d)!
			s.record('${s.full(key)}[${i}]', out[i], d.dim(), d)
		}
		return out
	}
	return s.fail(key, 'it should be a list, each with its unit', [])
}

// report_of is what a component's report says of it, if it's a cut.
fn (p Petroleum) report_of(name string) ?CutReport {
	for c in p.all() {
		if c.name != name {
			continue
		}
		return CutReport{
			assay:                c.assay
			boiling_point:        c.tb
			specific_gravity:     c.sg
			watson_k:             c.watson
			critical_temperature: c.tc
			critical_pressure:    c.pc
			acentric_factor:      c.omega
			estimated:            c.estimated.map(reported_names[it])
		}
	}
	return none
}

const reported_names = {
	'mw':    'molar_mass'
	'tc':    'critical_temperature'
	'pc':    'critical_pressure'
	'omega': 'acentric_factor'
}

// assay_reports are the curves the flowsheet's components were cut from, in their order
// among the components, or nothing where there are none.
fn (l Loaded) assay_reports() ?[]AssayReport {
	mut out := []AssayReport{}
	for x in l.spreads {
		for a in l.petroleum.assays {
			if a.name != x.name {
				continue
			}
			n := f64(a.cuts.len)
			mut cuts := []AssayCutReport{cap: a.cuts.len}
			for k, c in a.cuts {
				cuts << AssayCutReport{
					name:          c.name
					from:          k / n
					to:            (k + 1) / n
					mass_fraction: a.mass[k]
					mole_fraction: a.mole[k]
				}
			}
			out << AssayReport{
				name:              a.name
				kind:              components.curve_kinds.keys()[components.curve_kinds.values().index(a.data.kind)]
				specific_gravity:  a.data.sg
				watson_k:          a.watson
				molar_mass:        a.mw
				distilled:         a.data.distilled
				temperatures:      a.data.temperatures
				true_distilled:    a.curve.map(it.distilled)
				true_temperatures: a.curve.map(it.t)
				cuts:              cuts
				notes:             a.notes
			}
		}
	}
	return if out.len > 0 { ?[]AssayReport(out) } else { ?[]AssayReport(none) }
}
