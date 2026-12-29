module service

import components
import flowsheet
import json2
import os
import quantity
import sync

// The server: `reflux serve`'s state and its dispatch (M14 step 1). It
// reads messages, answers requests, and keeps the open documents. What it
// writes goes through one Sink, behind a lock, since the worker writes too
// (step 5): a run's progress and its answer.

// Writer is where framed messages go: stdout when serving, a recorder in
// the tests.
pub interface Writer {
mut:
	write(text string)
}

// Stdout writes to fd 1, all of each message or nothing more.
pub struct Stdout {}

// write writes one framed message to stdout.
pub fn (mut o Stdout) write(text string) {
	os.fd_write(1, text)
}

// Recorder keeps what's written, for the tests.
@[heap]
pub struct Recorder {
pub mut:
	messages []string
}

// write keeps one framed message.
pub fn (mut r Recorder) write(text string) {
	r.messages << text
}

@[heap]
struct Sink {
mut:
	mu      &sync.Mutex = sync.new_mutex()
	w       Writer
	framing Framing
}

fn (mut k Sink) send(text string) {
	k.mu.lock()
	k.w.write(frame(k.framing, text))
	k.mu.unlock()
}

@[params]
pub struct ServerParams {
pub:
	framing Framing
	// diagnose says whether an open document's text is checked and its
	// diagnostics published at each change (step 2): reflux serve's, not
	// the protocol's tests'.
	diagnose bool
	// makers are the unit types main has beyond flowsheet's (M4's D1).
	makers map[string]flowsheet.Maker
	// db is the component data, if the caller has it open; else it's opened
	// once a session, when the client says it's initialized (or at the first
	// check, if it says nothing).
	db ?components.Database
	// tools are main's runs: envelopes, binary diagrams, steam tables and
	// kinetics checks (step 5).
	tools Tools = NoTools{}
}

// Server is one session's state.
@[heap]
pub struct Server {
mut:
	out         &Sink
	docs        map[string]Document
	encoding    Encoding = .utf16
	initialized bool
	shut_down   bool
	diagnosing  bool
	makers      map[string]flowsheet.Maker
	db          ?components.Database
	// flashes are each open document's feeds' flashes, kept between its
	// checks (step 2).
	flashes map[string]&flowsheet.Flashes
	// states are each open document's last check (M14 step 3).
	states map[string]&State
	// units are the session's unit set, for what it shows (D12).
	units UnitSet
	// compounds are the data root's, for reflux/compounds, read once.
	compounds []Compound
	// good_values are each open document's last values that parsed, for
	// reflux/values while its text doesn't (step 8).
	good_values map[string]string
	// The runs (step 5): main's tools, the worker's queue, whether it has
	// started, and the runs not yet answered, for $/cancelRequest.
	tools   Tools     = NoTools{}
	jobs    chan &Job = chan &Job{cap: 256}
	working bool
	runs    &Runs = &Runs{}
	// solves are each open document's last solve, for what an expression is
	// worth there (M15 step 4).
	solves &Solves = &Solves{}
pub mut:
	// exited and exit_code are set by the exit notification: 0 after a
	// shutdown, 1 without one, as LSP says.
	exited    bool
	exit_code int
}

// new_server is a session writing to w, not yet initialized.
pub fn new_server(mut w Writer, params ServerParams) &Server {
	return &Server{
		out:        &Sink{
			w:       w
			framing: params.framing
		}
		diagnosing: params.diagnose
		makers:     params.makers
		db:         params.db
		tools:      params.tools
	}
}

// serve runs the server on stdin and stdout until exit, or until stdin
// closes, and returns the exit status.
pub fn serve(params ServerParams) int {
	binary_stdio()
	mut out := Stdout{}
	mut s := new_server(mut out, params)
	mut f := new_framer(params.framing)
	for !s.exited {
		chunk, n := os.fd_read(0, 65536)
		if n <= 0 {
			// The client is gone, with no exit: nothing to answer.
			return if s.shut_down { 0 } else { 1 }
		}
		for m in f.feed(chunk.bytes()) {
			s.receive(m)
			if s.exited {
				break
			}
		}
	}
	return s.exit_code
}

// receive takes one framed cut: a message, or the framer's refusal.
pub fn (mut s Server) receive(f Framed) {
	if f.error != '' {
		s.out.send(error_response('', parse_error, f.error))
		return
	}
	s.handle(f.text)
}

