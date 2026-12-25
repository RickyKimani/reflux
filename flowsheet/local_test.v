module flowsheet

// A net's own graph (M14 step 17): its units numbered in the flowsheet's
// order, the edges between them in the whole graph's order (a spec's link,
// numbered after every stream, after them too), and a unit marked fed where
// a stream, never a link, comes in from outside. The plans stay the whole
// graph's, so the goldens and graph_test hold the rest.

fn test_a_nets_graph_keeps_the_whole_graphs_order() {
	// 0 -> 1 -> 2 -> 1, a stream from 3 into 2, and a link 1 -> 2 after
	// every stream: unit 1's out list is [s12, link], unit 2's [s21].
	streams := [
		Edge{
			from: 0
			to:   1
			name: 'a'
		},
		Edge{
			from: 1
			to:   2
			name: 'b'
		},
		Edge{
			from: 2
			to:   1
			name: 'c'
		},
		Edge{
			from: 3
			to:   2
			name: 'd'
		},
	]
	g := new_graph(4, streams, []bool{len: 4}).with_links([
		Link{
			from: 1
			to:   2
			spec: 0
			name: 's'
		},
	])
	group := [1, 2]
	inside := g.mask(group)
	mut at := []int{len: g.n}
	l := g.local(group, inside, mut at)
	assert l.edges == [1, 2, 4], "the whole graph's order, the link last: ${l.edges}"
	assert l.g.edges.map('${it.from}${it.to}${it.name}') == ['01b', '10c', '01s']
	assert l.g.edges.map(it.link) == [-1, -1, 0]
	// Fed: unit 1 by stream a from unit 0, unit 2 by stream d from unit 3.
	assert l.g.fed == [true, true]
	// A link from outside feeds nothing.
	h := new_graph(3, [
		Edge{
			from: 1
			to:   2
			name: 'b'
		},
		Edge{
			from: 2
			to:   1
			name: 'c'
		},
	], []bool{len: 3}).with_links([
		Link{
			from: 0
			to:   1
			spec: 0
			name: 's'
		},
	])
	mut at2 := []int{len: h.n}
	k := h.local(group, h.mask(group), mut at2)
	assert k.g.fed == [false, false]
	assert k.edges == [0, 1]
}
