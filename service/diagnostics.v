module service

import components
import flowsheet
import os

// Diagnostics (M14 step 2): what's wrong with a document, each with the
// bytes it's about. They come from the scanner, from check_text and V's
// parser (through load), and from load itself, which stops at its first
// error: every key's reader, the expression language's place inside a
// string among them.

pub enum Severity {
	error       = 1
	warning     = 2
	information = 3
	hint        = 4
}

// unfinished is the code of a finding that is still to do, not wrong: a port
// with no stream yet, a setting a unit still needs, a feed no unit takes, a
// flowsheet with no unit or no component yet. Each is information, never an error, and a solve is refused
// until it's done (M14, the owner's notes of 2026-12-23).
pub const unfinished = 'unfinished'

// Diagnostic is one finding, by byte offsets into the text it was made on.
pub struct Diagnostic {
pub:
	start    int
	end      int
	severity Severity = .error
	code     string // the failure's kind, as flowsheet.Failure names it, or unfinished
	message  string
	// unit, key and one_of are what's still to do of a unit: the unit, the
	// port or setting in its table, and the settings any of which would do.
	unit   string
	key    string
	one_of []string
	// at is the setting an error is of, as the file names it:
	// study.s.vary[0].points. '' where it's of none.
	at string
}

// Checker is what diagnose needs beyond the text: the component data, opened
// once a session, and the unit makers main has (flowsheet can't import
// reactors or columns: M4's D1).
pub struct Checker {
pub:
	db     ?components.Database
	makers map[string]flowsheet.Maker
}

// Kept is what diagnose keeps between checks of one document.
@[params]
pub struct Kept {
pub:
	// flashes are its feeds' flashes: a keystroke away from the last check,
	// most feeds read the same (step 2: they were most of the time on a
	// 1,050-unit file).
	flashes ?&flowsheet.Flashes
}

// Checked is a document's check: its diagnostics, its spans (none if it
// doesn't scan), what each key was read as, and the flowsheet it loaded, if
// it loaded one.
pub struct Checked {
pub:
	diagnostics []Diagnostic
	spans       []Span
	reads       &flowsheet.Reads = &flowsheet.Reads{}
	loaded      ?flowsheet.Loaded
	// clean is whether the file loaded, as a flowsheet or as reactions.
	clean bool
}

// diagnose checks a document's text. dir is what its data directories are
// relative to: the file's own directory.
pub fn (c &Checker) diagnose(text string, dir string, kept Kept) []Diagnostic {
	return c.check(text, dir, kept).diagnostics
}

// check loads a document's text as diagnose does, and keeps what the
// language features need (M14 step 3).
pub fn (c &Checker) check(text string, dir string, kept Kept) Checked {
	spans := scan(text) or {
		if err is ScanError {
			return Checked{
				diagnostics: [at_offset(text, err.offset, 'syntax', err.reason)]
			}
		}
		[]Span{}
	}
	reads := &flowsheet.Reads{}
	params := flowsheet.LoadParams{
		db:      c.db
		dir:     dir
		makers:  c.makers
		flashes: kept.flashes
		reads:   reads
	}
	// A file of fits or of reactions alone is no flowsheet: read as what it is.
	fits := is_fits_file(spans)
	if fits || is_reactions_file(spans) {
		if fits {
			flowsheet.load_fits_text(text, params) or { return refusal_of(text, spans, reads, err) }
		} else {
			flowsheet.load_kinetics_text(text, params) or {
				return refusal_of(text, spans, reads, err)
			}
		}
		return Checked{
			spans: spans
			reads: reads
			clean: true
		}
	}
	if l := flowsheet.load_text(text, params) {
		return Checked{
			diagnostics: still_to_do(l, text, spans)
			spans:       spans
			reads:       reads
			loaded:      l
			clean:       true
		}
	} else {
		d := place(text, spans, err)
		return Checked{
			diagnostics: [
				if no_components(spans, err) {
					Diagnostic{
						...d
						severity: .information
						code:     unfinished
					}
				} else {
					d
				},
			]
			spans:       spans
			reads:       reads
		}
	}
}

