module service

import json2

// The server's lifecycle and documents, through handle, as a client would
// drive it: every reply read back as JSON and checked by its fields.

fn session() (&Server, &Recorder) {
	mut rec := &Recorder{}
	mut s := new_server(mut rec)
	return s, rec
}

// replies decodes what was written since `from`.
fn replies(rec &Recorder, from int) []map[string]json2.Any {
	mut out := []map[string]json2.Any{}
	for m in rec.messages[from..] {
		assert m.ends_with('\n') && m.count('\n') == 1, 'one line a message: ${m}'
		out << (json2.decode[json2.Any](m) or { panic('not JSON: ${m}') }).as_map()
	}
	return out
}

// ask sends one message and returns the one reply it must get.
fn ask(mut s Server, rec &Recorder, text string) map[string]json2.Any {
	n := rec.messages.len
	s.handle(text)
	got := replies(rec, n)
	assert got.len == 1, '${text}: ${got}'
	assert got[0]['jsonrpc'] or { json2.Any('') }.str() == '2.0'
	return got[0]
}

fn code_of(r map[string]json2.Any) int {
	e := r['error'] or { return 0 }
	return (e.as_map()['code'] or { json2.Any(0) }).int()
}

fn message_of(r map[string]json2.Any) string {
	e := r['error'] or { return '' }
	return (e.as_map()['message'] or { json2.Any('') }).str()
}

fn init(mut s Server, rec &Recorder) {
	r := ask(mut s, rec, '{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"capabilities":{}}}')
	assert 'result' in r
}

fn test_initialize_comes_first_and_once() {
	mut s, rec := session()
	before := ask(mut s, rec, '{"jsonrpc":"2.0","id":1,"method":"shutdown"}')
	assert code_of(before) == server_not_initialized
	assert (before['id'] or { json2.Any(0) }).int() == 1
	// A method the server doesn't list is unknown even before initialize:
	// only what methods lists is answered (D19, step 6).
	unknown := ask(mut s, rec, '{"jsonrpc":"2.0","id":7,"method":"reflux/slove"}')
	assert code_of(unknown) == method_not_found
	assert message_of(unknown).contains('did you mean reflux/solve'), message_of(unknown)
	// A notification before initialize is dropped, unanswered.
	s.handle('{"jsonrpc":"2.0","method":"textDocument/didOpen","params":{}}')
	assert rec.messages.len == 2
	r := ask(mut s, rec, '{"jsonrpc":"2.0","id":"a","method":"initialize","params":{"capabilities":{"general":{"positionEncodings":["utf-16","utf-8"]}}}}')
	assert (r['id'] or { json2.Any('') }).str() == 'a'
	res := (r['result'] or { json2.Any(json2.null) }).as_map()
	caps := (res['capabilities'] or { json2.Any(json2.null) }).as_map()
	assert (caps['positionEncoding'] or { json2.Any('') }).str() == 'utf-8', 'utf-8 when offered'
	sync_ := (caps['textDocumentSync'] or { json2.Any(json2.null) }).as_map()
	assert (sync_['change'] or { json2.Any(0) }).int() == 2
	info := (res['serverInfo'] or { json2.Any(json2.null) }).as_map()
	assert (info['name'] or { json2.Any('') }).str() == 'reflux'
	again := ask(mut s, rec, '{"jsonrpc":"2.0","id":2,"method":"initialize","params":{}}')
	assert code_of(again) == invalid_request
	// Without the offer, UTF-16.
	mut t, trec := session()
	r2 := ask(mut t, trec, '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}')
	assert r2.str().contains('utf-16')
}

