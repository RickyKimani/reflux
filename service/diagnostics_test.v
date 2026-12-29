module service

import columns
import components
import flowsheet
import json2
import os
import reactors

// Diagnostics point at what they mean: a key's value, an expression's place
// inside its string, a missing key's table, a syntax error's byte.

fn checker() Checker {
	mut makers := reactors.makers()
	for kind, maker in columns.makers() {
		makers[kind] = maker
	}
	return Checker{
		db:     components.open(components.data_root(), []string{}) or { panic(err) }
		makers: makers
	}
}

const flowsheets = os.join_path(@VMODROOT, 'testdata', 'flowsheets')

fn read(name string) string {
	return os.read_file(os.join_path(flowsheets, name)) or { panic(err) }
}

// one diagnoses a text that must have one diagnostic, and gives it with the
// text it covers.
fn one(c &Checker, text string) (Diagnostic, string) {
	got := c.diagnose(text, flowsheets)
	assert got.len == 1, '${got}'
	d := got[0]
	assert 0 <= d.start && d.start <= d.end && d.end <= text.len
	return d, text[d.start..d.end]
}

fn test_every_flowsheet_and_reactions_file_is_clean() {
	c := checker()
	mut files := os.walk_ext(flowsheets, '.toml').filter(!it.contains('golden'))
	files << os.walk_ext(os.join_path(@VMODROOT, 'testdata', 'kinetics'), '.toml')
	assert files.len >= 27
	for f in files {
		text := os.read_file(f) or { panic(err) }
		got := c.diagnose(text, os.dir(f))
		assert got.len == 0, '${f}: ${got}'
		// Again with its feeds' flashes kept, twice: the second finds them
		// all (flowsheet's flashes_test.v holds the bits, but for the files
		// whose units only main's makers make, as here).
		kept := flowsheet.new_flashes()
		assert c.diagnose(text, os.dir(f), flashes: kept).len == 0, f
		n := kept.len()
		assert c.diagnose(text, os.dir(f), flashes: kept).len == 0, f
		assert kept.len() == n, f
	}
}

// An open port is marked at its "", in a list or a key of its own, as still
// to do, not wrong, and the file is clean: it loads, so it can be edited
// (M14, the owner's notes of 2026-12-23).
fn test_an_open_port_is_marked_at_its_empty_string() {
	c := checker()
	text := read('reference.toml').replace('format = 1', 'format = 9').replace('in = ["feed", "recycle"]',
		'in = ["feed", ""]').replace('out = "recycle"', 'out = ""').replace('vapour = "flash gas"',
		'vapour = ""') + '\n[unit.extra]\ntype = "mixer"\nin = ["", ""]\nout = ""\n\n[unit.pot]\ntype = "flash_drum"\nin = ""\nout = ["", ""]\nduty = "0 W"\n'
	got := c.check(text, flowsheets, Kept{})
	assert got.clean
	assert got.diagnostics.len == 9, '${got.diagnostics}'
	for d in got.diagnostics {
		assert text[d.start..d.end] == '""', '${d}'
		assert d.severity == .information && d.code == unfinished
	}
	assert got.diagnostics.map(it.message) == [
		'port in2 is open: join it to a stream to solve',
		'port out is open: join it to a stream to solve',
		'port vapour is open: join it to a stream to solve',
		'port in1 is open: join it to a stream to solve',
		'port in2 is open: join it to a stream to solve',
		'port out is open: join it to a stream to solve',
		'port in1 is open: join it to a stream to solve',
		'port vapour is open: join it to a stream to solve',
		'port liquid is open: join it to a stream to solve',
	]
	// Each in its own unit's table: the mixer's list, the pump's out, the
	// second drum's vapour.
	at := got.diagnostics.map(text[..it.start].count('\n') + 1)
	lines := text.split_into_lines()
	assert lines[at[0] - 1].starts_with('in = ["feed", ""]')
	assert lines[at[1] - 1] == 'out = ""'
	assert lines[at[2] - 1] == 'vapour = ""'
	// Two in one list, each at its own "": the first at index 0.
	list := text.index('in = ["", ""]') or { panic('no list') }
	assert got.diagnostics[3].start == list + 6 && got.diagnostics[4].start == list + 10
	assert got.diagnostics[5].start > list
	// And outlets in one list: the drum's liquid, the second.
	outs := text.index('out = ["", ""]') or { panic('no list') }
	assert got.diagnostics[7].start == outs + 7 && got.diagnostics[8].start == outs + 11
}

