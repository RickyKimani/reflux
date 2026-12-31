// How the guide looks, and what its pages are made of. A unit's page or a
// chapter imports this and holds only its words. The colours, type and logo are
// the application's and the lessons' (examples/lessons/lesson.typ in reflux).

#let ink = rgb("#16181b")
#let grey = rgb("#4b5159")
#let rule = rgb("#d4d7dc")
#let wash = rgb("#f4f5f7")
#let liquid = rgb("#0e6e78")
#let vapour = rgb("#b54708")

/// What the application has, read from its own source by tools/facts.mjs.
#let app = json("facts/app.json")
/// The one part being compiled, or none for the whole guide.
#let only = sys.inputs.at("only", default: none)

// ---- numbers, from a report (reflux solve --json) ----

#let report(part, run: "base") = json("/" + part + "/results/" + run + ".json")
#let unit-report(type, run: "base") = report("units/" + type, run: run)
#let stream(r, name) = r.streams.find(s => s.name == name)
#let unit(r, name) = r.units.find(u => u.name == name)
/// A stream's mole fraction of one component.
#let fraction(r, name, component) = {
  let i = r.components.position(c => c.name == component)
  stream(r, name).mole_fractions.at(i)
}
/// A unit's heat or work, W, by what the report calls it.
#let energy(r, name, what: none) = {
  let all = unit(r, name).energy
  (if what == none { all.first() } else { all.find(e => e.name == what) }).rate
}

/// A unit's heat or work as an expression names it, which the report must have.
#let variable(r, name) = {
  let (u, what) = name.split(".")
  assert(unit(r, u).energy.any(e => e.name == what), message: "no " + name + " in this report")
  raw(name)
}

/// A number to so many decimals, with a true minus sign and thin spaces in thousands.
#let fixed(x, digits) = {
  let r = calc.round(float(x), digits: digits)
  let parts = str(calc.abs(r)).split(".")
  let whole = parts.at(0)
  if whole.len() > 4 {
    let n = calc.rem(whole.len(), 3)
    let groups = if n > 0 { (whole.slice(0, n),) } else { () }
    for i in range(n, whole.len(), step: 3) { groups.push(whole.slice(i, i + 3)) }
    whole = groups.join("\u{202f}")
  }
  let after = if parts.len() > 1 { parts.at(1) } else { "" }
  (if r < 0 { "−" } else { "" }) + whole + if digits > 0 { "." + after + "0" * (digits - after.len()) }
}
#let percent(x, digits: 0) = fixed(100 * x, digits) + "%"
#let celsius(kelvin, digits: 0) = fixed(kelvin - 273.15, digits) + " °C"
#let bar(pa, digits: 0) = fixed(pa / 1e5, digits) + " bar"
#let kilowatts(w, digits: 0) = fixed(w / 1000, digits) + " kW"
#let megawatts(w, digits: 1) = fixed(w / 1e6, digits) + " MW"
#let kmolh(s, digits: 1) = fixed(s.molar_flow * 3.6, digits) + " kmol/h"

/// What the words say of reflux's answers, beside the numbers they read: a page
/// whose words have stopped being true doesn't compile.
#let sure(words, holds) = assert(holds, message: "this is no longer so: " + words)
#let close-to(a, b, within) = calc.abs(a - b) <= within

// ---- words ----

