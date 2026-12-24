module service

// Framing (M14's D4): how messages are cut from the bytes on stdin and
// written to stdout. Lines by default, one JSON object a line, as step 0's
// pipe probe used through Tauri's shell plugin; LSP's `Content-Length`
// headers with `--lsp`, for editors that speak it. The framer is fed bytes
// as they come and gives whole messages, so it's tested and fuzzed without
// a pipe.

pub enum Framing {
	lines
	lsp
}

// max_message is the largest message a framer keeps: 64 MiB. A flowsheet of
// a thousand units is about 200 kB, so it's far above any real one, and it
// stops a stream with no end growing the heap without bound.
pub const max_message = 64 * 1024 * 1024

// Framed is one cut from the stream: a message, or why a cut was refused
// (too long, a bad header), which the server answers as a parse error.
pub struct Framed {
pub:
	text  string
	error string
}

// Framer keeps what's come but isn't whole yet. `start` is where the unread
// part begins, so a chunk holding many lines is cut in one pass, not copied
// line by line (step 0's reader copied the rest for every line: O(n²)).
pub struct Framer {
pub:
	framing Framing
mut:
	buf      []u8
	start    int
	scanned  int  // where the search for the next newline goes on from
	skipping bool // dropping a line that grew past max_message, to its end
}

// new_framer is a framer with nothing read yet.
pub fn new_framer(framing Framing) Framer {
	return Framer{
		framing: framing
	}
}

// feed takes bytes as they come and returns the messages they complete.
pub fn (mut f Framer) feed(chunk []u8) []Framed {
	f.buf << chunk
	mut out := []Framed{}
	match f.framing {
		.lines { f.cut_lines(mut out) }
		.lsp { f.cut_lsp(mut out) }
	}
	f.compact()
	return out
}

// pending is how many bytes wait for the rest of their message.
pub fn (f &Framer) pending() int {
	return f.buf.len - f.start
}

fn (mut f Framer) compact() {
	if f.start == 0 {
		return
	}
	if f.start >= f.buf.len {
		f.buf.clear()
	} else {
		f.buf = f.buf[f.start..].clone()
	}
	f.scanned = if f.scanned > f.start { f.scanned - f.start } else { 0 }
	f.start = 0
}

fn (mut f Framer) cut_lines(mut out []Framed) {
	for {
		// A line arriving in many chunks is searched once, not from its
		// start at every chunk (O(n²) on a large message).
		k := index_from(f.buf, `\n`, if f.scanned > f.start { f.scanned } else { f.start })
		if k < 0 {
			f.scanned = f.buf.len
			if f.buf.len - f.start > max_message {
				// No end in sight: drop what's here and the rest of the line.
				if !f.skipping {
					out << Framed{
						error: 'a message longer than ${max_message} bytes'
					}
				}
				f.skipping = true
				f.start = f.buf.len
			}
			return
		}
		if f.skipping {
			f.skipping = false
			f.start = k + 1
			continue
		}
		mut end := k
		if end > f.start && f.buf[end - 1] == `\r` {
			end--
		}
		line := f.buf[f.start..end].bytestr()
		f.start = k + 1
		if line.trim_space() != '' {
			out << Framed{
				text: line
			}
		}
	}
}

// cut_lsp reads LSP's base protocol: headers, each `Name: value` and CRLF
// (a bare LF is taken too), a blank line, then Content-Length bytes.
fn (mut f Framer) cut_lsp(mut out []Framed) {
	for {
		// The headers end at the first empty line.
		mut i := f.start
		mut length := -1
		mut bad := ''
		mut ended := false
		for {
			k := index_from(f.buf, `\n`, i)
			if k < 0 {
				break
			}
			mut e := k
			if e > i && f.buf[e - 1] == `\r` {
				e--
			}
			header := f.buf[i..e].bytestr()
			i = k + 1
			if header == '' {
				ended = true
				break
			}
			name := header.all_before(':').trim_space().to_lower()
			value := header.all_after_first(':').trim_space()
			if !header.contains(':') {
				bad = 'a header without a colon'
			} else if name == 'content-length' {
				if value == '' || !value.bytes().all(it.is_digit()) || value.len > 10 {
					bad = 'Content-Length ${value} is not a length'
				} else {
					length = int(value.i64())
				}
			}
		}
		if !ended {
			if f.buf.len - f.start > 8192 {
				// Headers are a few dozen bytes: this is no header.
				out << Framed{
					error: 'headers longer than 8 KiB'
				}
				f.start = f.buf.len
			}
			return
		}
		if bad == '' && length < 0 {
			bad = 'no Content-Length'
		}
		if bad == '' && length > max_message {
			bad = 'a message longer than ${max_message} bytes'
		}
		if bad != '' {
			// The headers are dropped; what follows is read as a new message.
			out << Framed{
				error: bad
			}
			f.start = i
			continue
		}
		if f.buf.len - i < length {
			return
		}
		out << Framed{
			text: f.buf[i..i + length].bytestr()
		}
		f.start = i + length
	}
}

fn index_from(b []u8, c u8, from int) int {
	for i in from .. b.len {
		if b[i] == c {
			return i
		}
	}
	return -1
}

// frame wraps a message for the wire.
pub fn frame(framing Framing, text string) string {
	return match framing {
		.lines { text + '\n' }
		.lsp { 'Content-Length: ${text.len}\r\n\r\n${text}' }
	}
}
