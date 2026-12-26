module service

import json2
import os
import rand

// Seeded fuzzing of the server (M14's criterion 1): frames cut anywhere,
// garbage, messages with every shape of params, and messages a byte off
// good ones, through both framings. The server must never panic (a panic
// ends this test's process), must answer every well-formed request exactly
// once with its id, and must write only well-formed JSON-RPC. CI's seed and
// count; REFLUX_FUZZ_SEED and REFLUX_FUZZ_CALLS set others.

const fuzz_methods = ['initialize', 'shutdown', 'textDocument/didOpen', 'textDocument/didChange',
	'textDocument/didClose', '$/cancelRequest', 'initialized', 'reflux/solve', '', 'x',
	'textDocument/hover', 'reflux/study', 'reflux/water', 'reflux/inputs', 'reflux/variables',
	'reflux/expression', 'reflux/edit']

// fuzz_sheet loads and solves, so that what's asked of a flowsheet is
// answered from one now and then.
const fuzz_sheet = 'format = 9\n[components]\nnames = ["methane"]\n[model]\nequation = "PR"\n[feed.a]\nT = "300 K"\nP = "20 bar"\nmole_fractions = { methane = 1 }\nmolar_flow = "1 mol/s"\n[unit.h]\ntype = "heater"\noutlet_T = "310 K"\nin = "a"\nout = "b"\n[study.s]\nvary = [{ key = "unit.h.outlet_T", values = ["310 K", "320 K"] }]\nreport = { q = "h.duty" }\n'

// fuzz_words are the pieces its expressions are made of.
const fuzz_words = ['a', 'b', 'h', '.', 'T', 'P', 'duty', 'y', '[', ']', 'methane', 'CH4', '(',
	')', ' in ', 'degC', ' ', '=', '<=', '>', '300 K', '5', '1e999', '-', '+', '*', '/', '^', "'",
	'é', '·', 'b.T', 'h.duty', 'b.y[CH4]', 'ln(', '\n']

// fuzz_keys are the edits' keys on it, right and wrong.
const fuzz_keys = ['["unit","h","outlet_T"]', '["study","s"]', '["study","s","vary"]',
	'["study","s","vary",0]', '["study","s","vary",1]', '["study","s","vary",0,"values",2]',
	'["study","s","report"]', '["study","s","report","q"]', '["study","s","sensitivities"]',
	'["study","s","chunk"]', '["spec","p"]', '["spec","p","between",0]', '["optimize","o"]',
	'["optimize","o","subject_to",0]', '["feed","a","P"]', '[]', '["study"]', '[0]', '3']

fn pick[T](xs []T) T {
	return xs[rand.intn(xs.len) or { 0 }]
}

fn chance(p f64) bool {
	return rand.f64() < p
}

fn random_string() string {
	return match rand.intn(6) or { 0 } {
		0 { '' }
		1 { 'file:///a.toml' }
		2 { pick(['format = 1\n[components]\nnames = ["methane"]\n', fuzz_sheet]) }
		3 { 'é😀\r\n\t"\\' }
		4 { 'x'.repeat(rand.intn(300) or { 0 }) }
		else { rand.string(rand.intn(20) or { 0 }) }
	}
}

// random_json is any JSON value, to a depth.
fn random_json(d int) string {
	r := if d > 4 { rand.intn(6) or { 0 } } else { rand.intn(9) or { 0 } }
	return match r {
		0 { 'null' }
		1 { pick(['true', 'false']) }
		2 { pick(['0', '-1', '2147483648', '1e308', '1.5', '-0', '9007199254740993', '1e-400']) }
		3, 4 { json2.encode(random_string()) }
		5 { (rand.intn(1000) or { 0 }).str() }
		6 { '[' + []string{len: rand.intn(4) or { 0 }, init: random_json(d + 1)}.join(',') + ']' }
		else { random_object(d + 1) }
	}
}

fn random_object(d int) string {
	keys := ['textDocument', 'uri', 'version', 'text', 'contentChanges', 'range', 'start', 'end',
		'line', 'character', 'id', 'capabilities', 'general', 'positionEncodings', 'position']
	n := rand.intn(5) or { 0 }
	mut parts := []string{}
	for _ in 0 .. n {
		parts << '${json2.encode(pick(keys))}:${random_json(d)}'
	}
	return '{' + parts.join(',') + '}'
}

