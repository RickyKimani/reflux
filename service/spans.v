module service

// Spans (M14 step 2, D5): every table's, key's, value's and comment's byte
// range in a flowsheet file, so that diagnostics point at what they mean
// and edits (step 4) change only the bytes they must. V's TOML parser keeps
// a position for scalars alone, and one byte late (step 0), none for keys,
// tables, arrays or inline tables, so the scanner is reflux's own. Step 0's
// spike agreed with V's parser on every scalar of 717 files; spans_test.v
// holds that on testdata/ and data/ and on fuzzed files (criterion 4).

// max_nesting is how deep arrays and inline tables may nest: flowsheet files
// nest two or three deep, and it keeps the recursion off the stack's end.
pub const max_nesting = 64

pub enum SpanKind {
	table       // [a.b]
	array_table // [[a.b]]
	entry       // key = value, in a table or an inline table
	element     // a value in an array
	comment     // # to the line's end
}

pub enum ValueKind {
	nothing // a header or a comment
	text    // any of the four kinds of string
	number  // integers and floats, inf and nan
	boolean
	datetime // dates, times, and both
	array
	inline_table
}

// KeyPart is one part of a dotted key as written, its quotes included.
pub struct KeyPart {
pub:
	name  string // unquoted
	start int
	end   int
}

// Span is one thing in the file. Offsets are bytes, end one past the last;
// lines count from 0, as LSP's do.
pub struct Span {
pub:
	kind SpanKind
	// path names it as flowsheet.Section does: keys joined by dots, unquoted,
	// an array's element or an array table's as `name[i]`.
	path  string
	keys  []KeyPart // the key, or a header's, as written; none for an element
	start int       // the value's first byte, or a header's [, or a comment's #
	end   int
	value ValueKind
	line  int
	depth int // 0 for a table's own entries; 1 and more inside an array or inline table
	// whole is the lines it takes, from the first line's start to just past
	// the last's newline (or the text's end), when it's alone on them: a
	// table's entry or a header with at most a comment after it. Else
	// [start, end). For a header it runs to the next header's line (D5's
	// remove takes a whole table).
	whole_start int
	whole_end   int
}

// ScanError is where and why the scanner stopped.
pub struct ScanError {
	Error
pub:
	offset int
	line   int
	reason string
}

// msg is the reason, with its line.
pub fn (e ScanError) msg() string {
	return 'line ${e.line + 1}: ${e.reason}'
}

struct Scanner {
	text string
mut:
	i        int
	line     int
	spans    []Span
	prefix   string
	counters map[string]int
	depth    int
}

// scan reads a file's text into its spans, in the order they're written.
pub fn scan(text string) ![]Span {
	mut s := Scanner{
		text: text
	}
	s.run()!
	s.finish_tables()
	return s.spans
}

fn (s &Scanner) peek(k int) u8 {
	j := s.i + k
	return if j >= 0 && j < s.text.len { s.text[j] } else { 0 }
}

fn (s &Scanner) fail(reason string) IError {
	return ScanError{
		offset: s.i
		line:   s.line
		reason: reason
	}
}

// fail_from is a failure of what began at start, such as a string that
// runs into a newline: marked from its first byte, on its line.
fn (s &Scanner) fail_from(start int, line int, reason string) IError {
	return ScanError{
		offset: start
		line:   line
		reason: reason
	}
}

fn (mut s Scanner) skip_ws() {
	for s.i < s.text.len && (s.text[s.i] == ` ` || s.text[s.i] == `\t`) {
		s.i++
	}
}

// comment reads a # to the line's end (not its newline) as a span.
fn (mut s Scanner) comment() {
	start := s.i
	for s.i < s.text.len && s.text[s.i] != `\n` {
		s.i++
	}
	mut end := s.i
	if end > start && s.text[end - 1] == `\r` {
		end--
	}
	s.spans << Span{
		kind:        .comment
		start:       start
		end:         end
		line:        s.line
		depth:       s.depth
		whole_start: start
		whole_end:   end
	}
}

// skip_all skips blanks, newlines and comments, keeping the comments.
fn (mut s Scanner) skip_all() {
	for s.i < s.text.len {
		c := s.text[s.i]
		if c == ` ` || c == `\t` || c == `\r` {
			s.i++
		} else if c == `\n` {
			s.i++
			s.line++
		} else if c == `#` {
			s.comment()
		} else {
			break
		}
	}
}

