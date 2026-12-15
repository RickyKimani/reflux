// spans is M14 step 0's spike on spans: a scanner giving every table's,
// key's and value's byte range in a TOML file, checked against V's own
// TOML parser, which keeps a position for scalars only (token.Pos: byte
// offset, length, line, column), none for keys, tables, arrays or inline
// tables.
//
//   v run spike/m14/spans/spans.v [ROOT ...]
//
// Every .toml under each ROOT (by default testdata and data) is scanned and
// parsed; each scalar V knows must be one of the scanner's values with the
// same path and the same first and last byte.
module main

import os
import time
import toml
import toml.ast

struct Span {
	path      string
	kind      string // 'table', 'array_table' or 'value'
	start     int    // first byte of the value, or of the header's [
	end       int    // one past its last byte
	key_start int
	key_end   int
	line      int
}

struct Scanner {
	text string
mut:
	i        int
	line     int = 1
	spans    []Span
	prefix   string
	counters map[string]int
}

fn (s &Scanner) peek(k int) u8 {
	j := s.i + k
	return if j < s.text.len { s.text[j] } else { 0 }
}

fn (mut s Scanner) skip_ws() {
	for s.i < s.text.len && (s.text[s.i] == ` ` || s.text[s.i] == `\t`) {
		s.i++
	}
}

// skip_all skips blanks, newlines and comments.
fn (mut s Scanner) skip_all() {
	for s.i < s.text.len {
		c := s.text[s.i]
		if c == ` ` || c == `\t` || c == `\r` {
			s.i++
		} else if c == `\n` {
			s.i++
			s.line++
		} else if c == `#` {
			for s.i < s.text.len && s.text[s.i] != `\n` {
				s.i++
			}
		} else {
			break
		}
	}
}

fn is_bare(c u8) bool {
	return c.is_letter() || c.is_digit() || c == `_` || c == `-`
}

fn is_scalar(c u8) bool {
	return is_bare(c) || c == `+` || c == `.` || c == `:`
}

fn (mut s Scanner) fail(what string) IError {
	return error('line ${s.line}: ${what}')
}

fn (mut s Scanner) string_lit() ! {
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
				// a string may end in one or two quotes of its own
				for _ in 0 .. 2 {
					if s.i < s.text.len && s.text[s.i] == q {
						s.i++
					}
				}
				return
			}
			s.i++
		}
		return s.fail('a multi-line string not closed')
	}
	s.i++
	for s.i < s.text.len {
		c := s.text[s.i]
		if c == `\\` && q == `"` {
			s.i += 2
			continue
		}
		if c == `\n` {
			return s.fail('a newline inside a string')
		}
		s.i++
		if c == q {
			return
		}
	}
	return s.fail('a string not closed')
}

fn (mut s Scanner) key() !string {
	c := s.peek(0)
	start := s.i
	if c == `"` || c == `'` {
		s.string_lit()!
		return s.text[start + 1..s.i - 1]
	}
	for s.i < s.text.len && is_bare(s.text[s.i]) {
		s.i++
	}
	if s.i == start {
		return s.fail('a key expected')
	}
	return s.text[start..s.i]
}

// key_path reads a dotted key; it returns the keys and the end of the last.
fn (mut s Scanner) key_path() !([]string, int) {
	mut keys := []string{}
	mut end := s.i
	for {
		s.skip_ws()
		keys << s.key()!
		end = s.i
		s.skip_ws()
		if s.peek(0) == `.` {
			s.i++
			continue
		}
		break
	}
	return keys, end
}

fn join(a string, b string) string {
	return if a == '' { b } else { a + '.' + b }
}

fn (mut s Scanner) value(path string, key_start int, key_end int, line int) ! {
	c := s.peek(0)
	start := s.i
	if c == `"` || c == `'` {
		s.string_lit()!
	} else if c == `[` {
		s.i++
		mut k := 0
		for {
			s.skip_all()
			if s.peek(0) == `]` {
				s.i++
				break
			}
			s.value('${path}[${k}]', key_start, key_end, s.line)!
			k++
			s.skip_all()
			if s.peek(0) == `,` {
				s.i++
				continue
			}
			if s.peek(0) == `]` {
				s.i++
				break
			}
			return s.fail(', or ] expected in an array')
		}
	} else if c == `{` {
		s.i++
		s.skip_ws()
		if s.peek(0) == `}` {
			s.i++
		} else {
			for {
				s.skip_ws()
				ks := s.i
				keys, ke := s.key_path()!
				if s.peek(0) != `=` {
					return s.fail('= expected')
				}
				s.i++
				s.skip_ws()
				s.value(join(path, keys.join('.')), ks, ke, s.line)!
				s.skip_ws()
				if s.peek(0) == `,` {
					s.i++
					continue
				}
				if s.peek(0) == `}` {
					s.i++
					break
				}
				return s.fail(', or } expected in an inline table')
			}
		}
	} else {
		for s.i < s.text.len && is_scalar(s.text[s.i]) {
			s.i++
		}
		if s.i == start {
			return s.fail('a value expected')
		}
	}
	s.spans << Span{
		path:      path
		kind:      'value'
		start:     start
		end:       s.i
		key_start: key_start
		key_end:   key_end
		line:      line
	}
}

