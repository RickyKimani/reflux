module service

import flowsheet
import json2
import quantity
import strings

// Edits (M14 step 4, D5): the diagram's, the inspector's and the basis
// editors' changes, made by reflux as text edits on the document's own text
// that keep every byte outside them (criterion 3). A request is a list of
// operations, applied in order, each computed from the spans of the text as
// the ones before it left it, and folded into edits on the text as it was,
// so that the application applies them as one undo. The result is checked
// as a keystroke is: operations that would leave a file that loaded not
// loading are refused, with why. edit_ops.v has the operations.

// TextEdit replaces the bytes [start, end) of a text with text.
pub struct TextEdit {
pub:
	start int
	end   int
	text  string
}

// apply_edits is a text with edits made, the edits sorted and apart.
pub fn apply_edits(text string, edits []TextEdit) string {
	mut b := strings.new_builder(text.len)
	mut at := 0
	for e in edits {
		b.write_string(text[at..e.start])
		b.write_string(e.text)
		at = e.end
	}
	b.write_string(text[at..])
	return b.str()
}

// undo_edits are the edits that take apply_edits' result back to text: the
// editor's undo, for the tests.
pub fn undo_edits(text string, edits []TextEdit) []TextEdit {
	mut out := []TextEdit{cap: edits.len}
	mut shift := 0
	for e in edits {
		out << TextEdit{e.start + shift, e.start + shift + e.text.len, text[e.start..e.end]}
		shift += e.text.len - (e.end - e.start)
	}
	return out
}

// Edited is a request's answer: the edits on the text as it was, sorted
// and apart, and notes on what they did beyond what was asked (a format
// moved to a newer one, fractions scaled to sum to 1).
pub struct Edited {
pub:
	edits []TextEdit
	notes []string
}

// Editing is a request's operations under way: the text as they've left
// it, and the edits so far on the text as it was, sorted and apart.
struct Editing {
	original string
	uri      string
mut:
	text  string
	done  []TextEdit
	notes []string
	// prune are tables whose keys the result no longer reads are taken out
	// (set's prune: a model's family changed, its old options go).
	prune []string
	// set is every key this request set: prune never takes one out.
	set []string
	// joined are the streams this request gave a port: its connects', and what a
	// unit it added takes.
	joined []string
	// state is a check of text, once it's no longer the original.
	state ?&State
}

// change makes edits on the text as it is now, apart from one another, and
// folds each into the edits on the original.
fn (mut e Editing) change(edits []TextEdit) {
	mut sorted := edits.clone()
	sorted.sort(a.start < b.start)
	for k := sorted.len - 1; k >= 0; k-- {
		x := sorted[k]
		if x.start == x.end && x.text == '' {
			continue
		}
		e.fold(x)
		e.text = e.text[..x.start] + x.text + e.text[x.end..]
	}
	e.state = none
}

// fold takes an edit on the text as it is now into done: on its own where
// it meets no earlier edit, else merged with those it meets, so done stays
// sorted and apart.
fn (mut e Editing) fold(x TextEdit) {
	// Where each earlier edit is in the text as it is now.
	mut now := []int{cap: e.done.len}
	mut shift := 0
	for d in e.done {
		now << d.start + shift
		shift += d.text.len - (d.end - d.start)
	}
	mut first, mut last := -1, -1
	mut slot := e.done.len
	for k, d in e.done {
		cs := now[k]
		ce := cs + d.text.len
		if ce >= x.start && cs <= x.end {
			if first < 0 {
				first = k
			}
			last = k
		} else if cs > x.end && slot == e.done.len {
			slot = k
		}
	}
	if first < 0 {
		s := if slot < e.done.len { now[slot] - e.done[slot].start } else { shift }
		e.done.insert(slot, TextEdit{x.start - s, x.end - s, x.text})
		return
	}
	// The shift before the first edit met, and after the last.
	before := now[first] - e.done[first].start
	after := now[last] + e.done[last].text.len - e.done[last].end
	cs := now[first]
	ce := now[last] + e.done[last].text.len
	u0 := if x.start < cs { x.start } else { cs }
	u1 := if x.end > ce { x.end } else { ce }
	o0 := if x.start < cs { x.start - before } else { e.done[first].start }
	o1 := if x.end > ce { x.end - after } else { e.done[last].end }
	merged := TextEdit{o0, o1, e.text[u0..x.start] + x.text + e.text[x.end..u1]}
	mut kept := e.done[..first].clone()
	kept << merged
	kept << e.done[last + 1..]
	e.done = kept
}