/// A word as the application's window has it.
#let ui(body) = strong(body)
/// A key to press.
#let key(body) = box(
  fill: wash,
  stroke: 0.5pt + rgb("#a8adb4"),
  radius: 2pt,
  inset: (x: 3.5pt),
  outset: (y: 2.2pt),
  text(size: 0.86em, body),
)
/// Keys to press together, on one line: `keys[Ctrl][E]`.
#let keys(..all) = box(all.pos().map(key).join([+]))
/// A unit's or a chapter's name, and its page: `see("flash_drum")`.
#let see(name, body: none) = context {
  let there = query(label("part-" + name))
  let words = if body != none {
    body
  } else if name in app.units {
    lower(app.units.at(name).name.first()) + app.units.at(name).name.slice(1)
  } else if there.len() > 0 {
    there.first().body
  } else {
    name
  }
  let words = if type(words) == str and name in ("cstr", "pfr") {
    upper(words)
  } else if type(words) == str and name == "gibbs_reactor" {
    "Gibbs reactor"
  } else if type(words) == str and name == "python" {
    "Python unit"
  } else {
    words
  }
  if there.len() > 0 {
    link(there.first().location())[#words #text(
        fill: grey,
        size: 0.9em,
      )[(page #counter(page).at(there.first().location()).first())]]
  } else {
    words
  }
}

// ---- the page ----

#let page-foot = context {
  set text(size: 8pt, fill: grey)
  grid(
    columns: (1fr, auto),
    [reflux user guide, for reflux #app.reflux.split(".").slice(0, 2).join(".")], counter(page).display("1"),
  )
}
/// The chapter's name, but not above its own title or a part's.
#let page-head = context {
  let here-now = here().page()
  if query(selector.or(heading.where(level: 1), heading.where(level: 2))).any(h => h.location().page() == here-now) {
    return
  }
  let before = query(heading.where(level: 2).before(here()))
  if before.len() == 0 { return }
  set text(size: 8pt, fill: grey)
  align(right, before.last().body)
}

#let guide(body) = {
  set document(title: "reflux user guide", author: "reflux", date: none) // the same bytes whenever it's compiled
  set page(paper: "a4", margin: (x: 22mm, top: 20mm, bottom: 19mm), header: page-head, footer: page-foot)
  set text(font: "IBM Plex Sans", size: 9.6pt, fill: ink, lang: "en", region: "GB")
  set par(leading: 0.66em, spacing: 1.1em)
  set enum(spacing: 0.85em, numbering: n => text(fill: liquid, weight: 600, str(n)))
  set list(spacing: 0.75em, marker: text(fill: grey, "–"))
  show raw: set text(font: "IBM Plex Mono", size: 1.14em) // of the 0.8em Typst gives it
  // A short piece of the file stays on one line: `"2 m^3"`.
  show raw.where(block: false): it => if it.text.len() <= 26 { box(it) } else { it }
  show math.equation: set text(size: 10.2pt)
  show heading.where(level: 1): it => block(below: 6mm, text(size: 30pt, weight: 600, tracking: -0.01em, it.body))
  show heading.where(level: 2): it => block(above: 0pt, below: 1.05em, text(
    size: 23pt,
    weight: 600,
    tracking: -0.01em,
    it.body,
  ))
  show heading.where(level: 3): it => block(above: 1.9em, below: 0.9em, sticky: true, text(
    size: 12.5pt,
    weight: 600,
    it.body,
  ))
  show heading.where(level: 4): it => block(above: 1.4em, below: 0.7em, sticky: true, text(
    size: 9.8pt,
    weight: 600,
    it.body,
  ))
  set heading(outlined: false, bookmarked: false)
  show heading.where(level: 1): set heading(outlined: true, bookmarked: true)
  show heading.where(level: 2): set heading(outlined: true, bookmarked: true)
  set raw(theme: "reflux.tmTheme")
  set table(stroke: none, inset: (x, _) => (left: if x == 0 { 0pt } else { 6pt }, right: 6pt, y: 4.6pt))
  show table.cell: set par(leading: 0.55em, spacing: 0.7em, justify: false)
  // A table stays on one page, but a form's settings, which may need two.
  show table: it => if it.at("label", default: none) == <long> { it } else { block(breakable: false, it) }
  body
}

/// A chapter's title and what it's about. `name` is its folder's, for `see`.
#let chapter(name, title, lede: none, body) = {
  pagebreak(weak: true)
  [#heading(level: 2, outlined: true, bookmarked: true, title)#label("part-" + name)]
  [#metadata((name: name, title: title, lede: lede))<chapter>]
  if lede != none { block(below: 1.6em, width: 88%, text(size: 11.5pt, fill: grey, lede)) }
  body
}

/// A strip of facts between two rules: (what, its value) in two columns.
#let facts(..pairs) = block(
  width: 100%,
  above: 1.5em,
  below: 1.6em,
  stroke: (y: 0.6pt + rule),
  inset: (y: 8pt),
  grid(
    columns: (auto, 1fr) * 2,
    column-gutter: (9pt, 16pt, 9pt),
    row-gutter: 7pt,
    ..pairs.pos().map(((k, v)) => (text(fill: grey, k), v)).flatten(),
  ),
)