// gap skips blanks, newlines and comments, and says whether it crossed a
// newline.
fn (mut s Scanner) gap() bool {
	line := s.line
	s.skip_all()
	return s.line > line
}

fn is_bare(c u8) bool {
	return c.is_letter() || c.is_digit() || c == `_` || c == `-`
}

fn is_scalar(c u8) bool {
	return is_bare(c) || c == `+` || c == `.` || c == `:`
}

fn (mut s Scanner) string_lit() ! {
	start, line := s.i, s.line
	q := s.text[s.i]
	if s.peek(1) == q && s.peek(2) == q {
		s.i += 3
		for s.i < s.text.len {
			c := s.text[s.i]
			if c == `\\` && q == `"` {
				if s.peek(1) == `\n` {
					s.line++
				}
				s.i += 2
				continue
			}
			if c == `\n` {
				s.line++
			}
			if c == q && s.peek(1) == q && s.peek(2) == q {
				s.i += 3
				// It may end in one or two quotes of its own.
				for _ in 0 .. 2 {
					if s.i < s.text.len && s.text[s.i] == q {
						s.i++
					}
				}
				return
			}
			s.i++
		}
		return s.fail_from(start, line, 'a multi-line string not closed')
	}
	s.i++
	for s.i < s.text.len {
		c := s.text[s.i]
		if c == `\\` && q == `"` {
			if s.peek(1) == `\n` {
				return s.fail_from(start, line, 'a newline inside a string')
			}
			s.i += 2
			continue
		}
		if c == `\n` {
			return s.fail_from(start, line, 'a newline inside a string')
		}
		s.i++
		if c == q {
			return
		}
	}
	return s.fail_from(start, line, 'a string not closed')
}

fn (mut s Scanner) key() !KeyPart {
	c := s.peek(0)
	start := s.i
	if c == `"` || c == `'` {
		if s.peek(1) == c && s.peek(2) == c {
			return s.fail('a key cannot be a multi-line string')
		}
		s.string_lit()!
		return KeyPart{
			name:  unquote(s.text[start..s.i])
			start: start
			end:   s.i
		}
	}
	for s.i < s.text.len && is_bare(s.text[s.i]) {
		s.i++
	}
	if s.i == start {
		return s.fail('a key expected')
	}
	return KeyPart{
		name:  s.text[start..s.i]
		start: start
		end:   s.i
	}
}

fn (mut s Scanner) key_path() ![]KeyPart {
	mut keys := []KeyPart{}
	for {
		s.skip_ws()
		keys << s.key()!
		s.skip_ws()
		if s.peek(0) == `.` {
			s.i++
			continue
		}
		break
	}
	return keys
}

fn names(keys []KeyPart) string {
	return keys.map(it.name).join('.')
}

fn join(a string, b string) string {
	return if a == '' { b } else { a + '.' + b }
}

// value reads one value; kind is .entry with its key, or .element.
fn (mut s Scanner) value(kind SpanKind, path string, keys []KeyPart, line int) ! {
	c := s.peek(0)
	start := s.i
	mut vk := ValueKind.nothing
	if c == `"` || c == `'` {
		s.string_lit()!
		vk = .text
	} else if c == `[` || c == `{` {
		if s.depth >= max_nesting {
			return s.fail('nested deeper than ${max_nesting}')
		}
		// The container's span goes before what it holds.
		at := s.spans.len
		s.spans << Span{}
		s.depth++
		if c == `[` {
			s.array(path)!
			vk = .array
		} else {
			s.inline_table(path)!
			vk = .inline_table
		}
		s.depth--
		s.spans[at] = Span{
			kind:        kind
			path:        path
			keys:        keys
			start:       start
			end:         s.i
			value:       vk
			line:        line
			depth:       s.depth
			whole_start: start
			whole_end:   s.i
		}
		return
	} else {
		for s.i < s.text.len && is_scalar(s.text[s.i]) {
			s.i++
		}
		if s.i == start {
			return s.fail('a value expected')
		}
		word := s.text[start..s.i]
		// A date and a time may have a space between them (TOML 1.0).
		if is_date(word) && s.peek(0) == ` ` && s.peek(1).is_digit() {
			s.i++
			for s.i < s.text.len && is_scalar(s.text[s.i]) {
				s.i++
			}
		}
		vk = scalar_kind(s.text[start..s.i])
	}
	s.spans << Span{
		kind:        kind
		path:        path
		keys:        keys
		start:       start
		end:         s.i
		value:       vk
		line:        line
		depth:       s.depth
		whole_start: start
		whole_end:   s.i
	}
}