// What a flowsheet lacks is still to do; what's wrong with it is an error,
// a components list of another kind or with a name in it among them.
fn test_what_a_new_flowsheet_lacks_is_unfinished_not_wrong() {
	c := checker()
	start := '# A new flowsheet.\nformat = 9\n\n[components]\nnames = ["methane"]\n\n[model]\nequation = "PR"\n'
	got := c.check(start, flowsheets, Kept{})
	assert got.clean
	assert got.diagnostics.len == 1, '${got.diagnostics}'
	d := got.diagnostics[0]
	assert d.severity == .information && d.code == unfinished
	assert d.message == 'there is no unit yet: add one to solve'
	assert start[d.start..d.end] == '# A new flowsheet.'
	// No component: it doesn't load, and is marked at the list all the same.
	none_ := c.check(start.replace('["methane"]', '[]'), flowsheets, Kept{})
	assert !none_.clean && none_.loaded == none
	assert none_.diagnostics.len == 1
	e := none_.diagnostics[0]
	assert e.severity == .information && e.code == unfinished
	assert e.message == 'a flowsheet needs at least one component'
	assert start.replace('["methane"]', '[]')[e.start..e.end] == '[]'
	// A feed no unit takes, at its name.
	fed := start + '\n[feed.spare]\nT = "300 K"\nP = "1 bar"\nflow = "1 mol/s"\nmole_fractions = { methane = 1 }\n'
	spare := c.check(fed, flowsheets, Kept{})
	assert spare.clean
	assert spare.diagnostics.len == 2, '${spare.diagnostics}'
	f := spare.diagnostics[1]
	assert f.severity == .information && f.code == unfinished
	assert f.message == 'feed spare goes to no inlet: join it to a unit to solve'
	assert fed[f.start..f.end] == 'spare'
	// Wrong, not unfinished: no such compound, one listed twice, a list that
	// isn't one, no list at all.
	for from, to in {
		'["methane"]':           '["methan"]'
		'names = ["methane"]':   'names = ["methane", "methane"]'
		'= ["methane"]':         '= 5'
		'names = ["methane"]\n': ''
	} {
		w := c.check(start.replace(from, to), flowsheets, Kept{})
		assert !w.clean, to
		assert w.diagnostics.len == 1
		assert w.diagnostics[0].severity == .error, '${to}: ${w.diagnostics[0]}'
		assert w.diagnostics[0].code != unfinished
	}
}

// A file of fits is checked as one: it has no feed or unit and lacks none,
// and what's wrong in it is still found.
fn test_a_file_of_fits_is_checked_as_one() {
	c := checker()
	dir := os.join_path(@VMODROOT, 'testdata', 'm8_fit')
	for name in ['ethylene.toml', 'ethane_propane.toml'] {
		text := os.read_file(os.join_path(dir, name))!
		got := c.check(text, dir, Kept{})
		assert got.diagnostics.len == 0, '${name}: ${got.diagnostics}'
		assert got.clean && got.loaded == none
		bad := c.diagnose(text.replace('parameters = ["', 'parameters = ["no '), dir)
		assert bad.len == 1 && bad[0].severity == .error, name
		assert text.replace('parameters = ["', 'parameters = ["no ')[bad[0].start..bad[0].end].contains('"no ')
	}
	// With a unit or a feed it's a flowsheet, and is told what one lacks.
	text := os.read_file(os.join_path(dir, 'ethane_propane.toml'))!
	for table in ['[unit.a]\ntype = "mixer"\n', '[feed.a]\nT = "300 K"\n'] {
		assert c.diagnose(text + '\n' + table, dir).len == 1, table
	}
}

