module flowsheet

import math

// Flashes keeps feeds' flashes from one load of a file to the next, for an
// editor that loads the file again at each keystroke to check it (M14 step
// 2): a 1,050-unit file's 150 feeds were most of its load. A feed is found
// again by its model's name, its specification and its flows, each the
// number read, to the bit, so a kept stream is the one its flash gives
// (Stream's fields are immutable, so it's shared, not copied). The fluids
// are taken to be the same while what they're built from reads the same:
// the file's format, its directory and every top-level table but those
// that build no fluid; else the kept flashes go. One Flashes serves one
// caller's loads, on one thread, with one database.
@[heap]
pub struct Flashes {
mut:
	models  string
	streams map[string]Stream
	used    map[string]bool
}

// new_flashes is an empty cache of feeds' flashes.
pub fn new_flashes() &Flashes {
	return &Flashes{}
}

// len is how many flashes are kept.
pub fn (f &Flashes) len() int {
	return f.streams.len
}

// begin starts a load whose fluids are built from models, forgetting every
// flash if that's changed.
fn (mut f Flashes) begin(models string) {
	if models != f.models {
		f.streams = map[string]Stream{}
		f.models = models
	}
	f.used = map[string]bool{}
}

// get is a kept flash, marked used.
fn (mut f Flashes) get(key string) ?Stream {
	s := f.streams[key] or { return none }
	f.used[key] = true
	return s
}

// keep keeps a flash, marked used.
fn (mut f Flashes) keep(key string, s Stream) Stream {
	f.streams[key] = s
	f.used[key] = true
	return s
}

// sweep forgets the flashes a load that succeeded didn't use: what was
// edited away. A load that fails stops part way, so keeps them all.
fn (mut f Flashes) sweep() {
	for key in f.streams.keys() {
		if key !in f.used {
			f.streams.delete(key)
		}
	}
}

// flash_key is a feed's specification, to the bit.
fn flash_key(model string, kind string, flows []f64, a f64, b f64) string {
	mut parts := [model, kind, math.f64_bits(a).hex(), math.f64_bits(b).hex()]
	for x in flows {
		parts << math.f64_bits(x).hex()
	}
	return parts.join('|')
}
