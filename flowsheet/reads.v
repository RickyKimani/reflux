module flowsheet

import quantity
import toml.ast

// Reads (M14 step 3, D11): what each key of a file was read as, so the
// editor colours a value by what its reader made of it, an expression by
// expr's parser and a port's stream as a stream, and hover and completion
// know a key's dimension. A Section records each key it reads into the
// Reads its load was given (LoadParams.reads); a failed load keeps those it
// read before it stopped.

// ReadAs is what a key's value was read as.
pub enum ReadAs {
	text       // a string that names nothing reflux checks against a list
	choice     // a string from a list, such as a unit's type or a model's family
	stream     // a stream's name, on a port
	species    // a component's name, or a list of them
	number     // a plain number, or a whole one
	boolean    // true or false
	quantity   // a number with its unit, "300 K", of dim
	expression // an expression, "0.85 - 0.0018*(T in degC)", of dim if known
	equation   // an equation or constraint, "product.T = 250 K"
	reaction   // a chemical equation, "CH4 + H2O = CO + 3 H2"
	input      // a key of the file, as a spec or study varies it, "unit.cooler.outlet_T"
	table      // a table
	by_species // a table keyed by the components, each value of dim
	list       // a list of values
}

// Read is one key as it was read: its path ('unit.cooler.outlet_T'), what
// it was read as, and its dimension where it has one. A quantity's named
// dimension is M4's, if it was read as one, for the units it may take.
pub struct Read {
pub:
	key   string
	kind  ReadAs
	dim   ?quantity.Dim
	named ?quantity.Dimension
	// words are a choice's, where its reader says them (Section.word).
	words []string
}

// Reads are a load's reads, in the order they were made. A key read twice,
// as a port's streams are (a list, then streams), is what it was last read as.
@[heap]
pub struct Reads {
pub mut:
	list []Read
	// one_of are the keys of each choice a probe met (keys.v).
	one_of [][]string
	// asked are the keys a probe was asked whether it has; with asking, the
	// keys a file was, there or not: every optional key its readers know.
	asked  []string
	asking bool
	// index is each key's last read in list, kept as it's recorded, so a
	// lookup copies nothing (the editor asks on every keystroke).
	index map[string]int
	// off: nothing is recorded, as for a load given no Reads (a mark then
	// costs nothing, not even its key's path).
	off bool
}

fn (mut r Reads) add(x Read) {
	r.index[x.key] = r.list.len
	r.list << x
}

// get is a key's last read, if it was read.
pub fn (r &Reads) get(key string) ?Read {
	k := r.index[key] or { return none }
	return r.list[k]
}

fn (mut r Reads) ask(key string) {
	if key !in r.asked {
		r.asked << key
	}
}

fn (mut r Reads) choose(keys []string) {
	r.one_of << keys
}

// mark records what a key of this section was read as, where its reader
// doesn't say: an equation's text, read as a string, say.
pub fn (s Section) mark(key string, kind ReadAs) {
	if s.reads.off {
		return
	}
	s.reads.add(Read{
		key:  s.full(key)
		kind: kind
	})
}

// mark_dim records a key read as something of a dimension.
pub fn (s Section) mark_dim(key string, kind ReadAs, d quantity.Dim) {
	if s.reads.off {
		return
	}
	s.reads.add(Read{
		key:   s.full(key)
		kind:  kind
		dim:   d
		named: named_of(d)
	})
}

// named_dimensions are M4's named dimensions a quantity may be, a const so
// that looking one up makes no array (a load marks thousands).
const named_dimensions = [quantity.Dimension.temperature, .pressure, .molar_flow, .mass_flow,
	.volume_flow, .power, .molar_enthalpy, .specific_enthalpy]!

// named_of is M4's named dimension that is d, if one is.
fn named_of(d quantity.Dim) ?quantity.Dimension {
	for n in named_dimensions {
		if d.eq(n.dim()) {
			return n
		}
	}
	return none
}

// species is a string naming a species, for a maker beyond flowsheet.
pub fn (mut s Section) species(key string) !string {
	text := s.text(key)!
	s.mark(key, .species)
	return text
}

// word is a string that's one of words: its reader still refuses any
// other, with its own message, but the words are noted for completion, and
// a probe answers each in turn.
pub fn (mut s Section) word(key string, words []string) !string {
	if !s.reads.off {
		s.reads.add(Read{
			key:   s.full(key)
			kind:  .choice
			words: words
		})
	}
	if s.probe.on {
		s.used << key
		return words[s.probe.pick % words.len]
	}
	if s.blank(key) {
		return words[0] or { '' }
	}
	v := s.require(key)!
	if v is ast.Quoted {
		return v.text
	}
	return s.fail(key, 'it should be a string', [])
}

// chosen is one of words, any other refused.
fn (mut s Section) chosen(key string, words []string) !string {
	got := s.word(key, words)!
	if got !in words {
		return s.fail(key, "it's ${words[..words.len - 1].join(', ')} or ${words.last()}, not ${got}",
			quantity.closest(got, words))
	}
	return got
}

fn (s Section) mark_named(key string, kind ReadAs, d quantity.Dimension) {
	if s.reads.off {
		return
	}
	s.reads.add(Read{
		key:   s.full(key)
		kind:  kind
		dim:   d.dim()
		named: d
	})
}