// handle reads and answers one message.
pub fn (mut s Server) handle(text string) {
	m := parse_message(text) or {
		mut id := ''
		mut code := parse_error
		if err is IdError {
			id = err.id
			code = err.code
		} else if err is RpcError {
			code = err.code
		}
		s.out.send(error_response(id, code, err.msg()))
		return
	}
	if m.method !in methods {
		// Only what methods lists is answered, so a method can't be added
		// without docs/service.md and the parity table knowing it (D19).
		if m.is_request() {
			s.out.send(error_response(m.id, method_not_found, 'no method ${m.method}${hint(m.method)}'))
		}
		return
	}
	if m.is_request() && m.method in run_methods {
		s.enqueue(m)
	} else if m.is_request() {
		answer := s.request(m) or {
			s.out.send(failed_response(m.id, err))
			return
		}
		s.out.send(result(m.id, answer))
	} else {
		s.notified(m) or {
			// A notification gets no answer, so its failure is logged.
			s.log(1, '${m.method}: ${err.msg()}')
		}
	}
}

// log sends window/logMessage: 1 an error, 2 a warning, 3 information.
pub fn (mut s Server) log(kind int, text string) {
	s.out.send(notification('window/logMessage', '{"type":${kind},"message":${str_json(text)}}'))
}

fn (mut s Server) request(m Message) !string {
	if m.method == 'initialize' {
		if s.initialized {
			return rpc_error(invalid_request, 'initialize was already called')
		}
		return s.initialize(m.params)
	}
	if !s.initialized {
		return rpc_error(server_not_initialized, 'initialize comes first')
	}
	if s.shut_down {
		return rpc_error(invalid_request, 'the server is shut down: only exit is left')
	}
	return match m.method {
		'shutdown' {
			// Every run asked for is answered first (step 5): a client cancels
			// what it no longer wants.
			s.drain()
			s.shut_down = true
			'null'
		}
		'textDocument/semanticTokens/full' {
			s.tokens_request(m.params)!
		}
		'textDocument/hover' {
			s.hover_request(m.params)!
		}
		'textDocument/completion' {
			s.completion_request(m.params)!
		}
		'textDocument/definition' {
			s.definition_request(m.params)!
		}
		'textDocument/references' {
			s.references_request(m.params)!
		}
		'textDocument/documentSymbol' {
			s.symbols_request(m.params)!
		}
		'reflux/compounds' {
			s.compounds_request(m.params)!
		}
		'reflux/model' {
			s.model_request(m.params)!
		}
		'reflux/reaction' {
			s.reaction_request(m.params)!
		}
		'reflux/values' {
			s.values_request(m.params)!
		}
		'reflux/flowsheet' {
			s.flowsheet_request(m.params)!
		}
		'reflux/inputs' {
			s.inputs_request(m.params)!
		}
		'reflux/variables' {
			s.variables_request(m.params)!
		}
		'reflux/flows' {
			s.flows_request(m.params)!
		}
		'reflux/expression' {
			s.expression_request(m.params)!
		}
		'reflux/edit' {
			s.edit_request(m.params)!
		}
		else {
			rpc_error(method_not_found, 'no method ${m.method}${hint(m.method)}')
		}
	}
}

fn (mut s Server) notified(m Message) ! {
	if m.method == 'exit' {
		s.exited = true
		s.exit_code = if s.shut_down { 0 } else { 1 }
		return
	}
	if !s.initialized || s.shut_down {
		// LSP: notifications before initialize, or after shutdown, are dropped.
		return
	}
	match m.method {
		'initialized' {
			// The component data read now, while the client shows its
			// start, not at the first check: a flowsheet's first open
			// waited 80 to 120 ms for it (step 17).
			if s.diagnosing {
				s.open_db()
			}
		}
		'textDocument/didOpen' {
			s.did_open(m.params)!
		}
		'textDocument/didChange' {
			s.did_change(m.params)!
		}
		'textDocument/didClose' {
			s.did_close(m.params)!
		}
		'$/cancelRequest' {
			s.cancel_request(m.params)!
		}
		else {
			// LSP: a $/ notification the server doesn't know is ignored; so is
			// any other, since nothing waits for its answer.
		}
	}
}