fn test_every_bad_message_gets_its_error_and_its_id_when_readable() {
	mut s, rec := session()
	init(mut s, rec)
	cases := {
		'{':                                                    parse_error
		'nonsense':                                             parse_error
		'[{"jsonrpc":"2.0","id":1,"method":"shutdown"}]':       invalid_request
		'"a string"':                                           invalid_request
		'{"jsonrpc":"2.0","id":{},"method":"x"}':               invalid_request
		'{"jsonrpc":"1.0","id":7,"method":"x"}':                invalid_request
		'{"id":7,"method":"x"}':                                invalid_request
		'{"jsonrpc":"2.0","id":7}':                             invalid_request
		'{"jsonrpc":"2.0","id":7,"method":3}':                  invalid_request
		'{"jsonrpc":"2.0","id":7,"method":"x","params":3}':     invalid_request
		'{"jsonrpc":"2.0","id":7,"method":"shutdwn"}':          method_not_found
		'{"jsonrpc":"2.0","id":"7","method":"reflux/nothing"}': method_not_found
	}
	for text, code in cases {
		r := ask(mut s, rec, text)
		assert code_of(r) == code, '${text}: ${r}'
		id := r['id'] or { json2.Any(json2.null) }
		if text.contains('"id":7') {
			assert id.int() == 7, text
		} else if text.contains('"id":"7"') {
			assert id.str() == '7', text
		} else {
			assert id is json2.Null, text
		}
	}
	// A lone surrogate is JSON, but json2 refuses it (step 1's probe): a parse
	// error, its reason one plain line, no terminal colours in it.
	lone := ask(mut s, rec, '{"jsonrpc":"2.0","id":7,"method":"x","params":{"s":"\\ud800"}}')
	assert code_of(lone) == method_not_found
	assert !message_of(lone).contains('\x1b') && !message_of(lone).contains('\n'), message_of(lone)
	hinted := ask(mut s, rec, '{"jsonrpc":"2.0","id":8,"method":"shutdwn"}')
	assert message_of(hinted).contains('did you mean shutdown'), message_of(hinted)
	deep := '{"jsonrpc":"2.0","id":9,"method":"x","params":' + '['.repeat(100) + ']'.repeat(100) +
		'}'
	assert code_of(ask(mut s, rec, deep)) == invalid_request
	// An id of 2^53 and more, or fractional, is echoed as JSON reads it back.
	big := ask(mut s, rec, '{"jsonrpc":"2.0","id":12345678901,"method":"x"}')
	assert (big['id'] or { json2.Any(0) }).i64() == 12345678901
}

fn test_unknown_notifications_are_ignored_and_bad_ones_logged() {
	mut s, rec := session()
	init(mut s, rec)
	n := rec.messages.len
	s.handle('{"jsonrpc":"2.0","method":"$/setTrace","params":{"value":"off"}}')
	s.handle('{"jsonrpc":"2.0","method":"initialized","params":{}}')
	s.handle('{"jsonrpc":"2.0","method":"$/cancelRequest","params":{"id":4}}')
	assert rec.messages.len == n
	s.handle('{"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":"f"}}}')
	logged := replies(rec, n)
	assert logged.len == 1
	assert (logged[0]['method'] or { json2.Any('') }).str() == 'window/logMessage'
	assert logged[0].str().contains('textDocument.version is missing')
}

fn test_documents_open_change_and_close_by_version() {
	mut s, rec := session()
	init(mut s, rec)
	s.handle('{"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":"file:///a.toml","languageId":"toml","version":1,"text":"format = 1\\n"}}}')
	assert (s.document('file:///a.toml') or { panic('not open') }).text == 'format = 1\n'
	s.handle('{"jsonrpc":"2.0","method":"textDocument/didChange","params":{"textDocument":{"uri":"file:///a.toml","version":2},"contentChanges":[{"range":{"start":{"line":0,"character":9},"end":{"line":0,"character":10}},"text":"2"},{"text":"whole\\n"},{"range":{"start":{"line":1,"character":0},"end":{"line":1,"character":0}},"text":"é"}]}}')
	d := s.document('file:///a.toml') or { panic('not open') }
	assert d.text == 'whole\né' && d.version == 2
	n := rec.messages.len
	// A stale version, a document not open, a change with no text: logged,
	// and the document stays as it was.
	s.handle('{"jsonrpc":"2.0","method":"textDocument/didChange","params":{"textDocument":{"uri":"file:///a.toml","version":2},"contentChanges":[{"text":"x"}]}}')
	s.handle('{"jsonrpc":"2.0","method":"textDocument/didChange","params":{"textDocument":{"uri":"file:///b.toml","version":5},"contentChanges":[]}}')
	s.handle('{"jsonrpc":"2.0","method":"textDocument/didChange","params":{"textDocument":{"uri":"file:///a.toml","version":3},"contentChanges":[{"range":{"start":{"line":0,"character":0},"end":{"line":0,"character":1}}}]}}')
	logs := replies(rec, n)
	assert logs.len == 3
	assert logs[0].str().contains('is not after 2')
	assert logs[1].str().contains('is not open')
	assert logs[2].str().contains('contentChanges[0].text is missing')
	assert (s.document('file:///a.toml') or { panic('') }).text == 'whole\né'
	s.handle('{"jsonrpc":"2.0","method":"textDocument/didClose","params":{"textDocument":{"uri":"file:///a.toml"}}}')
	assert s.document('file:///a.toml') == none
}