// refusal_of is a check whose file its reader wouldn't take, marked where.
fn refusal_of(text string, spans []Span, reads &flowsheet.Reads, err IError) Checked {
	return Checked{
		diagnostics: [place(text, spans, err)]
		spans:       spans
		reads:       reads
	}
}

// no_components says a load stopped because the file's list of components is
// there and empty: a new flowsheet's start, not a mistake in it.
fn no_components(spans []Span, err IError) bool {
	if err is flowsheet.FlowsheetError {
		if err.key != 'components.names' {
			return false
		}
		list := value_span(spans, err.key) or { return false }
		if _ := value_span(spans, '${err.key}[0]') {
			return false
		}
		return list.value == .array
	}
	return false
}

// still_to_do is what a loaded flowsheet lacks before it can solve: its first
// unit, at the file's first line; its open ports, then the settings its units
// still need, each at its "", or at its unit's name if it's left out; and its
// feeds no unit takes, each at its name. The file loads, so it can be edited.
fn still_to_do(l flowsheet.Loaded, text string, spans []Span) []Diagnostic {
	mut out := []Diagnostic{}
	if l.sheet.units.len == 0 {
		a, b := line_bytes(text, 0)
		out << Diagnostic{
			start:    a
			end:      b
			severity: .information
			code:     unfinished
			message:  'there is no unit yet: add one to solve'
		}
	}
	for o in l.sheet.open_ports() {
		key, index := port_place(unit_table(l, o.unit), o.port, if o.inlet { 'in' } else { 'out' },
			o.index, o.of)
		mut path := 'unit.${o.unit}.${key}'
		if index >= 0 {
			path += '[${index}]'
		}
		a, b := blank_bytes(spans, path, o.unit)
		out << Diagnostic{
			start:    a
			end:      b
			severity: .information
			code:     unfinished
			message:  'port ${o.port} is open: join it to a stream to solve'
			unit:     o.unit
			key:      o.port
		}
	}
	for p in l.sheet.units {
		for x in p.lacks {
			a, b := blank_bytes(spans, x.key, p.unit.name)
			out << Diagnostic{
				start:    a
				end:      b
				severity: .information
				code:     unfinished
				message:  x.reason
				unit:     p.unit.name
				key:      x.key.all_after('unit.${p.unit.name}.')
				one_of:   x.one_of
			}
		}
	}
	// A feed no unit takes yet (format 9: after M14 step 18), at its name.
	for name in l.sheet.untaken_feeds() {
		a, b := if sp := header_span(spans, 'feed.${name}') {
			k := sp.keys[1] or { sp.keys[0] }
			k.start, k.end
		} else {
			0, 0
		}
		out << Diagnostic{
			start:    a
			end:      b
			severity: .information
			code:     unfinished
			message:  'feed ${name} goes to no inlet: join it to a unit to solve'
		}
	}
	// A loop that nothing feeds and nothing says what goes round (M16), at its first
	// unit's name.
	for net in l.sheet.unfilled() {
		a, b := blank_bytes(spans, '', l.sheet.units[net.units[0]].unit.name)
		out << Diagnostic{
			start:    a
			end:      b
			severity: .information
			code:     unfinished
			message:  l.sheet.not_filled(net)
		}
	}
	return out
}

// blank_bytes is where something a unit still needs is marked: at its "", or
// at the unit's name in its header where the file leaves it out.
fn blank_bytes(spans []Span, path string, unit string) (int, int) {
	if sp := value_span(spans, path) {
		return sp.start, sp.end
	}
	if sp := header_span(spans, 'unit.${unit}') {
		k := sp.keys.last()
		return k.start, k.end
	}
	return 0, 0
}