fn test_a_kept_flash_is_the_flash_in_a_model_of_its_own() {
	// A feed into a unit with a model of its own is read again in that model
	// (M7's D16), and kept under its name: the column's feed, here.
	c := checker()
	// The water fed to the column itself: the mixer a valve.
	mut text := read('methanol_column.toml')
	for from, to in {
		'type = "mixer"\nin = ["crude", "water"]': 'type = "valve"\nin = "crude"\noutlet_P = "1.5 bar"'
		'feeds = { "column feed" = 8 }':           'feeds = { "column feed" = 8, water = 8 }\nwater = "water"'
	} {
		assert text.count(from) == 1, from
		text = text.replace(from, to)
	}
	dir := flowsheets
	params := flowsheet.LoadParams{
		db:     c.db
		dir:    dir
		makers: c.makers
	}
	plain := flowsheet.load_text(text, params)!
	kept := flowsheet.new_flashes()
	for _ in 0 .. 2 {
		l := flowsheet.load_text(text, flowsheet.LoadParams{ ...params, flashes: kept })!
		// The water in the file's model, then again in the column's.
		assert kept.len() == l.sheet.feeds.len + 1, '${kept.len()} kept'
		for k, feed in l.sheet.feeds {
			p := plain.sheet.feeds[k].stream
			assert feed.stream.t == p.t && feed.stream.h == p.h && feed.stream.v == p.v
				&& feed.stream.flows == p.flows, feed.name
		}
	}
}

fn test_a_bad_value_is_marked_at_its_value() {
	c := checker()
	base := read('reference.toml')
	// A unit type misspelt: the value, with the names it may have meant.
	at := base.index('"flash_drum"') or { panic('no drum') }
	text := base[..at] + '"flash_drun"' + base[at + 12..]
	d, covered := one(c, text)
	assert covered == '"flash_drun"', covered
	assert d.message.contains('flash_drum'), d.message
	assert d.code == 'bad_file'
	// A quantity with a unit of the wrong dimension.
	p := base.index('P = "') or { panic('no P') }
	end := base.index_after('"', p + 5) or { panic('') }
	wrong := base[..p] + 'P = "30 K"' + base[end + 1..]
	_, at_p := one(c, wrong)
	assert at_p == '"30 K"', at_p
}

fn test_an_expression_is_marked_at_its_place() {
	c := checker()
	base := read('methanol.toml')
	at := base.index('(T in degC)') or { panic('no conversion') }
	// A name the expression language doesn't know, inside the string.
	text := base[..at] + '(Tx in degC)' + base[at + 11..]
	d, covered := one(c, text)
	assert covered == 'Tx', '${covered}: ${d.message}'
	// Past runes of two and three bytes and an escape (a tab), each one
	// rune of the expression's text, still the name's bytes.
	esc := base[..at] + '(T in degC) − 0·Tz\\t+ 0' + base[at + 11..]
	_, by_escape := one(c, esc)
	assert by_escape == 'Tz', by_escape
}

fn test_a_missing_key_is_marked_at_its_table() {
	c := checker()
	base := read('reference.toml')
	// Drop the feed's T: the feed's name in its header is marked, and the
	// message names the key.
	at := base.index('T = "300 K"') or { panic('no T') }
	text := base[..at] + base[at + 12..]
	d, covered := one(c, text)
	assert covered == 'feed.feed', covered
	assert d.message.starts_with('a feed needs T and P'), d.message
	// A drum with no vapour port: its table, the port named.
	v := base.index('vapour = "gas"\n') or { panic('no vapour') }
	d2, drum := one(c, base[..v] + base[v + 15..])
	assert drum == 'unit.drum', drum
	assert d2.message.starts_with('vapour is missing: give it a stream, or out = [...]'), d2.message
}

fn test_syntax_errors_are_marked_where_they_are() {
	c := checker()
	base := read('reference.toml')
	// The scanner's own: the unclosed string, from its byte to the line's end.
	at := base.index('"flash_drum"') or { panic('no drum') }
	text := base[..at] + '"flash_drum' + base[at + 12..]
	d, covered := one(c, text)
	assert d.code == 'syntax'
	assert covered.starts_with('"flash_drum') && !covered.contains('\n'), covered
	assert d.message == 'a newline inside a string'
	// One the scanner reads and V refuses (an escape V doesn't know): V's line.
	bad := base[..at] + '"flash\\drum"' + base[at + 12..]
	_, line := one(c, bad)
	assert line.contains('flash\\drum'), line
	// A reactions file with a reaction that doesn't balance: its equation.
	kin := os.read_file(os.join_path(@VMODROOT, 'testdata', 'kinetics', 'xu_froment.toml')) or {
		panic(err)
	}
	eq := kin.index('"CH4 + H2O = CO + 3 H2"') or { panic('no equation') }
	unbalanced := kin[..eq] + '"CH4 + H2O = CO + 2 H2"' + kin[eq + 23..]
	_, at_eq := one(c, unbalanced)
	assert at_eq == '"CH4 + H2O = CO + 2 H2"', at_eq
}