/// A picture of the window, framed so its white isn't the page's.
#let shot(path, width: 100%) = box(
  stroke: 0.6pt + rgb("#a8adb4"),
  radius: 2pt,
  clip: true,
  width: width,
  image(path, width: 100%),
)
/// A picture of the window with numbers on it: (across, down) as shares of it.
#let numbered(path, ..spots) = block(above: 1.2em, below: 1.4em, box({
  shot(path)
  for (i, (x, y)) in spots.pos().enumerate() {
    place(top + left, dx: x * 100%, dy: y * 100%, circle(
      radius: 2.7mm,
      fill: liquid,
      stroke: 1.2pt + white,
      inset: 0pt,
      align(center + horizon, text(size: 8.4pt, weight: 600, fill: white, str(i + 1))),
    ))
  }
}))
/// A thing's name and what it is, in rows: for lists of a window's parts.
#let parts(..rows, first: 39mm) = table(
  columns: (first, 1fr),
  ..rows.pos().map(((what, words)) => (ui(what), words)).flatten(),
)
/// Words with a picture beside them.
#let beside(picture, body, split: (1fr, 68mm)) = grid(
  columns: split,
  column-gutter: 8mm,
  body, picture,
)
/// Words that a table or a picture must follow on the same page.
#let lead(body) = block(sticky: true, body)
/// A piece of code or of a file, its type made smaller if a line wouldn't fit.
#let code(text-of, lang: none) = block(
  width: 100%,
  fill: wash,
  radius: 2pt,
  inset: (x: 10pt, y: 9pt),
  breakable: false,
  layout(room => {
    let longest = calc.max(..text-of.split("\n").map(l => l.clusters().len()))
    // Plex Mono is 0.6 em wide, and raw text 0.8 × 1.14 of the text round it.
    let fits = room.width / (longest * 0.6 * 0.8 * 1.14)
    set text(size: calc.min(9.6pt, fits * 0.995))
    raw(text-of, lang: lang, block: true)
  }),
)
/// A thing to know, set off from the words round it.
#let note(body) = block(
  above: 1.3em,
  below: 1.3em,
  breakable: false,
  stroke: (left: 1.5pt + liquid),
  inset: (left: 9pt, y: 2pt),
  body,
)

// ---- a unit's page ----

#let of(type) = app.units.at(type)

