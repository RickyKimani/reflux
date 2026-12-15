module service

// Positions in UTF-16 units and UTF-8 bytes, and incremental changes, as
// LSP defines them.

fn test_positions_count_utf16_units_or_utf8_bytes() {
	// 'é' is 2 bytes and 1 unit; '😀' 4 bytes and 2 units (a surrogate pair).
	d := new_document('f', 1, 'aé😀b\r\nline two\nlast')
	assert d.starts == [0, 10, 19]
	assert d.offset(Position{0, 0}, .utf16) == 0
	assert d.offset(Position{0, 2}, .utf16) == 3 // after é
	assert d.offset(Position{0, 4}, .utf16) == 7 // after 😀
	assert d.offset(Position{0, 3}, .utf16) == 3, 'inside the pair goes to its start'
	assert d.offset(Position{0, 5}, .utf16) == 8
	assert d.offset(Position{0, 99}, .utf16) == 8, 'past the end is the end, before CR'
	assert d.offset(Position{0, 7}, .utf8) == 7
	assert d.offset(Position{0, 5}, .utf8) == 3, 'inside a sequence goes to its start'
	assert d.offset(Position{1, 4}, .utf16) == 14
	assert d.offset(Position{2, 4}, .utf16) == d.text.len
	assert d.offset(Position{9, 0}, .utf16) == d.text.len
	assert d.offset(Position{-1, 3}, .utf16) == 0
	for off in [0, 1, 3, 7, 8, 10, 14, 19, d.text.len] {
		for enc in [Encoding.utf16, .utf8] {
			p := d.position_in(off, enc)
			assert d.offset(p, enc) == off, '${off} ${enc}'
		}
	}
	assert d.position(7) == Position{0, 4}
	assert d.position_in(7, .utf8) == Position{0, 7}
	assert d.position(1000) == Position{2, 4}
}

fn test_changes_apply_in_order_each_on_the_text_before() {
	d := new_document('f', 1, 'abc\ndef\n')
	e := d.apply(2, [
		Change{
			range: Range{Position{0, 1}, Position{1, 1}}
			text:  'X'
		},
		Change{
			range: Range{Position{0, 0}, Position{0, 0}}
			text:  '😀'
		},
		Change{
			range: Range{Position{0, 3}, Position{0, 3}}
			text:  '!'
		},
	], .utf16)
	assert e.text == '😀a!Xef\n' // the pair is two units, so 3 is after a
	assert e.version == 2
	assert e.starts == line_starts(e.text)
	whole := e.apply(3, [Change{
		text: 'new'
	}], .utf16)
	assert whole.text == 'new' && whole.version == 3 && whole.uri == 'f'
	// A range given end first is taken as written backwards.
	back := d.apply(2, [Change{
		range: Range{Position{0, 2}, Position{0, 0}}
		text:  ''
	}], .utf16)
	assert back.text == 'c\ndef\n'
}

fn test_invalid_utf8_counts_a_unit_a_byte() {
	d := new_document('f', 1, [u8(`a`), 0xff, 0xe2, 0x82, `b`].bytestr())
	assert d.offset(Position{0, 2}, .utf16) == 2
	assert d.offset(Position{0, 4}, .utf16) == 4
	assert d.position(5) == Position{0, 5}
}

fn test_an_offset_inside_a_code_point_is_its_start() {
	d := new_document('f', 1, 'aé😀b')
	// é is bytes 1–2, 😀 3–6: an offset inside either is the code point's
	// position, not one past it.
	assert d.position(2) == Position{0, 1}
	assert d.position(5) == Position{0, 2}
	assert d.position_in(5, .utf8) == Position{0, 3}
	// A lead byte whose first continuation isn't one: one unit, one byte.
	bad := new_document('f', 1, [u8(`a`), 0xc3, `A`, `b`].bytestr())
	assert bad.offset(Position{0, 2}, .utf16) == 2
	assert bad.offset(Position{0, 3}, .utf8) == 3
	// A character of 0, or less, is the line's start.
	two := new_document('f', 1, 'x\nyz')
	assert two.offset(Position{1, 0}, .utf16) == 2
	assert two.offset(Position{1, -4}, .utf16) == 2
}
