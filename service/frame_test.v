module service

// The framers (M14's D4), fed whole, in pieces and a byte at a time.

fn feed_all(mut f Framer, chunks []string) []Framed {
	mut out := []Framed{}
	for c in chunks {
		out << f.feed(c.bytes())
	}
	return out
}

fn bytewise(framing Framing, text string) []Framed {
	mut f := new_framer(framing)
	mut out := []Framed{}
	for b in text.bytes() {
		out << f.feed([b])
	}
	return out
}

fn test_lines_are_cut_wherever_the_chunks_end() {
	text := '{"a":1}\r\n\n  \n{"b":"x\\ny"}\n{"c":'
	for framed in [feed_all(mut new_framer(.lines), [text]), bytewise(.lines, text),
		feed_all(mut new_framer(.lines), ['{"a":1}\r', '\n\n  \n{"b":"x\\n', 'y"}\n{"c":'])] {
		assert framed.map(it.text) == ['{"a":1}', '{"b":"x\\ny"}']
		assert framed.all(it.error == '')
	}
	mut f := new_framer(.lines)
	f.feed(text.bytes())
	// What's left waits: the unfinished message, and nothing before it.
	assert f.pending() == '{"c":'.len
	assert f.feed('2}\n'.bytes()).map(it.text) == ['{"c":2}']
	assert f.pending() == 0
}

fn test_a_line_past_the_limit_is_refused_once_and_the_next_is_read() {
	mut f := new_framer(.lines)
	big := []u8{len: max_message + 10, init: `x`}
	first := f.feed(big)
	assert first.len == 1 && first[0].error.contains('longer than')
	assert f.pending() == 0, 'nothing of it is kept'
	assert f.feed('xxxx'.bytes()).len == 0, 'the rest of the line is dropped, not refused again'
	assert f.feed('yy\n{"ok":1}\n'.bytes()).map(it.text) == ['{"ok":1}']
}

fn test_lsp_frames_by_content_length() {
	body := '{"jsonrpc":"2.0","method":"x","params":{"s":"\r\n"}}'
	one := 'Content-Length: ${body.len}\r\nContent-Type: application/vscode-jsonrpc; charset=utf-8\r\n\r\n${body}'
	text := one + one
	for framed in [feed_all(mut new_framer(.lsp), [text]), bytewise(.lsp, text)] {
		assert framed.map(it.text) == [body, body]
		assert framed.all(it.error == '')
	}
	// A bare LF ends a header too, and the name's case doesn't matter.
	lf := 'content-length: 2\n\n{}'
	assert feed_all(mut new_framer(.lsp), [lf]).map(it.text) == ['{}']
	assert frame(.lsp, body) == 'Content-Length: ${body.len}\r\n\r\n${body}'
	assert frame(.lines, body) == body + '\n'
}

fn test_lsp_bad_headers_are_refused_and_reading_goes_on() {
	cases := {
		'Content-Length: x\r\n\r\n':                  'not a length'
		'Content-Length: -2\r\n\r\n':                 'not a length'
		'Content-Type: a\r\n\r\n':                    'no Content-Length'
		'garbage\r\n\r\n':                            'without a colon'
		'Content-Length: 99999999999\r\n\r\n':        'not a length'
		'Content-Length: ${max_message + 1}\r\n\r\n': 'longer than'
	}
	for head, why in cases {
		framed := feed_all(mut new_framer(.lsp), [head + 'Content-Length: 2\r\n\r\n{}'])
		assert framed.len == 2, head
		assert framed[0].error.contains(why), '${head}: ${framed[0].error}'
		assert framed[1].text == '{}'
	}
	mut f := new_framer(.lsp)
	refused := f.feed([]u8{len: 9000, init: `a`})
	assert refused.len == 1 && refused[0].error.contains('8 KiB')
	assert f.pending() == 0
}

fn test_a_large_line_in_many_chunks_is_searched_once() {
	// 32 MiB in 64 KiB chunks, as serve reads stdin: searched from its start
	// at every chunk, that's 256 searches of up to 32 MiB, seconds even under
	// gcc; searched once, a few milliseconds. The count of bytes looked at is
	// held, not the time.
	mut f := new_framer(.lines)
	chunk := []u8{len: 65536, init: `x`}
	for _ in 0 .. 512 {
		assert f.feed(chunk).len == 0
		assert f.scanned == f.buf.len, 'the search goes on from where it stopped'
	}
	got := f.feed('}\n'.bytes())
	assert got.len == 1 && got[0].text.len == 512 * 65536 + 1
	assert f.pending() == 0 && f.scanned == 0
}

fn test_a_line_of_exactly_the_limit_is_a_message() {
	// The limit is a line's bytes, its newline aside: max_message is read,
	// one more refused.
	mut f := new_framer(.lines)
	assert f.feed([]u8{len: max_message, init: `x`}).len == 0, 'not refused yet'
	got := f.feed('\n'.bytes())
	assert got.len == 1 && got[0].error == '' && got[0].text.len == max_message
}

fn test_a_refused_line_is_refused_once_however_long() {
	mut f := new_framer(.lines)
	assert f.feed([]u8{len: max_message + 1, init: `x`}).len == 1
	// Another limit's worth with no newline: still the same line, dropped.
	assert f.feed([]u8{len: max_message + 1, init: `x`}).len == 0
	assert f.feed('\n{}\n'.bytes()).map(it.text) == ['{}']
}