// random_operation is one of the forms' edits, most of them well formed.
fn random_operation() string {
	name := json2.encode(pick(['s', 'h', 'p', 'q', 'o', 'b', '', 'a b', 'x.y']))
	value := match rand.intn(7) or { 0 } {
		0 { '"${rand.intn(400) or { 0 }} K"' }
		1 { '{"key":"unit.h.outlet_T","values":["300 K","305 K"]}' }
		2 { '{"key":"feed.a.P","from":"1 bar","to":"2 bar","points":2}' }
		3 { '{"vary":"unit.h.outlet_T","between":["300 K","320 K"],"until":"h.duty = 100 W"}' }
		4 { '{"outputs":["q"],"inputs":["unit.h.outlet_T"]}' }
		5 { 'null' }
		else { random_json(2) }
	}
	return match rand.intn(6) or { 0 } {
		0, 1 {
			'{"op":"set","key":${pick(fuzz_keys)},"value":${value}}'
		}
		2 {
			'{"op":"remove","key":${pick(fuzz_keys)}}'
		}
		3 {
			'{"op":"add","table":["${pick(['spec', 'study', 'optimize'])}",${name}],"values":${value}}'
		}
		4 {
			'{"op":"rename","kind":"${pick(['spec', 'study', 'optimize', 'output', 'unit'])}","study":"s","from":${name},"to":${json2.encode(pick([
				's',
				'n',
				'',
				'é',
			]))}}'
		}
		else {
			'{"op":"input","key":"${pick(['unit.h.outlet_T', 'feed.a.P', 'feed.a.x', '', 'unit.h.'])}","value":${pick([
				'300',
				'-1',
				'0',
				'1e308',
				'"x"',
				'null',
			])}}'
		}
	}
}

// plausible params: mostly the right shape, with wrong values in places.
fn plausible(method string, versions map[string]int) string {
	uri := pick(['file:///a.toml', 'file:///b.toml', 'file:///c.toml'])
	v := versions[uri] or { 0 }
	pos := fn () string {
		return '{"line":${rand.intn(6) or { 0 } - 1},"character":${rand.intn(40) or { 0 } - 2}}'
	}
	return match method {
		'textDocument/didOpen' {
			'{"textDocument":{"uri":"${uri}","languageId":"toml","version":${v + 1},"text":${json2.encode(random_string())}}}'
		}
		'textDocument/didChange' {
			mut changes := []string{}
			for _ in 0 .. rand.intn(4) or { 0 } {
				if chance(0.2) {
					changes << '{"text":${json2.encode(random_string())}}'
				} else {
					changes << '{"range":{"start":${pos()},"end":${pos()}},"text":${json2.encode(random_string())}}'
				}
			}
			ver := if chance(0.9) { v + 1 } else { v }
			'{"textDocument":{"uri":"${uri}","version":${ver}},"contentChanges":[${changes.join(',')}]}'
		}
		'textDocument/didClose' {
			'{"textDocument":{"uri":"${uri}"}}'
		}
		'reflux/solve', 'reflux/study' {
			'{"textDocument":{"uri":"${uri}"},"workers":${rand.intn(3) or { 0 }}}'
		}
		'reflux/inputs' {
			'{"textDocument":{"uri":"${uri}"}}'
		}
		'reflux/variables' {
			'{"textDocument":{"uri":"${uri}"}${pick(['', ',"of":"b"', ',"of":"h"', ',"of":"x"',
				',"of":3'])}}'
		}
		'reflux/expression' {
			mut text := ''
			for _ in 0 .. rand.intn(7) or { 0 } {
				text += pick(fuzz_words)
			}
			'{"textDocument":{"uri":"${uri}"},"text":${json2.encode(text)},"equation":${chance(0.5)}}'
		}
		'reflux/edit' {
			mut ops := []string{}
			for _ in 0 .. 1 + rand.intn(3) or { 0 } {
				ops << random_operation()
			}
			'{"textDocument":{"uri":"${uri}"},"operations":[${ops.join(',')}]}'
		}
		'reflux/water' {
			pick(['{"a":"T=450degC","b":"P=40bar"}', '{"a":1}'])
		}
		else {
			random_object(0)
		}
	}
}

// mangle changes a good message a little: a byte gone, swapped or added, or
// the message cut short.
fn mangle(text string) string {
	if text.len == 0 {
		return text
	}
	mut b := text.bytes()
	i := rand.intn(b.len) or { 0 }
	match rand.intn(4) or { 0 } {
		0 { b.delete(i) }
		1 { b[i] = u8(rand.intn(256) or { 0 }) }
		2 { b.insert(i, pick('{}[]",:\\'.bytes())) }
		else { b = b[..i].clone() }
	}
	return b.bytestr().replace('\n', ' ')
}

// Wire is the fuzz's writer: it checks each message as it's written.
@[heap]
struct Wire {
	framing Framing
mut:
	answered map[string]int
	count    int
}

fn (mut w Wire) write(text string) {
	body := match w.framing {
		.lines {
			assert text.ends_with('\n') && text.count('\n') == 1, text
			text[..text.len - 1]
		}
		.lsp {
			head := text.all_before('\r\n\r\n')
			b := text.all_after_first('\r\n\r\n')
			assert head == 'Content-Length: ${b.len}', head
			b
		}
	}
	v := json2.decode[json2.Any](body) or { panic('not JSON: ${body}') }
	m := v.as_map()
	assert (m['jsonrpc'] or { json2.Any('') }).str() == '2.0', body
	if id := m['id'] {
		assert ('result' in m) != ('error' in m), body
		if id !is json2.Null {
			key := id_text(id) or { panic('bad id: ${body}') }
			w.answered[key]++
		}
	} else {
		assert (m['method'] or { json2.Any('') }).str() == 'window/logMessage', body
	}
	w.count++
}