fn test_shutdown_then_exit() {
	mut s, rec := session()
	init(mut s, rec)
	r := ask(mut s, rec, '{"jsonrpc":"2.0","id":3,"method":"shutdown"}')
	assert (r['result'] or { json2.Any(0) }) is json2.Null
	after := ask(mut s, rec, '{"jsonrpc":"2.0","id":4,"method":"shutdown"}')
	assert code_of(after) == invalid_request
	s.handle('{"jsonrpc":"2.0","method":"exit"}')
	assert s.exited && s.exit_code == 0
	mut t, trec := session()
	init(mut t, trec)
	t.handle('{"jsonrpc":"2.0","method":"exit"}')
	assert t.exited && t.exit_code == 1, 'exit without shutdown'
}

fn test_lsp_framing_goes_out_with_its_length() {
	mut rec := &Recorder{}
	mut s := new_server(mut rec, framing: .lsp)
	s.receive(Framed{
		error: 'no Content-Length'
	})
	m := rec.messages[0]
	body := m.all_after('\r\n\r\n')
	assert m.starts_with('Content-Length: ${body.len}\r\n\r\n')
	assert body.contains('"code":-32700') && body.contains('"id":null')
}

fn test_the_edges_of_params_and_ids() {
	mut s, rec := session()
	init(mut s, rec)
	batch := ask(mut s, rec, '[{"jsonrpc":"2.0","id":1,"method":"shutdown"}]')
	assert message_of(batch).contains('batch'), message_of(batch)
	// Sibling arrays don't nest: a hundred of them are a depth of 3.
	siblings := '{"jsonrpc":"2.0","id":5,"method":"x","params":[' + '[],'.repeat(99) + '[]]}'
	assert code_of(ask(mut s, rec, siblings)) == method_not_found
	n := rec.messages.len
	// An explicit null is a key missing; 2^31 is no int, written either way.
	s.handle('{"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":null}}')
	s.handle('{"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":"f","version":2147483648.0,"text":""}}}')
	s.handle('{"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":"f","version":2147483647.0,"text":""}}}')
	logs := replies(rec, n)
	assert logs.len == 2
	assert logs[0].str().contains('textDocument is missing'), logs[0].str()
	assert logs[1].str().contains('textDocument.version must be an integer')
	assert (s.document('f') or { panic('not open') }).version == 2147483647
	// Logged as errors, type 1.
	assert rec.messages[n].contains('"type":1,')
	// Closing what isn't open is logged.
	m := rec.messages.len
	s.handle('{"jsonrpc":"2.0","method":"textDocument/didClose","params":{"textDocument":{"uri":"g"}}}')
	assert replies(rec, m).len == 1 && rec.messages[m].contains('g is not open')
	// A fractional id goes back as it came.
	frac := ask(mut s, rec, '{"jsonrpc":"2.0","id":1.5,"method":"x"}')
	assert (frac['id'] or { json2.Any(0) }).f64() == 1.5
}

fn test_utf8_positions_when_offered_alone_or_not() {
	mut s, rec := session()
	ask(mut s, rec, '{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"capabilities":{"general":{"positionEncodings":["utf-8"]}}}}')
	s.handle('{"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":"u","version":1,"text":"é=1"}}}')
	// In UTF-8, character 2 is after é's two bytes.
	s.handle('{"jsonrpc":"2.0","method":"textDocument/didChange","params":{"textDocument":{"uri":"u","version":2},"contentChanges":[{"range":{"start":{"line":0,"character":2},"end":{"line":0,"character":3}},"text":":"}]}}')
	assert (s.document('u') or { panic('') }).text == 'é:1'
	// Offered UTF-16 alone, it's UTF-16.
	mut t, trec := session()
	r := ask(mut t, trec, '{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"capabilities":{"general":{"positionEncodings":["utf-16"]}}}}')
	assert r.str().contains('utf-16') && !r.str().contains('utf-8')
}

fn test_plain_takes_out_colours_and_lines() {
	assert plain('a\x1b[31mb\x1b[0m\n  c\r\td') == 'ab c d'
	assert plain('\x1b[') == ''
}