// is_reactions_file says the file holds reactions and nothing of a
// flowsheet: `reflux kinetics` reads it, and load would want a model.
fn is_reactions_file(spans []Span) bool {
	mut reactions := false
	for sp in spans {
		if sp.kind !in [.table, .array_table] {
			continue
		}
		top := sp.keys[0].name
		if top in ['model', 'unit', 'feed', 'loop', 'spec', 'study', 'optimize', 'reconcile',
			'controller', 'dynamic', 'fit', 'solver'] {
			return false
		}
		if top in ['reaction', 'site', 'definitions'] {
			reactions = true
		}
	}
	return reactions
}

// is_fits_file is whether a file holds fits and no flowsheet: a [fit.NAME]
// table, and no unit or feed.
fn is_fits_file(spans []Span) bool {
	tables := spans.filter(it.kind in [.table, .array_table]).map(it.keys[0].name)
	return 'fit' in tables && 'unit' !in tables && 'feed' !in tables
}

// place points an error at its bytes: an expression's at its place in the
// value, a key's at its value, a missing key's at its table's header, else
// the line's text.
fn place(text string, spans []Span, err IError) Diagnostic {
	if err is flowsheet.FlowsheetError {
		message := if err.suggestions.len > 0 {
			'${err.reason} (did you mean ${err.suggestions.join(', ')}?)'
		} else {
			err.reason
		}
		code := err.kind.str()
		if err.key != '' {
			if sp := nearest(spans, err.key) {
				if sp.path == err.key && sp.kind in [.entry, .element] {
					a, b := expression_bytes(text, sp, err.place)
					return Diagnostic{
						start:   a
						end:     b
						code:    code
						message: message
						at:      err.key
					}
				}
				// A key that's missing: its table's name in the header, and
				// the missing key named in the message.
				missing := err.key.all_after('${sp.path}.')
				a, b := key_bytes(sp)
				return Diagnostic{
					start:   a
					end:     b
					code:    code
					message: if missing != err.key && missing != '' {
						'${missing}: ${message}'
					} else {
						message
					}
					at:      err.key
				}
			}
		}
		if err.line > 0 {
			a, b := line_bytes(text, err.line - 1)
			what := if err.key != '' { '${err.key}: ' } else { '' }
			return Diagnostic{
				start:   a
				end:     b
				code:    code
				message: what + message
				at:      err.key
			}
		}
		// No place at all: the file's first line, so it's seen.
		a, b := line_bytes(text, 0)
		return Diagnostic{
			start:   a
			end:     b
			code:    code
			message: if err.key != '' { '${err.key}: ${message}' } else { message }
			at:      err.key
		}
	}
	a, b := line_bytes(text, 0)
	return Diagnostic{
		start:   a
		end:     b
		message: err.msg()
	}
}

fn key_bytes(sp Span) (int, int) {
	if sp.keys.len > 0 {
		return sp.keys[0].start, sp.keys[sp.keys.len - 1].end
	}
	return sp.start, sp.end
}

// expression_bytes is where in a value an expression's place falls: the
// word or symbol starting there, inside the quotes. place 0 is the value.
fn expression_bytes(text string, sp Span, place int) (int, int) {
	if place <= 0 || sp.value !in [.text, .number] {
		return sp.start, sp.end
	}
	mut i := sp.start
	mut stop := sp.end
	if sp.value == .text {
		q := text[sp.start]
		triple := sp.end - sp.start >= 6 && text[sp.start + 1] == q && text[sp.start + 2] == q
		n := if triple { 3 } else { 1 }
		i += n
		stop -= n
		// A multi-line string's first newline isn't in its value.
		if triple && i < stop && text[i] == `\n` {
			i++
		} else if triple && i + 1 < stop && text[i] == `\r` && text[i + 1] == `\n` {
			i += 2
		}
	}
	escapes := sp.value == .text && text[sp.start] == `"`
	// Walk place − 1 runes of the value; an escape is one rune.
	mut runes := 1
	for i < stop && runes < place {
		if escapes && text[i] == `\\` && i + 1 < stop {
			i += if text[i + 1] == `u` {
				6
			} else if text[i + 1] == `U` {
				10
			} else {
				2
			}
		} else {
			i += utf8_len(text[i])
		}
		runes++
	}
	if i >= stop {
		return sp.start, sp.end
	}
	mut j := i + utf8_len(text[i])
	if is_word(text[i]) {
		for j < stop && is_word(text[j]) {
			j++
		}
	}
	return i, if j > stop { stop } else { j }
}

