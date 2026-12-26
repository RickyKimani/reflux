module service

import json2

// JSON-RPC 2.0 (M14's D4), as LSP uses it: requests with an id get exactly
// one response; notifications, with none, get none. Batches aren't taken:
// LSP never sends one, and the answer is an error saying so.

// Error codes: JSON-RPC's own, LSP's, and reflux's in the range JSON-RPC
// leaves to a server.
pub const parse_error = -32700
pub const invalid_request = -32600
pub const method_not_found = -32601
pub const invalid_params = -32602
pub const internal_error = -32603
pub const server_not_initialized = -32002
pub const request_cancelled = -32800
pub const content_modified = -32801
pub const request_failed = -32803

// max_depth is how deep a message's arrays and objects may nest: no real
// message passes 8, and it keeps json2's recursion off the stack's end.
pub const max_depth = 64

// RpcError is a request's failure: its code, and why, in words. `data` is
// what else the client is told, as JSON, or '' for nothing.
pub struct RpcError {
	Error
pub:
	code   int
	reason string
	data   string
}

// msg is why the request failed.
pub fn (e RpcError) msg() string {
	return e.reason
}

// code is the JSON-RPC error code.
pub fn (e RpcError) code() int {
	return e.code
}

fn rpc_error(code int, reason string) IError {
	return RpcError{
		code:   code
		reason: reason
	}
}

// Message is a request or notification as read: the id's JSON text as it
// came (a number or a string), so it's echoed exactly, and the params.
pub struct Message {
pub:
	id     string // the id's JSON, or '' for a notification
	method string
	params json2.Any = json2.null
}

// is_request says whether the message has an id, so wants an answer.
pub fn (m Message) is_request() bool {
	return m.id != ''
}

// parse_message reads one message. The error's code says whether the text
// wasn't JSON (parse_error) or wasn't a request (invalid_request), and the
// id, when one could be read, goes back with it.
pub fn parse_message(text string) !Message {
	if depth(text) > max_depth {
		return rpc_error(invalid_request, 'nested deeper than ${max_depth}')
	}
	v := json2.decode[json2.Any](text) or {
		return rpc_error(parse_error, 'not JSON: ${plain(err.msg())}')
	}
	if v is []json2.Any {
		return rpc_error(invalid_request, 'a batch, which reflux serve does not take')
	}
	if v !is map[string]json2.Any {
		return rpc_error(invalid_request, 'not an object')
	}
	obj := v.as_map()
	mut id := ''
	if raw := obj['id'] {
		id = id_text(raw) or { return rpc_error(invalid_request, 'an id must be a number or a string') }
	}
	version := obj['jsonrpc'] or { json2.Any(json2.null) }
	if version !is string || version.str() != '2.0' {
		return IdError{
			id:     id
			code:   invalid_request
			reason: 'jsonrpc must be "2.0"'
		}
	}
	method := obj['method'] or {
		return IdError{
			id:     id
			code:   invalid_request
			reason: 'no method'
		}
	}
	if method !is string {
		return IdError{
			id:     id
			code:   invalid_request
			reason: 'the method must be a string'
		}
	}
	params := obj['params'] or { json2.Any(json2.null) }
	if params !is map[string]json2.Any && params !is []json2.Any && params !is json2.Null {
		return IdError{
			id:     id
			code:   invalid_request
			reason: 'params must be an object or an array'
		}
	}
	return Message{
		id:     id
		method: method.str()
		params: params
	}
}

// plain is an error's text as one line with no terminal colours: json2's
// errors are several lines, with ANSI escapes around the bad part (probed in
// step 1), which a client would show as they are.
fn plain(text string) string {
	mut out := []u8{cap: text.len}
	mut i := 0
	for i < text.len {
		c := text[i]
		if c == 0x1b && i + 1 < text.len && text[i + 1] == `[` {
			i += 2
			for i < text.len && !(text[i] >= `@` && text[i] <= `~`) {
				i++
			}
			i++
			continue
		}
		out << if c == `\n` || c == `\r` || c == `\t` { u8(` `) } else { c }
		i++
	}
	return out.bytestr().split(' ').filter(it != '').join(' ')
}

// IdError is a refusal of a message whose id could be read, so the
// response carries it.
pub struct IdError {
	Error
pub:
	id     string
	code   int
	reason string
}

// msg is why the message was refused.
pub fn (e IdError) msg() string {
	return e.reason
}

// code is the JSON-RPC error code.
pub fn (e IdError) code() int {
	return e.code
}