// A file of reactions is read as `reflux kinetics` reads one, until it has a
// table that only a flowsheet has.
fn test_a_reactions_file_has_no_flowsheets_table() {
	reaction := '[reaction.r]\nequation = "CO + H2O = CO2 + H2"\n'
	assert is_reactions_file(scan(reaction)!)
	assert !is_reactions_file(scan('[components]\nnames = ["water"]\n')!)
	for table in ['model', 'unit.a', 'feed.a', 'spec.a', 'study.a', 'optimize.a', 'reconcile.a',
		'controller.a', 'dynamic.a', 'fit.a', 'solver'] {
		assert !is_reactions_file(scan(reaction + '\n[${table}]\n')!), table
	}
}

fn test_lines_and_uris() {
	a, b := line_bytes('a\n  b = 1  \r\nc', 1)
	assert 'a\n  b = 1  \r\nc'[a..b] == 'b = 1'
	x, y := line_bytes('a', 5)
	assert x == 1 && y == 1
	$if windows {
		assert uri_path('file:///c%3A/Users/x%20y/a.toml') or { '' } == 'c:\\Users\\x y\\a.toml'
		assert uri_path('file:///C:/a.toml') or { '' } == 'C:\\a.toml'
		assert uri_path('file://server/share/a.toml') or { '' } == '\\\\server\\share\\a.toml'
	} $else {
		assert uri_path('file:///home/x%20y/a.toml') or { '' } == '/home/x y/a.toml'
	}
	assert uri_path('untitled:Untitled-1') == none
	assert percent_decode('%zz%4') == '%zz%4'
	_ = flowsheet.version()
}

// Diagnostics published as LSP's textDocument/publishDiagnostics (step 2): at
// open and at each change, at the document's version, each range in the
// session's encoding; nothing once it's closed.

fn checking(encodings string) (&Server, &Recorder) {
	c := checker()
	mut rec := &Recorder{}
	mut s := new_server(mut rec,
		diagnose: true
		makers:   c.makers
		db:       c.db
	)
	said(mut s, rec, '{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"capabilities":{"general":{"positionEncodings":${encodings}}}}}')
	return s, rec
}

// The component data is read once the client says it's initialized, before
// any document is open (step 17), by a session that checks; a session that
// doesn't (the protocol's tests) never reads it.
fn test_the_data_is_read_once_the_client_is_initialized() {
	for diagnose in [true, false] {
		mut rec := &Recorder{}
		mut s := new_server(mut rec, diagnose: diagnose)
		said(mut s, rec, '{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"capabilities":{}}}')
		assert s.db == none
		assert said(mut s, rec, '{"jsonrpc":"2.0","method":"initialized","params":{}}').len == 0
		assert (s.db != none) == diagnose
	}
}

// said sends a message and gives what it was answered, each one line.
fn said(mut s Server, rec &Recorder, text string) []map[string]json2.Any {
	n := rec.messages.len
	s.handle(text)
	mut out := []map[string]json2.Any{}
	for m in rec.messages[n..] {
		assert m.ends_with('\n') && m.count('\n') == 1, m
		out << (json2.decode[json2.Any](m) or { panic('not JSON: ${m}') }).as_map()
	}
	return out
}

// published is the one publishDiagnostics notification a message gave.
fn published(mut s Server, rec &Recorder, text string) map[string]json2.Any {
	got := said(mut s, rec, text)
	assert got.len == 1, '${text}: ${got}'
	assert (got[0]['method'] or { json2.Any('') }).str() == 'textDocument/publishDiagnostics'
	return (got[0]['params'] or { json2.Any(json2.null) }).as_map()
}