/// A unit's title, its symbol with its ports, and where to find it.
#let unit-page(type, lede: [], also: none, body) = {
  let u = of(type)
  pagebreak(weak: true)
  grid(
    columns: (1fr, auto),
    column-gutter: 6mm,
    {
      block(below: 0.8em, text(size: 9.6pt, weight: 600, fill: liquid, u.group))
      [#heading(level: 2, outlined: true, bookmarked: true, u.name)#label("part-" + type)]
      text(size: 11.5pt, fill: grey, lede)
    },
    align(horizon, image(
      "/facts/symbols/" + type + "-ports.svg",
      width: u.symbolWithPorts.w * calc.min(0.36mm, 52mm / u.symbolWithPorts.h),
    )),
  )
  facts(
    ("In the palette", [#u.group › #ui(u.palette)]),
    ("In the file", raw("type = \"" + type + "\"")),
    ("See also", also),
    ("Example", if u.examples.len() > 0 [#ui[Help › Examples], #u.examples.first()] else [none yet]),
  )
  body
}

/// A unit's form, with its steps beside it.
#let setting-up(type, picture: "form", width: 66mm, body) = {
  heading(level: 3)[Set it up]
  beside(shot("/units/" + type + "/img/" + picture + ".png"), body, split: (1fr, width))
}
/// "Drag Pump from the palette onto the stream", with the names the palette has.
#let palette(type) = [#ui(of(type).palette), under #of(type).group in the palette,]

#let head(..cells) = table.header(
  ..cells
    .pos()
    .enumerate()
    .map(((x, c)) => table.cell(
      inset: (left: if x == 0 { 0pt } else { 6pt }, right: 6pt, bottom: 5pt, top: 2pt),
      text(weight: 600, size: 0.94em, c),
    )),
  table.hline(stroke: 0.6pt + ink),
)

/// Everything on a unit's form: the names are the form's own, in its order, and
/// `words` says of each key what to give. It stops if the two don't match.
#let settings(type, words, title: true) = {
  let u = of(type)
  let keys = u.sections.map(s => s.fields.map(f => f.any.map(a => a.key))).flatten()
  let page-of = "units/" + type + "/" + type + ".typ"
  for k in keys {
    assert(k in words, message: page-of + " doesn't describe " + k + ", which is on " + u.name + "'s form")
  }
  for k in words.keys() {
    assert(k in keys, message: page-of + " describes " + k + ", which isn't on " + u.name + "'s form")
  }
  // A clump of rows that a page's end can't part: a section's heading with its
  // first field, and a field's choices with one another. An empty cell as tall
  // as the clump holds it together.
  let clump(rows) = (table.cell(rowspan: rows.len(), breakable: false, inset: 0pt)[], ..rows.flatten())
  let line = table.hline(stroke: 0.4pt + rule)
  let cells = ()
  for s in u.sections {
    let rows = ()
    // A section whose one field has its own name needs no heading.
    let named = s
      .fields
      .map(f => f.any.map(a => if std.type(words.at(a.key)) == array { words.at(a.key).first() } else { a.label }))
      .flatten()
    let alone = (
      named.dedup().len() == 1
        and s.fields.len() == 1
        and lower(repr(named.first())) in (lower(repr(s.label)), lower(repr([#s.label])))
    )
    // Nor does a unit whose first section is only called Settings.
    if u.sections.len() > 1 and not alone and not (s == u.sections.first() and s.label == "Settings") {
      rows.push((
        table.cell(
          colspan: 3,
          inset: (left: 0pt, right: 6pt, top: 9pt, bottom: 3.5pt),
          [*#s.label*#if s.folded [ #text(fill: grey)[ folded away until you open it]]],
        ),
        line,
      ))
    }
    for f in s.fields {
      let several = f.any.len() > 1 and "label" in f
      if several {
        rows.push((
          table.cell(
            colspan: 3,
            inset: (left: 0pt, right: 6pt, top: 5.5pt, bottom: 1.5pt),
            text(
              fill: grey,
            )[#f.label: #if f.none != "" [#(lower(f.none.first()) + f.none.slice(1).replace("'", "’")), or one of] else [one of]],
          ),
        ))
      }
      for a in f.any {
        let said = words.at(a.key)
        // A part of the form with fields of its own: the page names them.
        let (name, what) = if std.type(said) == array { said } else { (a.label, said) }
        rows.push((
          table.cell(inset: (left: if several { 9pt } else { 0pt }, right: 6pt, y: 4.6pt), ui(name)),
          {
            what
            if alone and s.folded [ #text(fill: grey)[Folded away until you open it.]]
            if a.at("options", default: ()).len() > 0 {
              [ ]
              a
                .options
                .map(o => [#ui(o.label) #raw("\"" + o.value + "\"")#if (
                    o.value == a.standard
                  ) [ (what it is unless you choose)]])
                .join([, ], last: [ or ])
              [.]
            }
            if a.at("none", default: "") not in ("", "0 to 1", "not given") [ #text(fill: grey)[Left empty: #a.none.]]
          },
          raw(a.key.split("=").first()),
        ))
      }
      cells += clump(rows)
      cells.push(line)
      rows = ()
    }
  }
  if title { heading(level: 3)[Its settings] }
  [#table(
    columns: (0pt, 39mm, 1fr, auto),
    inset: (x, _) => (left: if x <= 1 { 0pt } else { 6pt }, right: if x == 0 { 0pt } else { 6pt }, y: 4.6pt),
    table.header(
      [],
      ..([On the form], [What to give], [In the file])
        .enumerate()
        .map(((x, c)) => table.cell(
          inset: (left: if x == 0 { 0pt } else { 6pt }, right: 6pt, bottom: 5pt, top: 2pt),
          text(weight: 600, size: 0.94em, c),
        )),
      table.hline(stroke: 0.6pt + ink),
    ),
    ..cells,
  )<long>]
}

/// A flowsheet as the diagram draws it, no larger than its words need.
#let drawing(path, width: 100%) = align(center, block(above: 1.4em, below: 1.4em, breakable: false, box(
  stroke: 0.6pt + rule,
  radius: 2pt,
  clip: true,
  width: width,
  image(path, width: 100%),
)))
#let unit-drawing(type, width: 62%) = drawing("/units/" + type + "/img/drawing.png", width: width)

/// What each of a unit's connections is for.
#let connections(type, words) = {
  let u = of(type)
  for p in u.ports { assert(p.name in words, message: type + ".typ doesn't describe its " + p.label) }
  table(
    columns: (39mm, 1fr),
    ..u.ports.map(p => (ui(p.label), words.at(p.name))).flatten(),
  )
}

/// Streams of a report side by side. `rows` picks from T, P, vapour, flow, mass,
/// and any component by name.
#let streams(r, names, rows: ("T", "P", "vapour", "flow"), heads: (:), digits: (:)) = {
  let known = (
    T: ("Temperature", s => celsius(s.T, digits: digits.at("T", default: 1))),
    P: ("Pressure", s => bar(s.P, digits: digits.at("P", default: 1))),
    vapour: (
      "Vapour fraction",
      s => if s.molar_flow == 0 [–] else { fixed(s.vapour_fraction, digits.at("vapour", default: 2)) },
    ),
    flow: ("Flow", s => kmolh(s, digits: digits.at("flow", default: 1))),
    mass: ("Mass flow", s => fixed(s.mass_flow * 3600, digits.at("mass", default: 0)) + " kg/h"),
  )
  let line(row) = {
    if row in known {
      let (label, get) = known.at(row)
      (label, ..names.map(n => get(stream(r, n))))
    } else {
      let shown(n) = if stream(r, n).molar_flow == 0 [–] else {
        percent(fraction(r, n, row), digits: digits.at("x", default: 1))
      }
      (upper(row.first()) + row.slice(1), ..names.map(shown))
    }
  }
  table(
    columns: (auto,) + (auto,) * names.len(),
    align: (x, _) => if x == 0 { left } else { right },
    column-gutter: 6pt,
    head([], ..names.map(n => heads.at(n, default: raw(n)))),
    ..rows.map(line).flatten(),
    table.hline(stroke: 0.4pt + rule),
  )
}

/// The tables of a flowsheet's text whose headings begin so: `[unit.` and `[reaction.`.
#let from-file(part, starts: ("[unit.",), run: none) = {
  let name = part.split("/").last()
  let text = read("/" + part + "/" + if run == none { name + ".toml" } else { "results/" + run + ".toml" }).replace(
    "\r",
    "",
  )
  let tables = text.split("\n\n").filter(t => starts.any(s => t.starts-with(s)))
  assert(tables.len() > 0, message: part + " has no such table in its text")
  code(tables.map(t => t.trim()).join("\n\n"), lang: "toml")
}
#let in-file(type, starts: ("[unit.",)) = {
  heading(level: 3)[In the file]
  from-file("units/" + type, starts: starts)
}