fn (mut s Scanner) array(path string) ! {
	s.i++
	// V reads one comma before an array's first element, [,1] and
	// [ , ], and any comma with a newline before it, [1,\n,2] and [1,\n,],
	// which TOML doesn't: the scanner reads what V reads (step 2), so that a
	// file that loads has its spans.
	mut crossed := s.gap()
	if s.peek(0) == `,` {
		s.i++
		crossed = s.gap()
	}
	mut k := 0
	for {
		for crossed && s.peek(0) == `,` {
			s.i++
			crossed = s.gap()
		}
		if s.peek(0) == `]` {
			s.i++
			return
		}
		s.value(.element, '${path}[${k}]', []KeyPart{}, s.line)!
		k++
		s.skip_all()
		if s.peek(0) == `,` {
			s.i++
			crossed = s.gap()
			continue
		}
		if s.peek(0) == `]` {
			s.i++
			return
		}
		return s.fail(', or ] expected in an array')
	}
}

fn (mut s Scanner) inline_table(path string) ! {
	s.i++
	s.skip_ws()
	if s.peek(0) == `}` {
		s.i++
		return
	}
	// And one before an inline table's first key, {,a = 1}, but not { , }.
	if s.peek(0) == `,` {
		s.i++
	}
	for {
		s.skip_ws()
		keys := s.key_path()!
		if s.peek(0) != `=` {
			return s.fail('= expected')
		}
		s.i++
		s.skip_ws()
		s.value(.entry, join(path, names(keys)), keys, s.line)!
		s.skip_ws()
		if s.peek(0) == `,` {
			s.i++
			continue
		}
		if s.peek(0) == `}` {
			s.i++
			return
		}
		return s.fail(', or } expected in an inline table')
	}
}

fn is_date(w string) bool {
	return w.len == 10 && w[4] == `-` && w[7] == `-` && w[..4].bytes().all(it.is_digit())
}

fn scalar_kind(w string) ValueKind {
	if w == 'true' || w == 'false' {
		return .boolean
	}
	if is_date(w#[..10]) || (w.len >= 5 && w[2] == `:` && w[..2].bytes().all(it.is_digit())) {
		return .datetime
	}
	return .number
}

// resolve names a header's table: a key that names an array of tables
// stands for its last element.
fn (mut s Scanner) resolve(keys []KeyPart, array bool) string {
	mut p := ''
	for k, key in keys {
		p = join(p, key.name)
		last := k == keys.len - 1
		if !last || !array {
			if n := s.counters[p] {
				if !last {
					p = '${p}[${n - 1}]'
				}
			}
		}
	}
	if array {
		n := s.counters[p] or { 0 }
		s.counters[p] = n + 1
		p = '${p}[${n}]'
	}
	return p
}

fn (s &Scanner) line_start(at int) int {
	mut i := at
	for i > 0 && s.text[i - 1] != `\n` {
		i--
	}
	return i
}

