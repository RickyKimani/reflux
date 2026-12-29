// Script parity (M14's D19, criterion 2): every action in ui/parity.json
// run through the service and through its twin. A run's answer holds the
// command's --json, its whitespace outside strings dropped, byte for byte;
// an edit's twin is its text, so the edited document the service solves is
// the edited file the command line solves. Every method the service knows
// and every edit operation is in the table, and in docs/service.md.
module main

import json2
import os
import service

const parity_root = @VMODROOT
const parity_table = os.join_path(parity_root, 'ui', 'parity.json')
const parity_scratch = os.join_path(os.vtmp_dir(), 'reflux_parity_test')

// Parity is one service session, its requests numbered.
struct Parity {
mut:
	s    &service.Server
	rec  &service.Recorder
	next int = 1
}

fn new_parity() Parity {
	mut rec := &service.Recorder{}
	mut s := service.new_server(mut rec, makers: unit_makers(), tools: ServeTools{})
	// UTF-8 positions, so an edit's character is its byte in the line.
	s.handle('{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"capabilities":{"general":{"positionEncodings":["utf-8"]}}}}')
	return Parity{
		s:   s
		rec: rec
	}
}

// ask sends a request and returns its id.
fn (mut p Parity) ask(method string, params string) int {
	id := p.next
	p.next++
	p.s.handle('{"jsonrpc":"2.0","id":${id},"method":"${method}","params":${params}}')
	return id
}

// answer is the response to id, as the service wrote it, once every run
// asked for is answered.
fn (mut p Parity) answer(id int) string {
	p.s.drain()
	head := '{"jsonrpc":"2.0","id":${id},'
	for m in p.rec.messages {
		if m.starts_with(head) {
			return m.trim_right('\n')
		}
	}
	panic('no answer to ${id}')
}

fn (mut p Parity) open(uri string, version int, text string) {
	method := if version == 1 { 'didOpen' } else { 'didChange' }
	body := if version == 1 {
		'{"textDocument":{"uri":${json2.encode(uri)},"version":1,"text":${json2.encode(text)}}}'
	} else {
		'{"textDocument":{"uri":${json2.encode(uri)},"version":${version}},"contentChanges":[{"text":${json2.encode(text)}}]}'
	}
	p.s.handle('{"jsonrpc":"2.0","method":"textDocument/${method}","params":${body}}')
}

fn uri_for(path string) string {
	return 'file:///' + path.replace('\\', '/').trim_left('/')
}

// command runs the command line in process with --json, and returns what
// it wrote there.
fn command_json(args []string, out string) string {
	os.rm(out) or {}
	mut c := Console{}
	mut all := args.clone()
	all << ['--json', out]
	code := run(all, mut c)
	return os.read_file(out) or {
		panic('reflux ${args.join(' ')} wrote no JSON (exit ${code}): ${c.err.str()}')
	}
}

// command_csv runs the command line in process with --csv, and returns
// what it wrote there, or none where it wrote nothing (a failed solve).
fn command_csv(args []string, out string) ?string {
	os.rm(out) or {}
	mut c := Console{}
	mut all := args.clone()
	all << ['--csv', out]
	run(all, mut c)
	return os.read_file(out) or { return none }
}

