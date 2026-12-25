module expr

// Tokens (M14 step 3, D11): an expression's parts as the parser reads them,
// for colouring it in the editor. The parser alone knows (T in degC), a
// reading on degC's scale, from 5 [in], five inches: so the parser records
// each token as it goes, and what it read before a failure stays recorded.

// TokenKind is what a token is.
pub enum TokenKind {
	number     // 240.1, as written
	unit       // a number's unit, 240.1 kJ/mol or 2 [in], or a group's, (…) [%]
	reading    // the unit a value is read on, after in: (T in degC)
	keyword    // in
	variable   // a context's variable, T, or a dotted name's variable, product.T
	constant   // a built-in constant, R
	definition // one of the file's definitions
	function   // exp, ln, log10, sqrt, abs
	family     // a family's name, p in p[CH4]
	member     // a family's member, CH4 in p[CH4]
	scope      // a dotted name's scope, product in product.T
	operator   // + − * / ^, and brackets
}

// Token is one token, by runes of the expression's text: start, and end one
// past its last.
pub struct Token {
pub:
	start int
	end   int
	kind  TokenKind
}

// tokens are an expression's tokens in the order it's read, with no context:
// a name that's no function, constant or definition is a variable (a
// family's, before [ ]), and nothing is refused for its dimension. defs are
// the file's definitions; names are the variables a context would have,
// which tell a name after a number from a unit, as parse does ("2 T"). If
// the text doesn't parse, the tokens are those read before where it stops.
pub fn tokens(text string, defs []string, names []string) []Token {
	mut p := new_parser(Context{}, defs, text)
	p.record = true
	p.free = true
	p.known_names = names
	p.parse() or {}
	return p.tokens
}

fn (mut p Parser) mark(start int, end int, kind TokenKind) {
	if p.record && end > start {
		p.tokens << Token{start, end, kind}
	}
}

// mark_bracketed marks [unit]: its brackets, and the unit inside without
// the blanks around it.
fn (mut p Parser) mark_bracketed(open int, from int, close int, kind TokenKind) {
	if !p.record {
		return
	}
	p.mark(open, open + 1, .operator)
	mut a := from
	mut b := close
	for a < b && is_space(p.runes[a]) {
		a++
	}
	for b > a && is_space(p.runes[b - 1]) {
		b--
	}
	p.mark(a, b, kind)
	p.mark(close, close + 1, .operator)
}

// retag changes the last token of one kind to another: a group's bracketed
// unit is a scale, read as a reading's is.
fn (mut p Parser) retag(from TokenKind, to TokenKind) {
	if !p.record {
		return
	}
	for k := p.tokens.len - 1; k >= 0; k-- {
		if p.tokens[k].kind == from {
			t := p.tokens[k]
			p.tokens[k] = Token{t.start, t.end, to}
			return
		}
	}
}

// mark_name marks a name read from start to end: a dotted one as its scope,
// quoted or not, and then what it names.
fn (mut p Parser) mark_name(start int, end int, kind TokenKind) {
	if !p.record {
		return
	}
	mut dot := -1
	if p.runes[start] == `'` || p.runes[start] == `"` {
		q := p.runes[start]
		mut k := start + 1
		for k < end && p.runes[k] != q {
			k++
		}
		dot = k + 1
	} else {
		for k in start .. end {
			if p.runes[k] == `.` {
				dot = k
				break
			}
		}
	}
	if dot > start && dot < end && p.runes[dot] == `.` {
		p.mark(start, dot, .scope)
		p.mark(dot + 1, end, kind)
		return
	}
	p.mark(start, end, kind)
}

// free_member reads a family's member, [key], with no context to bind it
// to: a variable of no slot, for its tokens.
fn (mut p Parser) free_member(start int) !int {
	open := p.pos
	p.pos++
	p.mark(open, open + 1, .operator)
	p.skip()
	key_at := p.pos
	c := p.peek()
	if c == `'` || c == `"` {
		p.pos++
		for p.pos < p.runes.len && p.runes[p.pos] != c {
			p.pos++
		}
		if p.pos >= p.runes.len {
			return p.fail(key_at, 'a quote with no quote to close it')
		}
		p.pos++
	} else {
		for p.pos < p.runes.len && is_name_char(p.runes[p.pos]) {
			p.pos++
		}
	}
	key_end := p.pos
	p.skip()
	if p.peek() != `]` {
		return p.fail(open, 'a [ with no ] to close it')
	}
	p.mark(key_at, key_end, .member)
	p.mark(p.pos, p.pos + 1, .operator)
	p.pos++
	return p.add(Node{
		kind:  .var
		index: -1
		text:  p.runes[start..p.pos].string()
	}, start)
}