fn fuzz_session(framing Framing, n int) {
	mut wire := &Wire{
		framing: framing
	}
	mut s := new_server(mut wire, framing: framing)
	mut f := new_framer(framing)
	mut asked := []string{}
	mut texts := map[string]string{}
	mut extra := map[string]int{}
	mut versions := map[string]int{}
	mut next := 1
	mut pending := []u8{}
	for k in 0 .. n {
		method := if k == 0 { 'initialize' } else { pick(fuzz_methods) }
		request := !method.starts_with('textDocument/did') && method != 'initialized'
			&& method != '$/cancelRequest'
		params := if chance(0.15) {
			random_json(0)
		} else if method == 'initialize' {
			pick(['{}', '{"capabilities":{"general":{"positionEncodings":["utf-8"]}}}'])
		} else {
			plausible(method, versions)
		}
		mut text := ''
		mut good := false
		mut id := ''
		if request {
			id = if chance(0.3) { json2.encode('r${next}') } else { next.str() }
			next++
			text = '{"jsonrpc":"2.0","id":${id},"method":${json2.encode(method)},"params":${params}}'
			// Every request whose JSON reads is answered with its id: params of
			// the wrong kind are refused, but answered.
			good = true
		} else {
			text = '{"jsonrpc":"2.0","method":${json2.encode(method)},"params":${params}}'
		}
		if chance(0.1) {
			text = mangle(text)
			good = false
			// A mangled id can be another request's (123 with a digit gone is
			// 23), which then rightly gets two answers.
			if m := parse_message(text) {
				extra[m.id]++
			} else {
				if err is IdError {
					extra[err.id]++
				}
			}
		} else if chance(0.03) {
			text = rand.string(rand.intn(50) or { 0 })
			good = false
		}
		if good {
			asked << id
			texts[id] = text
		}
		if method == 'textDocument/didOpen' || method == 'textDocument/didChange' {
			for uri in ['file:///a.toml', 'file:///b.toml', 'file:///c.toml'] {
				if d := s.document(uri) {
					versions[uri] = d.version
				}
			}
		}
		pending << frame(framing, text).bytes()
		// Cut what's waiting at random, as a pipe would.
		for pending.len > 0 && chance(0.7) {
			cut := 1 + (rand.intn(pending.len) or { 0 })
			for m in f.feed(pending[..cut]) {
				s.receive(m)
			}
			pending = pending[cut..].clone()
		}
	}
	for m in f.feed(pending) {
		s.receive(m)
	}
	// A run's answer is the worker's (step 5): every one given first.
	s.drain()
	for id in asked {
		assert wire.answered[id] or { 0 } >= 1, 'request ${id} was never answered: ${texts[id] or { '' }}'
	}
	for id, times in wire.answered {
		assert times == 1 + (extra[id] or { 0 }) || id !in asked, 'request ${id} answered ${times} times'
	}
	// Whatever came before, a good request is still answered.
	before := wire.count
	s.handle('{"jsonrpc":"2.0","id":"last","method":"x"}')
	assert wire.count == before + 1
}

fn test_the_server_answers_every_request_once_whatever_it_is_sent() {
	seed := os.getenv_opt('REFLUX_FUZZ_SEED') or { '20261215' }.u32()
	n := os.getenv_opt('REFLUX_FUZZ_CALLS') or { '3000' }.int()
	rand.seed([seed, 14])
	fuzz_session(.lines, n)
	fuzz_session(.lsp, n)
}

// Counter drops what's written: the heap test keeps nothing of it.
@[heap]
struct Counter {
mut:
	n int
}

fn (mut c Counter) write(_ string) {
	c.n++
}

fn heap_round(mut s Server, k int) {
	uri := 'file:///h${k % 4}.toml'
	s.handle('{"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":"${uri}","languageId":"toml","version":1,"text":"format = 1\\n[components]\\nnames = [\\"methane\\"]\\n"}}}')
	s.handle('{"jsonrpc":"2.0","method":"textDocument/didChange","params":{"textDocument":{"uri":"${uri}","version":2},"contentChanges":[{"range":{"start":{"line":0,"character":9},"end":{"line":0,"character":10}},"text":"2"}]}}')
	s.handle('{"jsonrpc":"2.0","id":${k},"method":"reflux/none","params":{}}')
	s.handle('{"jsonrpc":"2.0","method":"textDocument/didClose","params":{"textDocument":{"uri":"${uri}"}}}')
}

fn test_the_heap_is_flat_over_10000_requests() {
	mut c := &Counter{}
	mut s := new_server(mut c)
	s.handle('{"jsonrpc":"2.0","id":0,"method":"initialize","params":{}}')
	for k in 0 .. 1000 {
		heap_round(mut s, k)
	}
	gc_collect()
	before := i64(gc_memory_use())
	for k in 0 .. 10000 {
		heap_round(mut s, k)
	}
	gc_collect()
	after := i64(gc_memory_use())
	// M10b's measure: what's live after a full collection, within 256 KiB.
	assert after - before < 256 * 1024, 'the live heap grew ${after - before} bytes'
	assert c.n == 1 + 11000
}
