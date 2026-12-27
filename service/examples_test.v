module service

import columns
import components
import flowsheet
import json2
import os
import reactors

// The examples that ship (M15's step 8, criterion 7): each loads in the
// file's present format, solves with no warning and is laid out whole; its
// first line is its title; the index and the README list them all, in order.
// What the application lists and draws them from, with no service and no
// solve, is written here too: the index's words, whether it has a lesson, each
// one's flowsheet as reflux/flowsheet gives it, and each stream's phase
// (ui/src/lib/examples.json). REFLUX_UI_UPDATE=1 writes it.

const examples = os.join_path(@VMODROOT, 'examples')

const example_drawings = os.join_path(@VMODROOT, 'ui', 'src', 'lib', 'examples.json')

const levels = ['Beginner', 'Intermediate', 'Advanced', 'Expert']

struct Example {
	file  string
	title string
	level string
	about string
}

fn listed_examples() ![]Example {
	return json2.decode[[]Example](os.read_file(os.join_path(examples, 'index.json'))!)!
}

const lessons = os.join_path(examples, 'lessons')

// has_lesson is whether an example has a write-up: examples/lessons/NAME.pdf,
// which tools/lessons/make.mjs makes from the folder beside it.
fn has_lesson(e Example) bool {
	return os.exists(os.join_path(lessons, e.file.all_before_last('.') + '.pdf'))
}

fn test_each_lesson_is_an_examples_and_has_its_source() {
	names := listed_examples()!.map(it.file.all_before_last('.'))
	mut pdfs := []string{}
	mut folders := []string{}
	for at in os.ls(lessons)! {
		if os.is_dir(os.join_path(lessons, at)) {
			folders << at
			for part in ['lesson.typ', 'lesson.mjs'] {
				assert os.exists(os.join_path(lessons, at, part)), '${at} has no ${part}'
			}
		} else if at.ends_with('.pdf') {
			pdfs << at.all_before_last('.')
		}
	}
	pdfs.sort()
	folders.sort()
	assert pdfs == folders
	assert pdfs.len > 0
	for name in pdfs {
		assert name in names, '${name} is a lesson for no example'
	}
}

fn test_the_index_the_folder_and_the_readme_agree() {
	list := listed_examples()!
	mut listed := list.map(it.file)
	listed.sort()
	mut there := os.ls(examples)!.filter(it.ends_with('.toml'))
	there.sort()
	assert listed == there
	readme := os.read_file(os.join_path(examples, 'README.md'))!
	mut rows := []string{}
	mut last := 0
	for e in list {
		rank := levels.index(e.level)
		assert rank >= last, '${e.file}: ${e.level} comes after ${levels[last]}'
		if rank > last || rows.len == 0 {
			rows << '## ${e.level}'
		}
		last = rank
		lesson := if has_lesson(e) {
			'[Lesson](lessons/${e.file.all_before_last('.')}.pdf) '
		} else {
			''
		}
		rows << '| [${e.title}](${e.file}) | ${e.about} | ${lesson}|'
		assert e.about.ends_with('.') && e.about.runes().len <= 64, e.file
	}
	assert readme.split_into_lines().filter(it.starts_with('## ') || it.starts_with('| [')) == rows
}

// phase_of is how a stream is drawn: by its vapour fraction, two liquids as
// one liquid; none where nothing flows.
fn phase_of(s flowsheet.StreamReport) string {
	return if !(s.molar_flow > 0) {
		'none'
	} else if s.vapour_fraction <= 0 {
		'liquid'
	} else if s.vapour_fraction >= 1 {
		'vapour'
	} else {
		'both'
	}
}

fn test_each_example_loads_solves_and_is_laid_out_and_the_drawings_are_theirs() {
	mut makers := reactors.makers()
	for kind, maker in columns.makers() {
		makers[kind] = maker
	}
	db := components.open(components.data_root(), []string{})!
	mut out := []string{}
	for e in listed_examples()! {
		text := os.read_file(os.join_path(examples, e.file))!
		lines := text.split_into_lines()
		assert lines[0] == '# ${e.title}', e.file
		assert lines[1] == '#' && lines[2].len > 2, '${e.file} says what it is'
		assert 'format = 9' in lines, e.file
		for l in lines {
			assert !l.starts_with('#') || l.runes().len <= 78, '${e.file}: ${l}'
		}
		l := flowsheet.load_text(text, dir: examples, makers: makers, db: db) or {
			assert false, '${e.file}: ${err}'
			return
		}
		r := l.report(l.solve() or {
			assert false, '${e.file}: ${err}'
			return
		})
		assert r.status == 'solved', e.file
		for u in r.units {
			assert u.warnings == [], '${e.file}: ${u.name}'
		}
		// Every unit, feed and product has its place, so it's drawn as it was laid out.
		for p in l.sheet.units {
			assert p.unit.name in l.diagram.units, '${e.file}: ${p.unit.name}'
		}
		mut taken := map[string]bool{}
		mut made := map[string]bool{}
		for p in l.sheet.units {
			for s in p.inlets {
				taken[s] = true
			}
			for s in p.outlets {
				made[s] = true
			}
		}
		for s in r.streams {
			if s.name in made && s.name in taken {
				continue
			}
			placed := l.diagram.streams[s.name] or {
				assert false, '${e.file}: ${s.name} has no place'
				return
			}
			assert placed.at != none, '${e.file}: ${s.name}'
		}
		phases := r.streams.map('${str_json(it.name)}:"${phase_of(it)}"')
		out << '{"file":${str_json(e.file)},"title":${str_json(e.title)},"level":${str_json(e.level)},"about":${str_json(e.about)},"lesson":${has_lesson(e)},"sheet":${flowsheet_json(l)},"phases":{${phases.join(',')}}}'
	}
	got := '[\n${out.join(',\n')}\n]\n'
	if os.getenv('REFLUX_UI_UPDATE') != '' {
		os.write_file(example_drawings, got)!
	}
	assert os.read_file(example_drawings)! == got, 'REFLUX_UI_UPDATE=1 writes the drawings again'
}