fn is_word(c u8) bool {
	return c.is_letter() || c.is_digit() || c == `_` || c >= 0x80
}

fn utf8_len(b u8) int {
	return if b < 0x80 {
		1
	} else if b >> 5 == 0b110 {
		2
	} else if b >> 4 == 0b1110 {
		3
	} else if b >> 3 == 0b11110 {
		4
	} else {
		1
	}
}

// line_bytes is a line's text, from 0, without its newline or the blanks
// around it.
fn line_bytes(text string, line int) (int, int) {
	mut a := 0
	for _ in 0 .. line {
		k := text.index_after('\n', a) or { return text.len, text.len }
		a = k + 1
	}
	mut b := text.index_after('\n', a) or { text.len }
	for a < b && (text[a] == ` ` || text[a] == `\t`) {
		a++
	}
	for b > a && (text[b - 1] == ` ` || text[b - 1] == `\t` || text[b - 1] == `\r`) {
		b--
	}
	return a, b
}

// at_offset is a finding at a byte, to the end of its line.
fn at_offset(text string, offset int, code string, message string) Diagnostic {
	a := if offset > text.len { text.len } else { offset }
	mut b := text.index_after('\n', a) or { text.len }
	if b > a && text[b - 1] == `\r` {
		b--
	}
	return Diagnostic{
		start:   a
		end:     if b == a && a < text.len { a + 1 } else { b }
		code:    code
		message: message
	}
}

// uri_path is a file URI's path, or none for another scheme: file:///C:/x
// and VS Code's file:///c%3A/x on Windows, file:///x elsewhere.
pub fn uri_path(uri string) ?string {
	if !uri.starts_with('file://') {
		return none
	}
	rest := uri['file://'.len..]
	// file://host/share/x names a host: a UNC path. file:///x has none.
	if !rest.starts_with('/') {
		$if windows {
			return '\\\\' + percent_decode(rest).replace('/', '\\')
		}
		return '//' + percent_decode(rest)
	}
	mut p := percent_decode(rest)
	// file:///C:/x is a drive's path.
	if p.len >= 3 && p[2] == `:` && p[1].is_letter() {
		p = p[1..]
	}
	$if windows {
		return p.replace('/', '\\')
	}
	return p
}

fn percent_decode(s string) string {
	if !s.contains('%') {
		return s
	}
	mut out := []u8{cap: s.len}
	mut i := 0
	for i < s.len {
		if s[i] == `%` && i + 2 < s.len && is_hex(s[i + 1])
			&& is_hex(s[i + 2]) {
			out << u8(hex(s[i + 1]) * 16 + hex(s[i + 2]))
			i += 3
			continue
		}
		out << s[i]
		i++
	}
	return out.bytestr()
}

fn is_hex(c u8) bool {
	return c.is_digit() || (c >= `a` && c <= `f`) || (c >= `A` && c <= `F`)
}

fn hex(c u8) int {
	return if c.is_digit() {
		int(c - `0`)
	} else if c >= `a` {
		int(c - `a`) + 10
	} else {
		int(c - `A`) + 10
	}
}

// file_dir is the directory a document's data directories are relative to:
// its file's, or the working directory's for an unsaved one.
pub fn file_dir(uri string) string {
	p := uri_path(uri) or { return os.getwd() }
	return os.dir(p)
}