// EditError is an operation that can't be made, and why. `at` is the setting
// it's of where the file wouldn't load after it, as Diagnostic's.
pub struct EditError {
	Error
pub:
	reason string
	at     string
}

// msg is why.
pub fn (e EditError) msg() string {
	return e.reason
}

fn refuse(reason string) IError {
	return EditError{
		reason: reason
	}
}

// edit_request is reflux/edit: textDocument (its uri, and the version the
// operations were made for, if given) and operations. The answer is the
// version, LSP's TextEdits, and notes.
fn (mut s Server) edit_request(params json2.Any) !string {
	uri := s.uri_of(params)!
	doc := s.docs[uri] or { return rpc_error(invalid_params, '${uri} is not open') }
	if td := field(params, 'textDocument') {
		if v := field(td, 'version') {
			if n := as_int(v) {
				if n != doc.version {
					return rpc_error(content_modified, 'the document is at version ${doc.version}, not ${n}')
				}
			}
		}
	}
	list := need_array(params, '', 'operations')!
	got := s.edit(uri, list) or {
		if err is RpcError {
			return err
		}
		if err is EditError && err.at != '' {
			return RpcError{
				code:   request_failed
				reason: err.reason
				data:   '{"key":${str_json(err.at)}}'
			}
		}
		return rpc_error(request_failed, err.msg())
	}
	items := got.edits.map('{"range":${s.range_json(uri, it.start, it.end)},"newText":${str_json(it.text)}}')
	notes := got.notes.map(str_json(it))
	return '{"version":${doc.version},"edits":[${items.join(',')}],"notes":[${notes.join(',')}]}'
}

