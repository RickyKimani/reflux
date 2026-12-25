module service

import json2

// The language methods' requests and answers (M14 step 3), in LSP's shapes.

// at is a request's document and the byte offset of its position.
fn (mut s Server) at(params json2.Any) !(string, int) {
	td := need_object(params, '', 'textDocument')!
	uri := need_string(td, 'textDocument.', 'uri')!
	doc := s.docs[uri] or { return rpc_error(invalid_params, '${uri} is not open') }
	p := need_position(params, '', 'position')!
	return uri, doc.offset(p, s.encoding)
}

fn (mut s Server) uri_of(params json2.Any) !string {
	td := need_object(params, '', 'textDocument')!
	uri := need_string(td, 'textDocument.', 'uri')!
	if uri !in s.docs {
		return rpc_error(invalid_params, '${uri} is not open')
	}
	return uri
}

fn (s &Server) range_json(uri string, start int, end int) string {
	doc := s.docs[uri] or { return 'null' }
	a := doc.position_in(start, s.encoding)
	b := doc.position_in(end, s.encoding)
	return '{"start":{"line":${a.line},"character":${a.character}},"end":{"line":${b.line},"character":${b.character}}}'
}

fn (s &Server) location_json(uri string, start int, end int) string {
	return '{"uri":${str_json(uri)},"range":${s.range_json(uri, start, end)}}'
}

fn (mut s Server) tokens_request(params json2.Any) !string {
	uri := s.uri_of(params)!
	doc := s.docs[uri] or { return 'null' }
	st := s.state(uri) or { return 'null' }
	data := encode(&doc, semantic_tokens(doc.text, st), s.encoding)
	return '{"data":[${data.map(it.str()).join(',')}]}'
}

fn (mut s Server) hover_request(params json2.Any) !string {
	uri, offset := s.at(params)!
	h := s.hover(uri, offset) or { return 'null' }
	return '{"contents":{"kind":"markdown","value":${str_json(h.text)}},"range":${s.range_json(uri, h.start, h.end)}}'
}

fn (mut s Server) completion_request(params json2.Any) !string {
	uri, offset := s.at(params)!
	items := s.complete(uri, offset)
	mut out := []string{cap: items.len}
	for it in items {
		out << '{"label":${str_json(it.label)},"kind":${it.kind},"detail":${str_json(it.detail)}}'
	}
	return '{"isIncomplete":false,"items":[${out.join(',')}]}'
}

fn (mut s Server) definition_request(params json2.Any) !string {
	uri, offset := s.at(params)!
	d := s.definition_of(uri, offset) or { return 'null' }
	return s.location_json(uri, d.start, d.end)
}

fn (mut s Server) references_request(params json2.Any) !string {
	uri, offset := s.at(params)!
	mut declaration := false
	if ctx := field(params, 'context') {
		if v := field(ctx, 'includeDeclaration') {
			if v is bool {
				declaration = v
			}
		}
	}
	refs := s.references_of(uri, offset, declaration)
	return '[${refs.map(s.location_json(uri, it.start, it.end)).join(',')}]'
}

fn (mut s Server) symbols_request(params json2.Any) !string {
	uri := s.uri_of(params)!
	doc := s.docs[uri] or { return 'null' }
	st := s.state(uri) or { return 'null' }
	return '[${outline(doc.text, st).map(s.symbol_json(uri, it)).join(',')}]'
}

fn (s &Server) symbol_json(uri string, sym Symbol) string {
	children := sym.children.map(s.symbol_json(uri, it)).join(',')
	return '{"name":${str_json(sym.name)},"detail":${str_json(sym.detail)},"kind":${sym.kind},"range":${s.range_json(uri, sym.start, sym.end)},"selectionRange":${s.range_json(uri, sym.sel_from, sym.sel_to)},"children":[${children}]}'
}