fn (mut s Server) initialize(params json2.Any) !string {
	// UTF-8 positions if the client offers them (LSP 3.17), else UTF-16.
	mut offered := []string{}
	if general := field(field(params, 'capabilities') or { json2.Any(json2.null) }, 'general') {
		if encodings := field(general, 'positionEncodings') {
			if encodings is []json2.Any {
				for e in encodings {
					if e is string {
						offered << e
					}
				}
			}
		}
	}
	s.encoding = if 'utf-8' in offered { .utf8 } else { .utf16 }
	// The session's unit set (D12), SI unless the client names another or
	// sends one of the user's own.
	if options := field(params, 'initializationOptions') {
		if units := field(options, 'units') {
			s.units = unit_set_from(units) or {
				return rpc_error(invalid_params, 'initializationOptions.units: ${err.msg()}')
			}
		}
	}
	s.initialized = true
	legend := '{"tokenTypes":[${token_types.map(str_json(it)).join(',')}],"tokenModifiers":[${token_modifiers.map(str_json(it)).join(',')}]}'
	encoding := if s.encoding == .utf8 { 'utf-8' } else { 'utf-16' }
	return '{"capabilities":{"positionEncoding":"${encoding}","textDocumentSync":{"openClose":true,"change":2},"semanticTokensProvider":{"legend":${legend},"full":true},"hoverProvider":true,"completionProvider":{"triggerCharacters":["\\""," ",".","["]},"definitionProvider":true,"referencesProvider":true,"documentSymbolProvider":true},"reflux":{"units":${set_json(s.units)},"unitChoices":${choices_json()}},"serverInfo":{"name":"reflux","version":${str_json(flowsheet.version())}}}'
}

fn (mut s Server) did_open(params json2.Any) ! {
	td := need_object(params, '', 'textDocument')!
	uri := need_string(td, 'textDocument.', 'uri')!
	version := need_int(td, 'textDocument.', 'version')!
	text := need_string(td, 'textDocument.', 'text')!
	s.docs[uri] = new_document(uri, version, text)
	s.solves.begin(uri)
	s.publish(uri)
}

fn (mut s Server) did_change(params json2.Any) ! {
	td := need_object(params, '', 'textDocument')!
	uri := need_string(td, 'textDocument.', 'uri')!
	version := need_int(td, 'textDocument.', 'version')!
	doc := s.docs[uri] or { return rpc_error(invalid_params, '${uri} is not open') }
	if version <= doc.version {
		return rpc_error(invalid_params, '${uri}: version ${version} is not after ${doc.version}')
	}
	raw := need(params, '', 'contentChanges')!
	if raw !is []json2.Any {
		return rpc_error(invalid_params, 'contentChanges must be an array')
	}
	mut changes := []Change{}
	for i, c in raw.as_array() {
		path := 'contentChanges[${i}].'
		text := need_string(c, path, 'text')!
		if _ := field(c, 'range') {
			changes << Change{
				range: need_range(c, path, 'range')!
				text:  text
			}
		} else {
			changes << Change{
				text: text
			}
		}
	}
	s.docs[uri] = doc.apply(version, changes, s.encoding)
	s.publish(uri)
}

fn (mut s Server) did_close(params json2.Any) ! {
	td := need_object(params, '', 'textDocument')!
	uri := need_string(td, 'textDocument.', 'uri')!
	if uri !in s.docs {
		return rpc_error(invalid_params, '${uri} is not open')
	}
	s.docs.delete(uri)
	s.flashes.delete(uri)
	s.states.delete(uri)
	s.good_values.delete(uri)
	s.solves.forget(uri)
	if s.diagnosing {
		// What was published stays shown until it's replaced: by nothing.
		s.out.send(notification('textDocument/publishDiagnostics', '{"uri":${str_json(uri)},"diagnostics":[]}'))
	}
}

// State is an open document's last check: what it found, at which
// version, and what each key was read as, merged with the last clean
// check's for the keys this one didn't reach.
@[heap]
pub struct State {
pub mut:
	version int = -1
	checked Checked
	reads   Known
	// good is the last clean check's reads.
	good &flowsheet.Reads = &flowsheet.Reads{}
	// loaded is the last flowsheet the document loaded as, for its streams,
	// its units' ports and its context.
	loaded ?flowsheet.Loaded
}