// edit is a document's operations as edits on its text, or why they can't
// be made: an operation that doesn't apply, or a result that doesn't load
// where the text did.
pub fn (mut s Server) edit(uri string, ops []json2.Any) !Edited {
	doc := s.docs[uri] or { return refuse('${uri} is not open') }
	before := s.state(uri) or { return refuse('${uri} is not open') }
	mut e := Editing{
		original: doc.text
		uri:      uri
		text:     doc.text
	}
	for i, op in ops {
		s.operate(mut e, op) or {
			return if ops.len > 1 { refuse('operation ${i + 1}: ${err.msg()}') } else { err }
		}
	}
	if e.done.len == 0 {
		return Edited{
			notes: e.notes
		}
	}
	s.loops_follow(mut e, before)!
	s.prune(mut e, before.checked.clean)
	if before.checked.clean && !s.state_of(mut e).checked.clean {
		e.free_ends()!
	}
	after := s.state_of(mut e)
	if before.checked.clean && !after.checked.clean {
		// An older file's unit with a setting or a port still to be given
		// loads in format 9 alone, and its first spec, study or optimisation
		// in 3 or later, what a run through time needs in 10, and a closed loop
		// in 11: the file moves to the first that reads it, if that's all that
		// stops it.
		d := after.checked.diagnostics[0] or { Diagnostic{} }
		for format in [9, 10, 11] {
			what := if d.message.contains('need format') || d.message.contains('needs format') {
				'since ${d.message.all_after_last(': ').all_before(', and this file is').all_before(' (M1')}'
			} else if format == 9 {
				'for what is still to do'
			} else {
				'for what a run through time needs'
			}
			mut newer := Editing{
				...e
				done:  e.done.clone()
				notes: e.notes.clone()
				state: none
			}
			newer.to_format(format, what) or {}
			if newer.text != e.text && s.state_of(mut newer).checked.clean {
				return Edited{newer.done, newer.notes}
			}
		}
		line := e.text[..d.start].count('\n') + 1
		return EditError{
			reason: 'it would leave the file not loading: line ${line}: ${d.message}'
			at:     d.at
		}
	}
	return Edited{e.done, e.notes}
}

// state_of is a check of the text as the operations have left it.
fn (mut s Server) state_of(mut e Editing) &State {
	if e.text == e.original {
		if st := s.state(e.uri) {
			return st
		}
	}
	if st := e.state {
		return st
	}
	s.open_db()
	if e.uri !in s.flashes {
		s.flashes[e.uri] = flowsheet.new_flashes()
	}
	c := Checker{
		db:     s.db
		makers: s.makers
	}
	checked := c.check(e.text, file_dir(e.uri), flashes: s.flashes[e.uri] or { none })
	st := &State{
		checked: checked
		reads:   Known{checked.reads, checked.reads}
		good:    checked.reads
		loaded:  checked.loaded
	}
	e.state = st
	return st
}

// free_ends takes out the place on the diagram of each stream joined that was
// a product's end: it runs between two units now, and has no end to place. A
// feed's start keeps its own.
fn (mut e Editing) free_ends() ! {
	for name in e.joined {
		spans := scan(e.text) or { return refuse("the file doesn't scan: ${err.msg()}") }
		if _ := header_span(spans, 'feed.${name}') {
			continue
		}
		table := 'diagram.stream.${name}'
		if e.remove_key('${table}.at')! {
			e.drop_empty(table)!
		}
	}
}

// drop_empty takes out a table with nothing left in it.
fn (mut e Editing) drop_empty(path string) ! {
	spans := scan(e.text) or { return refuse("the file doesn't scan: ${err.msg()}") }
	if h := header_span(spans, path) {
		if kids_of(spans, h).len == 0 {
			e.change([TextEdit{h.whole_start, h.whole_end, ''}])
		}
	}
}

// prune takes out the keys of the tables a set asked to prune that the
// file now refuses, one refusal at a time: a key no longer read ("no key
// …"), or, when the file loaded before the edit, one refused on its own
// line ("vapour is a γ–φ fluid's"), so a family changed takes out the
// options of the one before. Never a key the request set.
fn (mut s Server) prune(mut e Editing, was_clean bool) {
	if e.prune.len == 0 {
		return
	}
	for _ in 0 .. 64 {
		st := s.state_of(mut e)
		if st.checked.clean {
			return
		}
		d := st.checked.diagnostics[0] or { return }
		if !was_clean && !d.message.starts_with('no key ') {
			return
		}
		// The diagnostic is on the key's line: its entry is the one there.
		mut found := false
		for sp in st.checked.spans {
			if sp.kind == .entry && sp.depth == 0 && d.start >= sp.whole_start
				&& d.start < sp.whole_end && e.prune.any(sp.path.starts_with(it + '.'))
				&& sp.path !in e.set {
				e.change([TextEdit{sp.whole_start, sp.whole_end, ''}])
				found = true
				break
			}
		}
		if !found {
			return
		}
	}
}

// operate makes one operation.
fn (mut s Server) operate(mut e Editing, op json2.Any) ! {
	kind := need_string(op, '', 'op') or { return refuse(err.msg()) }
	match kind {
		'add' { s.op_add(mut e, op)! }
		'remove' { s.op_remove(mut e, op)! }
		'set' { s.op_set(mut e, op)! }
		'input' { s.op_input(mut e, op)! }
		'rename' { s.op_rename(mut e, op)! }
		'connect' { s.op_connect(mut e, op)! }
		'move', 'flip', 'bends' { s.op_draw(mut e, op, kind)! }
		'compound' { s.op_compound(mut e, op)! }
		'pair' { s.op_pair(mut e, op)! }
		else { return refuse('no operation ${kind}${suggest(kind, operations)}') }
	}
}

// operations are reflux/edit's, each in the parity table (D19).
pub const operations = ['add', 'remove', 'set', 'input', 'rename', 'connect', 'move', 'flip', 'bends',
	'compound', 'pair']

fn suggest(name string, among []string) string {
	close := quantity.closest(name, among)
	return if close.len > 0 { ' (did you mean ${close.join(', ')}?)' } else { '' }
}