fn diagnostics_of(p map[string]json2.Any) []json2.Any {
	return (p['diagnostics'] or { json2.Any([]json2.Any{}) }).as_array()
}

fn open_message(uri string, text string) string {
	return '{"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":${str_json(uri)},"version":1,"text":${str_json(text)}}}}'
}

fn test_diagnostics_follow_the_text() {
	mut s, rec := checking('["utf-16"]')
	uri := 'file:///' + os.join_path(flowsheets, 'reference.toml').replace('\\', '/').trim_left('/')
	text := read('reference.toml')
	clean := published(mut s, rec, open_message(uri, text))
	assert (clean['uri'] or { json2.Any('') }).str() == uri
	assert (clean['version'] or { json2.Any(0) }).int() == 1
	assert diagnostics_of(clean).len == 0
	// A unit type misspelt, by an edit: its value, on its line.
	at := text.index('"flash_drum"') or { panic('no drum') }
	before := text[..at]
	line := before.count('\n')
	col := at - (before.last_index('\n') or { -1 }) - 1
	edit := '{"range":{"start":{"line":${line},"character":${col + 9}},"end":{"line":${line},"character":${col + 10}}},"text":"n"}'
	bad := published(mut s, rec, '{"jsonrpc":"2.0","method":"textDocument/didChange","params":{"textDocument":{"uri":${str_json(uri)},"version":2},"contentChanges":[${edit}]}}')
	assert (bad['version'] or { json2.Any(0) }).int() == 2
	found := diagnostics_of(bad)
	assert found.len == 1, '${found}'
	d := found[0].as_map()
	assert (d['source'] or { json2.Any('') }).str() == 'reflux'
	assert (d['severity'] or { json2.Any(0) }).int() == 1
	assert (d['code'] or { json2.Any('') }).str() == 'bad_file'
	assert (d['message'] or { json2.Any('') }).str().contains('flash_drum')
	r := (d['range'] or { json2.Any(json2.null) }).as_map()
	start := (r['start'] or { json2.Any(json2.null) }).as_map()
	end := (r['end'] or { json2.Any(json2.null) }).as_map()
	assert (start['line'] or { json2.Any(0) }).int() == line
	assert (start['character'] or { json2.Any(0) }).int() == col
	assert (end['character'] or { json2.Any(0) }).int() == col + 12
	// Mended, then closed: nothing left shown.
	mended := published(mut s, rec, '{"jsonrpc":"2.0","method":"textDocument/didChange","params":{"textDocument":{"uri":${str_json(uri)},"version":3},"contentChanges":[{"text":${str_json(text)}}]}}')
	assert diagnostics_of(mended).len == 0
	closed := published(mut s, rec, '{"jsonrpc":"2.0","method":"textDocument/didClose","params":{"textDocument":{"uri":${str_json(uri)}}}}')
	assert diagnostics_of(closed).len == 0 && 'version' !in closed
	assert uri !in s.flashes
}

fn test_ranges_are_in_the_sessions_encoding() {
	// A syntax error after a 😀 on its line: two UTF-16 units, four bytes.
	text := 'format = 1\nx = "😀" y\n'
	got := checker().diagnose(text, '')
	assert got.len == 1, '${got}'
	start := got[0].start
	line_start := text.index('\n') or { panic('') } + 1
	assert start > line_start + 9, '${start}'
	before := text[line_start..start]
	mut units := 0
	for r in before.runes() {
		units += if r > 0xffff { 2 } else { 1 }
	}
	for encodings, want in {
		'["utf-16"]':         units
		'["utf-8"]':          before.len
		'["utf-32","utf-8"]': before.len
	} {
		mut s, rec := checking(encodings)
		found := diagnostics_of(published(mut s, rec, open_message('file:///x.toml', text)))
		assert found.len == 1
		r := (found[0].as_map()['range'] or { json2.Any(json2.null) }).as_map()
		p := (r['start'] or { json2.Any(json2.null) }).as_map()
		assert (p['line'] or { json2.Any(0) }).int() == 1
		assert (p['character'] or { json2.Any(0) }).int() == want, encodings
	}
}