// csv_of is a run's answer's CSV, or none where it's null.
fn csv_of(answer string) ?string {
	doc := json2.decode[json2.Any](answer) or { panic(answer#[..200]) }
	result := doc.as_map()['result'] or { panic(answer#[..200]) }
	csv := result.as_map()['csv'] or { panic('no csv in ${answer#[..200]}') }
	if csv is json2.Null {
		return none
	}
	return csv.str()
}

fn filled(args []json2.Any, file string) []string {
	return args.map(it.str().replace('{file}', file))
}

// params is a run's params: its own, with the document's, if it has one.
fn params_with(own json2.Any, uri string) string {
	mut m := own.as_map().clone()
	if uri != '' {
		m['textDocument'] = json2.Any({
			'uri': json2.Any(uri)
		})
	}
	return json2.Any(m).json_str()
}

// goldens are the flowsheets with golden reports, by name.
fn goldens() []string {
	top := os.join_path(parity_root, 'testdata', 'flowsheets', 'golden')
	mut names := []string{}
	for dir in [top, os.join_path(top, 'reactors'), os.join_path(top, 'columns')] {
		for f in os.ls(dir) or { [] } {
			if f.ends_with('.json') {
				names << f.all_before_last('.json')
			}
		}
	}
	names.sort()
	return names.map('testdata/flowsheets/${it}.toml')
}

fn files_of(on json2.Any) []string {
	if on is string {
		return if on == 'goldens' { goldens() } else { [] }
	}
	return on.as_array().map(it.str())
}

fn parity_rows() map[string]json2.Any {
	return json2.decode[json2.Any](os.read_file(parity_table) or { panic(err) }) or { panic(err) }.as_map()
}

// lines' starts, to turn an LSP position in UTF-8 into a byte offset.
fn offset_of(text string, pos json2.Any) int {
	line := pos.as_map()['line'] or { panic('no line') }.int()
	ch := pos.as_map()['character'] or { panic('no character') }.int()
	mut at := 0
	for _ in 0 .. line {
		at = text.index_after('\n', at) or { panic('line ${line} past the text') } + 1
	}
	return at + ch
}

// edited is text with an edit's answer applied, its edits sorted and apart.
fn edited(text string, answer string) string {
	got := json2.decode[json2.Any](answer) or { panic(err) }.as_map()
	result := got['result'] or { panic('the edit was refused: ${answer}') }
	mut edits := []service.TextEdit{}
	for e in (result.as_map()['edits'] or { panic('no edits') }).as_array() {
		r := e.as_map()['range'] or { panic('no range') }.as_map()
		edits << service.TextEdit{
			start: offset_of(text, r['start'] or { panic('no start') })
			end:   offset_of(text, r['end'] or { panic('no end') })
			text:  (e.as_map()['newText'] or { panic('no newText') }).str()
		}
	}
	assert edits.len > 0, answer
	return service.apply_edits(text, edits)
}

fn test_every_method_and_operation_has_its_row() {
	t := parity_rows()
	mut listed := map[string]string{}
	for part in ['actions', 'reads', 'protocol'] {
		for row in (t[part] or { panic('no ${part}') }).as_array() {
			m := (row.as_map()['method'] or { panic('a row with no method') }).str()
			assert m in service.methods, '${part}: ${m} is not a method of the service'
			if m in listed && part != 'actions' {
				assert false, '${m} is listed twice'
			}
			listed[m] = part
		}
	}
	for m in service.methods {
		assert m in listed, '${m} has no row in ui/parity.json: an action with its twin, a read or the protocol'
	}
	// Every run method is an action, never a read. The reads change nothing
	// and answer what the application shows: the basis's, the values', the
	// diagram's (M14 step 12: its units, ports and layout) and what the forms
	// for specs, studies and the rest ask (M15 step 4, M13 step 17).
	for m in service.methods.filter(it.starts_with('reflux/')) {
		if m !in ['reflux/compounds', 'reflux/model', 'reflux/reaction', 'reflux/values',
			'reflux/flowsheet', 'reflux/inputs', 'reflux/variables', 'reflux/flows', 'reflux/expression'] {
			assert listed[m] == 'actions', '${m} runs or edits: it needs a twin'
		}
	}
	mut ops := map[string]bool{}
	for row in (t['actions'] or { panic('') }).as_array() {
		r := row.as_map()
		action := (r['action'] or { panic('a row with no action') }).str()
		assert action != ''
		twin := (r['command'] or { json2.Any([]json2.Any{}) }).as_array()
		assert twin.len > 0, '${action}: no twin on the command line'
		if (r['method'] or { panic('') }).str() == 'reflux/edit' {
			assert (r['twin'] or { json2.Any('') }).str() == 'text', "${action}: an edit's twin is its text"
			for op in (r['operations'] or { panic('${action}: no operations') }).as_array() {
				name := (op.as_map()['op'] or { panic('') }).str()
				assert name in service.operations, '${action}: ${name} is not an operation of reflux/edit'
				ops[name] = true
			}
		}
		assert files_of(r['on'] or { panic('${action}: on') }).len > 0
			|| (r['on'] or { panic('') }).str() == 'none', '${action}: on names no file'
	}
	for op in service.operations {
		assert op in ops, "reflux/edit's ${op} has no action in ui/parity.json"
	}
	assert goldens().len == 19
}

fn test_every_method_is_documented() {
	doc := os.read_file(os.join_path(parity_root, 'docs', 'service.md'))!
	for m in service.methods {
		assert doc.contains('### `${m}`'), 'docs/service.md has no ### `${m}`'
	}
	for op in service.operations {
		assert doc.contains('#### `${op}`'), 'docs/service.md has no #### `${op}`'
	}
}

fn test_each_run_is_its_command_byte_for_byte() {
	os.mkdir_all(parity_scratch)!
	out := os.join_path(parity_scratch, 'run.json')
	out_csv := os.join_path(parity_scratch, 'run.csv')
	mut p := new_parity()
	mut runs := 0
	mut csvs := 0
	for row in (parity_rows()['actions'] or { panic('') }).as_array() {
		r := row.as_map()
		method := (r['method'] or { panic('') }).str()
		if method == 'reflux/edit' {
			continue
		}
		action := (r['action'] or { panic('') }).str()
		own := r['params'] or { json2.Any(map[string]json2.Any{}) }
		args := (r['command'] or { panic('') }).as_array()
		on := r['on'] or { panic('') }
		mut files := files_of(on)
		if on is string && on == 'none' {
			files = ['']
		}
		for f in files {
			mut uri, mut file := '', ''
			if f != '' {
				path := os.join_path(parity_root, ...f.split('/'))
				uri = uri_for(path)
				file = service.uri_path(uri) or { panic(uri) }
				p.open(uri, 1, os.read_file(path)!)
			}
			id := p.ask(method, params_with(own, uri))
			got := p.answer(id)
			want := command_json(filled(args, file), out)
			head := '{"jsonrpc":"2.0","id":${id},"result":{"report":${service.compact(want)},"tables":['
			assert got.starts_with(head), '${action} on ${f}: the service answered\n${got#[..400]}\nand the command wrote\n${service.compact(want)#[..400]}'
			runs++
			// Its CSV is the command's --csv, where the command takes one.
			command := filled(args, file)
			if command[0] in ['solve', 'study', 'optimize', 'reconcile', 'dynamic', 'fit'] {
				want_csv := command_csv(command, out_csv)
				if text := csv_of(got) {
					wrote := want_csv or { '(none)' }
					assert text == wrote, '${action} on ${f}: the CSV'
					csvs++
				} else if wrote := want_csv {
					assert false, '${action} on ${f}: the command wrote a CSV, ${wrote#[..80]}'
				}
			} else if text := csv_of(got) {
				assert false, '${action} on ${f}: a CSV with no twin, ${text#[..80]}'
			}
		}
	}
	// Every golden solved, the study, both optimisations, both reconciliations, the
	// run through time and the three fits.
	assert csvs == 19 + 1 + 2 + 2 + 1 + 3, 'csvs ${csvs}'
	// The goldens' solves, and the study's, optimisations', reconciliations', run's,
	// fits', envelopes', diagrams', water's, kinetics' and rates' (the table's rows).
	assert runs == 19 + 22
}

fn test_each_edit_is_its_text_byte_for_byte() {
	os.mkdir_all(parity_scratch)!
	out := os.join_path(parity_scratch, 'edit.json')
	mut edits, mut runs := 0, 0
	for row in (parity_rows()['actions'] or { panic('') }).as_array() {
		r := row.as_map()
		if (r['method'] or { panic('') }).str() != 'reflux/edit' {
			continue
		}
		action := (r['action'] or { panic('') }).str()
		ops := (r['operations'] or { panic('') }).json_str()
		args := (r['command'] or { panic('') }).as_array()
		for f in files_of(r['on'] or { panic('') }) {
			// A copy, so the file the command line reads is the edited one.
			path := os.join_path(parity_scratch, os.file_name(f))
			before := os.read_file(os.join_path(parity_root, ...f.split('/')))!
			os.write_file(path, before)!
			uri := uri_for(path)
			file := service.uri_path(uri) or { panic(uri) }
			// A session a file: an edit's state is its document's alone.
			mut p := new_parity()
			p.open(uri, 1, before)
			id := p.ask('reflux/edit', '{"textDocument":{"uri":${json2.encode(uri)},"version":1},"operations":${ops}}')
			after := edited(before, p.answer(id))
			assert after != before, action
			p.open(uri, 2, after)
			os.write_file(path, after)!
			solve := p.ask('reflux/solve', '{"textDocument":{"uri":${json2.encode(uri)}}}')
			got := p.answer(solve)
			want := command_json(filled(args, file), out)
			head := '{"jsonrpc":"2.0","id":${solve},"result":{"report":${service.compact(want)},"tables":['
			assert got.starts_with(head), '${action} on ${f}: the service answered\n${got#[..400]}\nand the command wrote\n${service.compact(want)#[..400]}'
			// And it solved: an edit's twin is a flowsheet, not a failure.
			assert got.contains('"status":"solved"'), '${action}: ${got#[..400]}'
			edits++
			// A study or whatever else it wrote runs as the command runs it.
			run := (r['run'] or { continue }).as_map()
			ran := p.ask((run['method'] or { panic(action) }).str(), params_with(run['params'] or {
				panic(action)
			}, uri))
			run_got := p.answer(ran)
			run_want := command_json(filled((run['command'] or { panic(action) }).as_array(),
				file), out)
			run_head := '{"jsonrpc":"2.0","id":${ran},"result":{"report":${service.compact(run_want)},"tables":['
			assert run_got.starts_with(run_head), '${action} on ${f}, run: the service answered\n${run_got#[..400]}\nand the command wrote\n${service.compact(run_want)#[..400]}'
			assert ['ran', 'optimal', 'agree', 'finished'].any(run_got.contains('"status":"${it}"')), '${action}, run: ${run_got#[..400]}'
			runs++
		}
	}
	assert edits == 32 && runs == 11
}