// id_text is an id's JSON, to echo: a string quoted, a number as json2
// writes it. json2 decodes every number as an f64 and writes an integral
// one as an integer (step 1's probe), so 7 goes back as 7; JSON-RPC
// discourages fractional ids, and 1.5 goes back as 1.5. A null id, which
// JSON-RPC allows but discourages and LSP never sends, is refused.
fn id_text(raw json2.Any) ?string {
	if raw is string || raw is f64 {
		return json2.encode(raw)
	}
	return none
}

// depth is how deep the text's arrays and objects nest, outside strings.
fn depth(text string) int {
	mut d, mut most := 0, 0
	mut in_string, mut escaped := false, false
	for c in text {
		if in_string {
			if escaped {
				escaped = false
			} else if c == `\\` {
				escaped = true
			} else if c == `"` {
				in_string = false
			}
			continue
		}
		match c {
			`"` {
				in_string = true
			}
			`[`, `{` {
				d++
				if d > most {
					most = d
				}
			}
			`]`, `}` {
				d--
			}
			else {}
		}
	}
	return most
}

// result is a response with a result, its JSON already written.
pub fn result(id string, json string) string {
	return '{"jsonrpc":"2.0","id":${id},"result":${json}}'
}

// error_response is a response with an error. An id that couldn't be read
// is null, as JSON-RPC says.
pub fn error_response(id string, code int, reason string) string {
	i := if id == '' { 'null' } else { id }
	return '{"jsonrpc":"2.0","id":${i},"error":{"code":${code},"message":${json2.encode(reason)}}}'
}

// failed_response is a request's failure as its response: an RpcError's code
// and data, and RequestFailed for any other error.
fn failed_response(id string, err IError) string {
	if err is RpcError {
		data := if err.data == '' { '' } else { ',"data":${err.data}' }
		return '{"jsonrpc":"2.0","id":${id},"error":{"code":${err.code},"message":${str_json(err.reason)}${data}}}'
	}
	return error_response(id, request_failed, err.msg())
}

// notification is a message from the server that wants no answer.
pub fn notification(method string, params string) string {
	return '{"jsonrpc":"2.0","method":${json2.encode(method)},"params":${params}}'
}

// Reading params: each helper says what's wrong, by the key's path, as an
// invalid_params error.

fn field(v json2.Any, key string) ?json2.Any {
	if v is map[string]json2.Any {
		x := v[key] or { return none }
		if x is json2.Null {
			return none
		}
		return x
	}
	return none
}

// given is a key's value, null too (field takes null as absent): for an
// edit, where null takes a key out.
fn given(v json2.Any, key string) ?json2.Any {
	if v is map[string]json2.Any {
		return v[key] or { return none }
	}
	return none
}

fn need(v json2.Any, path string, key string) !json2.Any {
	return field(v, key) or { return rpc_error(invalid_params, '${path}${key} is missing') }
}

fn need_string(v json2.Any, path string, key string) !string {
	x := need(v, path, key)!
	if x is string {
		return x
	}
	return rpc_error(invalid_params, '${path}${key} must be a string')
}

fn need_array(v json2.Any, path string, key string) ![]json2.Any {
	x := need(v, path, key)!
	if x is []json2.Any {
		return x
	}
	return rpc_error(invalid_params, '${path}${key} must be an array')
}

// json_number is a double as JSON writes it, null where it isn't finite.
fn json_number(x f64) string {
	if x != x || x > 1.7976931348623157e308 || x < -1.7976931348623157e308 {
		return 'null'
	}
	return json2.encode(x)
}

fn need_object(v json2.Any, path string, key string) !json2.Any {
	x := need(v, path, key)!
	if x is map[string]json2.Any {
		return x
	}
	return rpc_error(invalid_params, '${path}${key} must be an object')
}

fn need_int(v json2.Any, path string, key string) !int {
	x := need(v, path, key)!
	return as_int(x) or { return rpc_error(invalid_params, '${path}${key} must be an integer') }
}

// as_int is a number that's an int: json2 decodes every number as an f64.
// The range is checked before the conversion, which C leaves undefined
// outside it.
fn as_int(x json2.Any) ?int {
	if x is f64 {
		if x >= -2147483648.0 && x <= 2147483647.0 && x == f64(int(x)) {
			return int(x)
		}
	}
	return none
}

fn need_position(v json2.Any, path string, key string) !Position {
	p := need_object(v, path, key)!
	return Position{
		line:      need_int(p, '${path}${key}.', 'line')!
		character: need_int(p, '${path}${key}.', 'character')!
	}
}

fn need_range(v json2.Any, path string, key string) !Range {
	r := need_object(v, path, key)!
	return Range{
		start: need_position(r, '${path}${key}.', 'start')!
		end:   need_position(r, '${path}${key}.', 'end')!
	}
}

fn str_json(s string) string {
	return json2.encode(s)
}
