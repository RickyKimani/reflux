// serve_stub is M14 step 0's stand-in for `reflux serve`: one JSON object a
// line on stdin and stdout (D4's default framing), to see how Tauri's shell
// plugin carries it. Methods:
//   echo {..}        answers its params back
//   big {n}          answers a string of n bytes
//   work {passes}    answers at once that it started, then notifies one
//                    progress a pass from a worker thread, 20 ms apart,
//                    while the reader keeps reading; cancel stops it
//   cancel           sets the worker's flag
//   crash            panics, as a V bug would
module main

import os
import sync
import time
import x.json2

struct Out {
mut:
	mu &sync.Mutex = sync.new_mutex()
}

fn (mut o Out) send(line string) {
	o.mu.lock()
	print(line + '\n')
	flush_stdout()
	o.mu.unlock()
}

struct Flag {
mut:
	cancelled bool
}

fn work(mut out Out, mut flag Flag, id string, passes int) {
	for k in 0 .. passes {
		if flag.cancelled {
			out.send('{"jsonrpc":"2.0","id":${id},"result":{"done":false,"cancelled_at":${k}}}')
			return
		}
		time.sleep(20 * time.millisecond)
		out.send('{"jsonrpc":"2.0","method":"progress","params":{"id":${id},"pass":${k + 1}}}')
	}
	out.send('{"jsonrpc":"2.0","id":${id},"result":{"done":true}}')
}

// LineReader gives stdin a line at a time: each read on fd 0 takes what the
// pipe has (up to 64 kB; os.File.read is fread, which waits to fill its
// buffer), and a line is returned as soon as its newline is read.
struct LineReader {
mut:
	pend []u8
}

fn (mut r LineReader) next() ?string {
	for {
		k := r.pend.index(`\n`)
		if k >= 0 {
			line := r.pend[..k].bytestr()
			r.pend = r.pend[k + 1..].clone()
			return line
		}
		chunk, n := os.fd_read(0, 65536)
		if n <= 0 {
			return none
		}
		r.pend << chunk.bytes()
	}
	return none
}

fn main() {
	mut out := &Out{}
	mut flag := &Flag{}
	// Lines by our own reader: os.get_raw_line reads a byte a call on Windows
	// (5.5 s for a 2 MB line through a pipe), and io.BufferedReader.read_line
	// holds a line back until the next arrives, which deadlocks a caller that
	// waits for each answer.
	mut lines := LineReader{}
	for {
		line := lines.next() or { break } // stdin closed: the shell is gone
		text := line.trim_right('\r\n')
		if text == '' {
			continue
		}
		raw := json2.decode[json2.Any](text) or {
			out.send('{"jsonrpc":"2.0","id":null,"error":{"code":-32700,"message":"not JSON"}}')
			continue
		}
		m := raw.as_map()
		id := (m['id'] or { json2.Any(0) }).json_str()
		method := (m['method'] or { json2.Any('') }).str()
		params := m['params'] or { json2.Any(map[string]json2.Any{}) }
		match method {
			'echo' {
				out.send('{"jsonrpc":"2.0","id":${id},"result":${params.json_str()}}')
			}
			'big' {
				n := (params.as_map()['n'] or { json2.Any(0) }).int()
				out.send('{"jsonrpc":"2.0","id":${id},"result":"${'x'.repeat(n)}"}')
			}
			'work' {
				passes := (params.as_map()['passes'] or { json2.Any(10) }).int()
				flag.cancelled = false
				out.send('{"jsonrpc":"2.0","id":${id},"result":{"started":true}}')
				spawn work(mut out, mut flag, id, passes)
			}
			'cancel' {
				flag.cancelled = true
				out.send('{"jsonrpc":"2.0","id":${id},"result":null}')
			}
			'crash' {
				panic('serve_stub: asked to crash')
			}
			'report' {
				// the probe's results, written where the spike can read them
				path := os.getenv_opt('SERVE_STUB_REPORT') or { 'serve_stub_report.json' }
				os.write_file(path, params.json_str()) or {}
				out.send('{"jsonrpc":"2.0","id":${id},"result":null}')
			}
			else {
				out.send('{"jsonrpc":"2.0","id":${id},"error":{"code":-32601,"message":"no method ${method}"}}')
			}
		}
	}
}