fn (mut s Scanner) run() ! {
	for {
		s.skip_all()
		if s.i >= s.text.len {
			return
		}
		line := s.line
		start := s.i
		mut at := 0
		if s.peek(0) == `[` {
			array := s.peek(1) == `[`
			s.i += if array { 2 } else { 1 }
			keys := s.key_path()!
			close := if array { ']]' } else { ']' }
			// Compared in place: a V string slice is a copy, and the rest of the
			// file copied at every header was O(n²) (step 2).
			if s.peek(0) != `]` || (array && s.peek(1) != `]`) {
				return s.fail('${close} expected')
			}
			s.i += close.len
			s.prefix = s.resolve(keys, array)
			at = s.spans.len
			s.spans << Span{
				kind:  if array { SpanKind.array_table } else { SpanKind.table }
				path:  s.prefix
				keys:  keys
				start: start
				end:   s.i
				line:  line
			}
		} else {
			keys := s.key_path()!
			if s.peek(0) != `=` {
				return s.fail('= expected')
			}
			s.i++
			s.skip_ws()
			at = s.spans.len
			s.value(.entry, join(s.prefix, names(keys)), keys, line)!
		}
		s.skip_ws()
		c := s.peek(0)
		if c != `\n` && c != `\r` && c != `#` && c != 0 {
			return s.fail('the end of the line expected')
		}
		if c == `#` {
			s.comment()
		}
		// Alone on its lines: from the first's start past the last's newline.
		mut end := s.i
		if end < s.text.len && s.text[end] == `\r` {
			end++
		}
		if end < s.text.len && s.text[end] == `\n` {
			end++
		}
		s.spans[at] = Span{
			...s.spans[at]
			whole_start: s.line_start(start)
			whole_end:   end
		}
	}
}

// finish_tables runs each header's whole to the next header's line.
fn (mut s Scanner) finish_tables() {
	mut last := -1
	for k, sp in s.spans {
		if sp.kind in [.table, .array_table] {
			if last >= 0 {
				s.spans[last] = Span{
					...s.spans[last]
					whole_end: sp.whole_start
				}
			}
			last = k
		}
	}
	if last >= 0 {
		s.spans[last] = Span{
			...s.spans[last]
			whole_end: s.text.len
		}
	}
}

// unquote is a quoted key's name: TOML's escapes in a basic string, none in
// a literal one. An escape it doesn't know is kept as written (V's parser
// refuses the file, and the scanner's job isn't to judge it).
fn unquote(q string) string {
	if q.len < 2 {
		return q
	}
	inner := q[1..q.len - 1]
	if q[0] == `'` || !inner.contains('\\') {
		return inner
	}
	mut out := []u8{cap: inner.len}
	mut i := 0
	for i < inner.len {
		c := inner[i]
		if c != `\\` || i + 1 >= inner.len {
			out << c
			i++
			continue
		}
		e := inner[i + 1]
		match e {
			`"`, `\\` { out << e }
			`n` { out << `\n` }
			`t` { out << `\t` }
			`r` { out << `\r` }
			`b` { out << 8 }
			`f` { out << 12 }
			`u`, `U` {
				// \u00e9 or \U0001F600: four or eight hexadecimal digits.
				n := if e == `u` { 4 } else { 8 }
				if code := code_point(inner, i + 2, n) {
					out << utf32_to_str(code).bytes()
					i += 2 + n
					continue
				}
				out << c
				out << e
			}
			else {
				out << c
				out << e
			}
		}
		i += 2
	}
	return out.bytestr()
}

// code_point is the character n hexadecimal digits at i name, or none if
// they aren't there or name none: past 10FFFF, or half a surrogate pair.
fn code_point(s string, i int, n int) ?u32 {
	if i + n > s.len {
		return none
	}
	mut code := u32(0)
	for k in i .. i + n {
		if !s[k].is_hex_digit() {
			return none
		}
		digit := if s[k].is_digit() { s[k] - `0` } else { (s[k] | 0x20) - `a` + 10 }
		code = code * 16 + digit
	}
	if code > 0x10ffff || (code >= 0xd800 && code < 0xe000) {
		return none
	}
	return code
}

// Lookups.

// find is the span with a path, of a kind other than a comment: an entry or
// element, else a table's header.
pub fn find(spans []Span, path string) ?Span {
	mut header := ?Span(none)
	for sp in spans {
		if sp.path != path || sp.kind == .comment {
			continue
		}
		if sp.kind in [.entry, .element] {
			return sp
		}
		if header == none {
			header = sp
		}
	}
	return header
}

// nearest is the span a path names, or the nearest one holding it: a key
// that's missing is reported at its table.
pub fn nearest(spans []Span, path string) ?Span {
	mut p := path
	for p != '' {
		if sp := find(spans, p) {
			return sp
		}
		if p.ends_with(']') {
			p = p.all_before_last('[')
		} else if p.contains('.') {
			p = p.all_before_last('.')
		} else {
			break
		}
	}
	return none
}