// resolve names a header's table: a key that names an array of tables
// stands for its last element.
fn (mut s Scanner) resolve(keys []string, array bool) string {
	mut p := ''
	for k, key in keys {
		p = join(p, key)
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

fn (mut s Scanner) scan() ! {
	for {
		s.skip_all()
		if s.i >= s.text.len {
			break
		}
		line := s.line
		start := s.i
		if s.peek(0) == `[` {
			array := s.peek(1) == `[`
			s.i += if array { 2 } else { 1 }
			ks := s.i
			keys, ke := s.key_path()!
			close := if array { ']]' } else { ']' }
			if !s.text[s.i..].starts_with(close) {
				return s.fail('${close} expected')
			}
			s.i += close.len
			s.prefix = s.resolve(keys, array)
			s.spans << Span{
				path:      s.prefix
				kind:      if array { 'array_table' } else { 'table' }
				start:     start
				end:       s.i
				key_start: ks
				key_end:   ke
				line:      line
			}
		} else {
			ks := s.i
			keys, ke := s.key_path()!
			if s.peek(0) != `=` {
				return s.fail('= expected')
			}
			s.i++
			s.skip_ws()
			s.value(join(s.prefix, keys.join('.')), ks, ke, line)!
		}
		s.skip_ws()
		c := s.peek(0)
		if c != `\n` && c != `\r` && c != `#` && c != 0 {
			return s.fail('the end of the line expected')
		}
	}
}

struct Known {
	start int
	len   int
	line  int
	col   int
}

fn walk(v ast.Value, path string, mut out map[string]Known) {
	match v {
		map[string]ast.Value {
			for k, x in v {
				walk(x, join(path, k), mut out)
			}
		}
		[]ast.Value {
			for i, x in v {
				walk(x, '${path}[${i}]', mut out)
			}
		}
		ast.Quoted {
			out[path] = Known{v.pos.pos, v.pos.len, v.pos.line_nr, v.pos.col}
		}
		ast.Number {
			out[path] = Known{v.pos.pos, v.pos.len, v.pos.line_nr, v.pos.col}
		}
		ast.Bool {
			out[path] = Known{v.pos.pos, v.pos.len, v.pos.line_nr, v.pos.col}
		}
		ast.Date {
			out[path] = Known{v.pos.pos, v.pos.len, v.pos.line_nr, v.pos.col}
		}
		ast.DateTime {
			out[path] = Known{v.pos.pos, v.pos.len, v.pos.line_nr, v.pos.col}
		}
		ast.Time {
			out[path] = Known{v.pos.pos, v.pos.len, v.pos.line_nr, v.pos.col}
		}
		ast.Null {}
	}
}

fn main() {
	mut roots := os.args[1..].clone()
	if roots.len == 0 {
		roots = ['testdata', 'data']
	}
	mut files := []string{}
	for root in roots {
		files << os.walk_ext(root, '.toml')
	}
	files.sort()
	mut n_files := 0
	mut n_values := 0
	mut n_same := 0
	mut refused_both := 0
	mut problems := []string{}
	mut scan_time := time.Duration(0)
	mut parse_time := time.Duration(0)
	mut biggest := 0
	mut biggest_name := ''
	for f in files {
		text := os.read_file(f) or { continue }
		n_files++
		sw := time.new_stopwatch()
		mut s := Scanner{
			text: text
		}
		mut scan_err := ''
		s.scan() or { scan_err = err.msg() }
		scan_time += sw.elapsed()
		sw2 := time.new_stopwatch()
		doc := toml.parse_text(text) or {
			parse_time += sw2.elapsed()
			if scan_err == '' {
				problems << '${f}: V refuses (${err.msg()}); the scanner reads it'
			} else {
				refused_both++
			}
			continue
		}
		parse_time += sw2.elapsed()
		if scan_err != '' {
			problems << '${f}: the scanner refuses (${scan_err}); V reads it'
			continue
		}
		if text.len > biggest {
			biggest = text.len
			biggest_name = f
		}
		mut known := map[string]Known{}
		walk(doc.ast.table, '', mut known)
		mut ours := map[string]Span{}
		for sp in s.spans {
			if sp.kind == 'value' {
				ours[sp.path] = sp
			}
		}
		for path, k in known {
			n_values++
			sp := ours[path] or {
				problems << '${f}: ${path} V has, the scanner not'
				continue
			}
			// V 0.5.2 counts its offset one past the scanner's (token.Pos.pos)
			if sp.start + 1 == k.start && sp.end - sp.start == k.len {
				n_same++
			} else {
				problems << '${f}: ${path} V [${k.start}, ${k.start + k.len}) line ${k.line} col ${k.col}, scanner [${sp.start}, ${sp.end}) "${text[sp.start..sp.end]}"'
			}
		}
	}
	println('files: ${n_files}, refused by both: ${refused_both}')
	println('scalars V knows: ${n_values}, same span in the scanner: ${n_same}')
	println('time: scanner ${scan_time.milliseconds()} ms, V parser ${parse_time.milliseconds()} ms')
	println('largest file: ${biggest_name} (${biggest} bytes)')
	println('problems: ${problems.len}')
	for p in problems#[..40] {
		println('  ${p}')
	}
}