/// Why reflux refused a run, in its own words, without where in the text it is.
#let reason(part, run) = {
  let said = report(part, run: run).error.message
  for cut in ("flowsheet: ",) { if said.starts-with(cut) { said = said.slice(cut.len()) } }
  said = said.replace(regex("^line \d+: "), "").split(" (inside-out first").first()
  // A name that's long for the column may break after a dot.
  said.replace(regex("\.([a-z])"), m => ".\u{200b}" + m.captures.first())
}
/// What reflux says when a unit can't be solved, and what to do about each.
#let problems(part, words, title: [If it won’t solve]) = {
  heading(level: 3, title)
  let folder = if "/" in part { part } else { "units/" + part }
  table(
    columns: (1fr, 1fr),
    head([reflux says], [What to do]),
    ..words
      .pairs()
      .map(((run, what)) => (text(fill: vapour, reason(folder, run)), what, table.hline(stroke: 0.4pt + rule)))
      .flatten(),
  )
}

// ---- the opening pages ----

/// A unit's symbol alone, so many mm to each of the diagram's pixels.
#let symbol(type, scale: 0.26mm) = image("/facts/symbols/" + type + ".svg", width: of(type).symbol.w * scale)

/// The page something is on, at the right of its name.
#let page-of(where) = text(fill: grey, str(counter(page).at(where).first()))

