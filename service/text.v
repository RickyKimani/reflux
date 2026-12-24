module service

// Positions (LSP's): a line and a character within it, counted in the
// encoding the client and server agreed at initialize. LSP's default is
// UTF-16 code units, which Monaco and VS Code count in; a client may offer
// UTF-8 bytes instead, which reflux takes when offered. Inside, every
// position is a byte offset into the document's text.

pub enum Encoding {
	utf16
	utf8
}

pub struct Position {
pub:
	line      int
	character int
}

pub struct Range {
pub:
	start Position
	end   Position
}

// Document is an open file: its text and the version the client gave it.
pub struct Document {
pub:
	uri     string
	version int
	text    string
	starts  []int // where each line starts, a byte offset
}

// new_document is a document as opened, its lines indexed.
pub fn new_document(uri string, version int, text string) Document {
	return Document{
		uri:     uri
		version: version
		text:    text
		starts:  line_starts(text)
	}
}

fn line_starts(text string) []int {
	mut s := [0]
	for i in 0 .. text.len {
		if text[i] == `\n` {
			s << i + 1
		}
	}
	return s
}

// offset is a position's byte offset. LSP says a character past its line's
// end means the end of the line, and a line past the last the text's end;
// a position inside a UTF-16 surrogate pair or a UTF-8 sequence goes to the
// code point's start.
pub fn (d &Document) offset(p Position, enc Encoding) int {
	if p.line < 0 {
		return 0
	}
	if p.line >= d.starts.len {
		return d.text.len
	}
	start := d.starts[p.line]
	mut end := if p.line + 1 < d.starts.len { d.starts[p.line + 1] - 1 } else { d.text.len }
	if end > start && d.text[end - 1] == `\r` {
		end--
	}
	mut i := start
	mut units := 0
	for i < end {
		n, w := code_point_units(d.text, i, end, enc)
		if units + w > p.character {
			break
		}
		units += w
		i += n
	}
	return i
}

// position is a byte offset's position in UTF-16 units, LSP's default.
pub fn (d &Document) position(offset int) Position {
	return d.position_in(offset, .utf16)
}

// position_in is an offset's position counted in enc's units.
pub fn (d &Document) position_in(offset int, enc Encoding) Position {
	o := if offset < 0 {
		0
	} else if offset > d.text.len {
		d.text.len
	} else {
		offset
	}
	line := line_of(d.starts, o)
	mut i := d.starts[line]
	mut units := 0
	for i < o {
		// The whole code point is read, so that an offset inside one stops at
		// its start (read only to o, it looked cut short: one invalid byte).
		n, w := code_point_units(d.text, i, d.text.len, enc)
		if i + n > o {
			break
		}
		units += w
		i += n
	}
	return Position{
		line:      line
		character: units
	}
}

// line_of is the line holding a byte offset, by bisection on the starts.
fn line_of(starts []int, offset int) int {
	mut lo, mut hi := 0, starts.len - 1
	for lo < hi {
		mid := (lo + hi + 1) / 2
		if starts[mid] <= offset {
			lo = mid
		} else {
			hi = mid - 1
		}
	}
	return lo
}

// code_point_units reads the code point at i: its bytes and its units in
// the encoding. A byte that doesn't start valid UTF-8 counts as one of each
// (it can't come from JSON, which carries only valid text).
fn code_point_units(s string, i int, end int, enc Encoding) (int, int) {
	b := s[i]
	n := if b < 0x80 {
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
	if n > 1 {
		if i + n > end {
			return 1, 1
		}
		for k in 1 .. n {
			if s[i + k] >> 6 != 0b10 {
				return 1, 1
			}
		}
	}
	return n, match enc {
		.utf8 { n }
		.utf16 {
			if n == 4 { 2 } else { 1 }
		}
	}
}

// Change is one of didChange's contentChanges: a range and its new text, or
// with no range the whole text.
pub struct Change {
pub:
	range ?Range
	text  string
}

// apply applies changes in order, as LSP says, each to the text the one
// before it left.
pub fn (d Document) apply(version int, changes []Change, enc Encoding) Document {
	mut doc := d
	for c in changes {
		r := c.range or {
			doc = new_document(d.uri, version, c.text)
			continue
		}
		mut a := doc.offset(r.start, enc)
		mut b := doc.offset(r.end, enc)
		if b < a {
			a, b = b, a
		}
		doc = new_document(d.uri, version, doc.text[..a] + c.text + doc.text[b..])
	}
	return Document{
		...doc
		version: version
	}
}