fn (mut s Server) open_db() {
	if s.db == none {
		// Not `s.db = open() or { ...; none }`: V 0.5.3 compiles an Option
		// field so assigned to C that doesn't build (v-for-go).
		if db := components.open(components.data_root(), []string{}) {
			s.db = db
		} else {
			s.log(1, "the component data can't be opened: ${err.msg()}")
		}
	}
}

// state is an open document's check, made again if its text has changed.
pub fn (mut s Server) state(uri string) ?&State {
	doc := s.docs[uri] or { return none }
	mut st := s.states[uri] or {
		fresh := &State{}
		s.states[uri] = fresh
		fresh
	}
	if st.version == doc.version {
		return st
	}
	s.open_db()
	if uri !in s.flashes {
		s.flashes[uri] = flowsheet.new_flashes()
	}
	c := Checker{
		db:     s.db
		makers: s.makers
	}
	checked := c.check(doc.text, file_dir(uri), flashes: s.flashes[uri] or { none })
	st.version = doc.version
	st.checked = checked
	if checked.clean {
		st.good = checked.reads
	}
	st.reads = Known{checked.reads, st.good}
	if l := checked.loaded {
		st.loaded = l
	}
	return st
}

// Known is what each key was read as: this check's read, or else the last
// clean check's, for the keys this one didn't reach. Nothing is copied.
pub struct Known {
pub:
	current &flowsheet.Reads = &flowsheet.Reads{}
	good    &flowsheet.Reads = &flowsheet.Reads{}
}

// get is a key's read: this check's, or the last clean one's.
pub fn (k Known) get(key string) ?flowsheet.Read {
	if r := k.current.get(key) {
		return r
	}
	return k.good.get(key)
}

// publish checks an open document and publishes its diagnostics, at its
// version, each range in the session's position encoding.
fn (mut s Server) publish(uri string) {
	if !s.diagnosing {
		return
	}
	doc := s.docs[uri] or { return }
	st := s.state(uri) or { return }
	mut items := []string{cap: st.checked.diagnostics.len}
	for d in st.checked.diagnostics {
		a := doc.position_in(d.start, s.encoding)
		b := doc.position_in(d.end, s.encoding)
		items << '{"range":{"start":{"line":${a.line},"character":${a.character}},"end":{"line":${b.line},"character":${b.character}}},"severity":${int(d.severity)},"source":"reflux","code":${str_json(d.code)},"message":${str_json(d.message)}${about(d)}}'
	}
	s.out.send(notification('textDocument/publishDiagnostics', '{"uri":${str_json(uri)},"version":${doc.version},"diagnostics":[${items.join(',')}]}'))
}

// about is a finding's `data`, for one of a unit's settings or ports still to
// do: which, so that a client can say it in its own words, and go there.
fn about(d Diagnostic) string {
	if d.unit == '' {
		return ''
	}
	return ',"data":{"unit":${str_json(d.unit)},"key":${str_json(d.key)},"one_of":[${d.one_of.map(str_json(it)).join(',')}]}'
}

// document is an open document, for the tests and the methods that read one.
pub fn (s &Server) document(uri string) ?Document {
	return s.docs[uri] or { return none }
}

// methods are every method the server knows, requests and notifications
// (docs/service.md): the hints' list, and the parity table's (D19).
pub const methods = ['initialize', 'shutdown', 'exit', 'initialized', 'textDocument/didOpen',
	'textDocument/didChange', 'textDocument/didClose', '$/cancelRequest',
	'textDocument/semanticTokens/full', 'textDocument/hover', 'textDocument/completion',
	'textDocument/definition', 'textDocument/references', 'textDocument/documentSymbol',
	'reflux/compounds', 'reflux/model', 'reflux/reaction', 'reflux/values', 'reflux/flowsheet',
	'reflux/inputs', 'reflux/variables', 'reflux/flows', 'reflux/expression', 'reflux/edit',
	'reflux/solve', 'reflux/study', 'reflux/optimize', 'reflux/reconcile', 'reflux/dynamic',
	'reflux/fit', 'reflux/envelope', 'reflux/binary', 'reflux/water', 'reflux/kinetics', 'reflux/rates']

fn hint(method string) string {
	close := quantity.closest(method, methods)
	return if close.len > 0 { ' (did you mean ${close.join(', ')}?)' } else { '' }
}