/// A part's opening: its title, and what each of its chapters is about.
#let part(title, names) = {
  pagebreak(weak: true)
  v(18mm)
  heading(level: 1, outlined: true, bookmarked: true, title)
  context {
    let all = query(<chapter>)
    for n in names {
      let c = all.find(c => c.value.name == n)
      block(
        width: 100%,
        stroke: (top: 0.4pt + rule),
        inset: (y: 9pt),
        above: 0pt,
        below: 0pt,
        link(c.location(), grid(
          columns: (52mm, 1fr, auto),
          column-gutter: 5mm,
          text(size: 11.5pt, weight: 600, c.value.title), text(fill: grey, c.value.lede), page-of(c.location()),
        )),
      )
    }
  }
}

#let contents() = {
  pagebreak(weak: true)
  heading(level: 1, outlined: false, bookmarked: false)[Contents]
  show outline.entry.where(level: 1): it => block(above: 1.6em, below: 0.9em, sticky: true, text(
    weight: 600,
    fill: liquid,
    link(it.element.location(), it.element.body),
  ))
  show outline.entry.where(level: 2): it => block(
    above: 0.82em,
    below: 0pt,
    link(it.element.location(), grid(
      columns: (1fr, auto),
      it.element.body, page-of(it.element.location()),
    )),
  )
  block(width: 118mm, outline(title: none, depth: 2))
}

/// Every unit by its symbol, in the palette's groups, with its page.
#let units-overview(title) = {
  pagebreak(weak: true)
  v(10mm)
  heading(level: 1, outlined: true, bookmarked: true, title)
  block(width: 88%, below: 1.6em, text(
    size: 11.5pt,
    fill: grey,
  )[A page or two for each, in the palette's order. Each has its form filled in, a small flowsheet that solves, every setting, and what to do when it won't solve.])
  context {
    for g in app.groups {
      block(breakable: false, width: 100%, above: 1.5em, below: 0pt, {
        text(size: 8.6pt, weight: 600, fill: liquid, g.group)
        v(-0.3em)
        line(length: 100%, stroke: 0.4pt + rule)
        v(-0.2em)
        grid(
          columns: (1fr, 1fr, 1fr),
          column-gutter: 5mm,
          row-gutter: 3mm,
          ..g.types.map(t => {
            let there = query(label("part-" + t))
            grid(
              columns: (15mm, 1fr, auto),
              align: (center + horizon, left + horizon, right + horizon),
              rows: 11.5mm,
              column-gutter: 2.5mm,
              image(
                "/facts/symbols/" + t + ".svg",
                width: of(t).symbol.w * calc.min(0.19mm, 11mm / of(t).symbol.h, 15mm / of(t).symbol.w),
              ),
              link(label("part-" + t), of(t).name),
              if there.len() > 0 { page-of(there.first().location()) },
            )
          }),
        )
      })
    }
  }
}

#let cover() = page(margin: (x: 22mm, top: 24mm, bottom: 22mm), header: none, footer: none, {
  image("/facts/brand/reflux-horizontal-on-light.svg", height: 13mm)
  v(24mm)
  text(size: 46pt, weight: 600, tracking: -0.02em)[User guide]
  v(-3mm)
  block(width: 118mm, text(
    size: 14pt,
    fill: grey,
  )[Setting up a flowsheet in reflux, unit by unit: what each one does, what it needs to be told, and what it tells you back.])
  v(1fr)
  // Every unit there is, as the diagram draws it.
  set align(horizon)
  grid(
    columns: (1fr,) * 7,
    row-gutter: 11mm,
    align: center + horizon,
    ..app.units.keys().map(t => symbol(t, scale: 0.26mm)),
  )
  v(1fr)
  set text(fill: grey)
  [For reflux #app.reflux]
})
