module service

import flowsheet
import json2
import toml.ast

// The diagram's flowsheet (M14 step 12, D9): what the application draws,
// from the document's last load. Each unit's type and its ports in their
// order, each port's stream ("" for an open port) and where the file names
// it (the key and the place in a list that `connect` takes); the feeds and
// the products (a stream a unit makes and none takes); and [diagram]'s
// layout (D6).

// flowsheet_request is a document's flowsheet as its last load made it,
// `stale` when its text no longer loads.
fn (mut s Server) flowsheet_request(params json2.Any) !string {
	uri := s.uri_of(params)!
	st := s.state(uri) or { return 'null' }
	l := st.loaded or {
		// Said on the drawing: the one finding, which is what stops it loading
		// (an error, or a component still to be chosen).
		first := st.checked.diagnostics
		why := if first.len > 0 {
			'the file has not loaded yet: ' + first[0].message
		} else {
			'the file has not loaded yet: its diagnostics say why'
		}
		return '{"units":null,"why":${str_json(why)}}'
	}
	stale := if _ := st.checked.loaded { false } else { true }
	j := flowsheet_json(l)
	return '${j[..j.len - 1]},"stale":${stale}}'
}

// flowsheet_json is a loaded flowsheet's units, feeds, products and layout.
fn flowsheet_json(l flowsheet.Loaded) string {
	mut units := []string{}
	mut taken := map[string]bool{}
	for p in l.sheet.units {
		for name in p.inlets {
			taken[name] = true
		}
	}
	mut products := []string{}
	for i, p in l.sheet.units {
		table := unit_table(l, p.unit.name)
		mut ports := []string{}
		ins, outs := p.unit.inlet_ports(), p.unit.outlet_ports()
		for k, name in ins {
			ports << port_json(table, name, 'in', k, ins.len, p.inlets[k] or { '' })
		}
		for k, name in outs {
			stream := p.outlets[k] or { '' }
			ports << port_json(table, name, 'out', k, outs.len, stream)
			// An open port, "", makes no product.
			if stream != '' && stream !in taken && stream !in products {
				products << stream
			}
		}
		units << '{"name":${str_json(p.unit.name)},"type":${str_json(l.types[i] or { '' })},"ports":[${ports.join(',')}]}'
	}
	feeds := l.sheet.feeds.map(str_json(it.name))
	mut placed := []string{}
	for p in l.sheet.units {
		if d := l.diagram.units[p.unit.name] {
			placed << '{"name":${str_json(p.unit.name)},"at":${cell_json(d.at)},"flip":${str_json(d.flip.word())}}'
		}
	}
	mut lines := []string{}
	for name, d in l.diagram.streams {
		at := if c := d.at { cell_json(c) } else { 'null' }
		lines << '{"name":${str_json(name)},"bends":[${d.bends.map(cell_json(it)).join(',')}],"at":${at}}'
	}
	return '{"units":[${units.join(',')}],"feeds":[${feeds.join(',')}],"products":[${products.map(str_json(it)).join(',')}],"layout":{"units":[${placed.join(',')}],"streams":[${lines.join(',')}]}}'
}

fn cell_json(c flowsheet.Cell) string {
	return '[${c.x},${c.y}]'
}

// port_json is a port, the k-th of its unit's `of` inlets (dir "in") or
// outlets, its stream, and where the file names it (port_place).
fn port_json(table map[string]ast.Value, name string, dir string, k int, of int, stream string) string {
	key, n := port_place(table, name, dir, k, of)
	index := if n >= 0 { n.str() } else { 'null' }
	return '{"name":${str_json(name)},"dir":"${dir}","stream":${str_json(stream)},"key":${str_json(key)},"index":${index}}'
}

// port_place is where a unit's table names a port, the k-th of its inlets
// (dir "in") or outlets: its own key (`vapour`, a column's feed by its
// name), else its side's key, `in` or `out`, with its place in that key's
// list (in2 is `in`'s second, a column's feed in `in = [...]` its place
// among the feeds), or -1 where that key is one string (in1 as `in = "a"`).
// Section.bind reads the file so: by the side's key where it's given, and
// not left "" for a side of several ports, `of` them.
fn port_place(table map[string]ast.Value, name string, dir string, k int, of int) (string, int) {
	side := if dir == 'in' { 'in' } else { 'out' }
	if v := table[side] {
		if v is []ast.Value {
			return side, k
		}
		if of == 1 {
			return side, -1
		}
	}
	return name, -1
}

// unit_table is a unit's table in the loaded file.
fn unit_table(l flowsheet.Loaded, name string) map[string]ast.Value {
	all := l.root['unit'] or { return map[string]ast.Value{} }
	if all is map[string]ast.Value {
		t := all[name] or { return map[string]ast.Value{} }
		if t is map[string]ast.Value {
			return t
		}
	}
	return map[string]ast.Value{}
}
