// How every lesson looks, and what it needs to read its numbers from reflux's
// own reports. A lesson imports this and holds only its words.
// tools/lessons/make.mjs solves the reports and compiles the lessons.

#let ink = rgb("#16181b")
#let grey = rgb("#4b5159")
#let rule = rgb("#d4d7dc")
#let wash = rgb("#f4f5f7")
#let liquid = rgb("#0e6e78")
#let vapour = rgb("#b54708")

// ---- numbers from a report (reflux solve --json) ----

#let stream(report, name) = report.streams.find(s => s.name == name)
#let unit(report, name) = report.units.find(u => u.name == name)

/// A number to so many decimals, with a true minus sign.
#let fixed(x, digits) = {
  let r = calc.round(float(x), digits: digits)
  let s = str(calc.abs(r))
  if digits > 0 {
    let parts = s.split(".")
    let after = if parts.len() > 1 { parts.at(1) } else { "" }
    s = parts.at(0) + "." + after + "0" * (digits - after.len())
  }
  (if r < 0 { "−" } else { "" }) + s
}
#let kmolh(s, digits: 1) = fixed(s.molar_flow * 3.6, digits)
#let percent(x, digits: 0) = fixed(100 * x, digits) + "%"
#let celsius(kelvin, digits: 0) = fixed(kelvin - 273.15, digits) + " °C"
#let bar(pa, digits: 1) = fixed(pa / 1e5, digits)
#let kilowatts(w, digits: 0) = fixed(w / 1000, digits) + " kW"
/// A stream's mole fraction of one component.
#let fraction(report, name, component) = {
  let i = report.components.position(c => c.name == component)
  stream(report, name).mole_fractions.at(i)
}

/// What a lesson's words say of reflux's answers, beside the numbers they read:
/// a lesson whose words have stopped being true doesn't compile.
#let sure(words, holds) = assert(holds, message: "this is no longer so: " + words)
#let close-to(a, b, within) = calc.abs(a - b) <= within

/// A compound's correlation, for the sums by hand, from its component file.
#let correlation(cas, name) = toml("../../data/components/" + cas + ".toml").correlations.at(name)
/// Heat of vaporisation, kJ/mol (equation 106), at a temperature in K.
#let vaporisation(cas, t, tc) = {
  let (a, b, c, d, e) = correlation(cas, "heat_of_vaporization").coeffs
  let r = t / tc
  a * calc.pow(1 - r, b + c * r + d * r * r + e * r * r * r) / 1e6
}
/// A liquid's mean heat capacity, kJ/(mol K) (equation 16), between two temperatures in K.
#let liquid-cp(cas, from, to) = {
  let (a, b, c, d, e) = correlation(cas, "liquid_cp").coeffs
  let n = 100
  (
    range(n)
      .map(i => {
        let t = from + (i + 0.5) * (to - from) / n
        a + calc.exp(b / t + c + d * t + e * t * t)
      })
      .sum()
      / n
      / 1e6
  )
}

// ---- the page ----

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

#let index = json("../index.json")
/// Another example's title, as Help › Examples has it.
#let title-of(name) = index.find(e => e.file == name + ".toml").title

/// A lesson's opening, then its words. `name` is its example's, whose title and
/// level are the index's; `before` is what it's best to have done first.
#let lesson(name: "", lede: [], before: none, minutes: 0, version: "", body) = {
  let example = json("../index.json").find(e => e.file == name + ".toml")
  let title = example.title
  let facts = (
    ("Level", if before == none [#example.level] else [#example.level, #before]),
    ("Time", [About #minutes minutes]),
    ("You need", [reflux 0.12 or later]),
    ("Finished file", [In reflux, #ui[Help › Examples]]), // under this lesson's own title
  )
  set document(title: title, author: "reflux", date: none) // the same bytes whenever it's compiled
  set page(
    paper: "a4",
    margin: (x: 22mm, top: 17mm, bottom: 19mm),
    footer: context {
      set text(size: 8pt, fill: grey)
      grid(
        columns: (1fr, auto),
        [#title#if not title.ends-with("?") [.] Solved with reflux #version.],
        counter(page).display("1 of 1", both: true),
      )
    },
  )
  set text(font: "IBM Plex Sans", size: 10pt, fill: ink, lang: "en", region: "GB")
  set par(leading: 0.68em, spacing: 1.15em)
  show raw: set text(font: "IBM Plex Mono", size: 1.18em) // of the 0.8em Typst gives it
  show heading.where(level: 1): it => block(
    above: 1.85em,
    below: 0.95em,
    sticky: true,
    text(size: 15pt, weight: 600, it.body),
  )
  show heading.where(level: 2): it => block(
    above: 1.5em,
    below: 0.7em,
    sticky: true,
    text(size: 10.5pt, weight: 600, it.body),
  )
  show math.equation: set text(size: 10.5pt)
  show table.cell.where(y: 0): set text(weight: 600)
  set table(stroke: none, inset: (x: 7pt, y: 5pt))

  image("../../brand/logo/svg/reflux-horizontal-on-light.svg", height: 9mm)
  v(5mm)
  block(below: 1.1em, text(size: 25pt, weight: 600, tracking: -0.01em, title))
  block(below: 1.7em, width: 88%, text(size: 12pt, fill: grey, lede))
  block(
    width: 100%,
    stroke: (y: 0.6pt + rule),
    inset: (y: 9pt),
    grid(
      columns: (auto, 1fr) * 2,
      column-gutter: (9pt, 16pt, 9pt),
      row-gutter: 7pt,
      ..facts.map(((k, v)) => (text(fill: grey, k), v)).flatten(),
    ),
  )
  body
}

/// A picture of the window, framed so its white isn't the page's.
#let shot(picture) = {
  set image(width: 100%)
  box(stroke: 0.6pt + rgb("#a8adb4"), radius: 2pt, clip: true, picture)
}

#let steps = counter("steps")
/// One step: what to do, then what you see once it's done, a picture beside
/// it or below.
#let step(title, body, see: none, picture: none, beside: true, split: (1fr, 79mm)) = {
  steps.step()
  let words = {
    block(below: 0.9em, sticky: true, {
      text(weight: 600, size: 10.5pt, fill: liquid, context steps.display())
      h(0.6em)
      text(weight: 600, size: 10.5pt, title)
    })
    body
    if see != none {
      block(
        above: 1em,
        stroke: (left: 1.5pt + liquid),
        inset: (left: 8pt, y: 1.5pt),
        see,
      )
    }
  }
  block(above: 1.9em, breakable: false, width: 100%, {
    if picture == none {
      words
    } else if beside {
      grid(columns: split, column-gutter: 8mm, words, picture)
    } else {
      words
      v(0.5em)
      picture
    }
  })
}

/// A small chart in the application's own style: thin axes, few ticks, each
/// curve labelled where it is. `x` and `y` are (from:, to:, ticks:, label:);
/// a curve is (points:, paint:); `over(at)` draws on top, `at(x, y)` giving
/// a place in the box.
#let chart(x: (:), y: (:), width: 84mm, height: 62mm, curves: (), over: none) = {
  let gutter = (left: 9mm, bottom: 10mm)
  let at(u, v) = (
    gutter.left + (u - x.from) / (x.to - x.from) * width,
    height - (v - y.from) / (y.to - y.from) * height,
  )
  box(width: width + gutter.left + 3mm, height: height + gutter.bottom + 5mm, inset: (top: 5mm), {
    set text(size: 8pt, fill: grey)
    for v in y.ticks {
      let (_, h) = at(x.from, v)
      place(line(start: (gutter.left, h), end: (gutter.left + width, h), stroke: 0.4pt + rgb("#e1e3e7")))
      place(dx: 0mm, dy: h - 4pt, box(width: gutter.left - 2mm, align(right, str(v))))
    }
    for u in x.ticks {
      let (w, _) = at(u, y.from)
      place(line(start: (w, height), end: (w, height + 1.2mm), stroke: 0.5pt + grey))
      place(dx: w - 6mm, dy: height + 2mm, box(width: 12mm, align(center, str(u))))
    }
    place(line(start: (gutter.left, height), end: (gutter.left + width, height), stroke: 0.6pt + grey))
    place(dy: -5mm, y.label)
    place(dx: gutter.left, dy: height + 6.4mm, box(width: width, align(center, x.label)))
    for c in curves {
      let (first, ..rest) = c.points.map(((u, v)) => at(u, v))
      place(curve(stroke: 1.5pt + c.paint, curve.move(first), ..rest.map(p => curve.line(p))))
    }
    if over != none { over(at) }
  })
}
/// For a chart's `over`: a dot, and words beside a place.
#let spot(p, paint) = place(dx: p.at(0) - 1.5mm, dy: p.at(1) - 1.5mm, circle(
  radius: 1.5mm,
  fill: paint,
  stroke: 1pt + white,
))
#let words(p, body, dx: 0mm, dy: 0mm) = place(dx: p.at(0) + dx, dy: p.at(1) + dy, body)

/// Sums worked by hand beside reflux's answers: rows of (what, the sum, the
/// answer by hand, reflux's).
#let comparison(..rows) = block(above: 1.4em, below: 1.4em, table(
  columns: (auto, 1fr, auto, auto),
  align: (left, left, right, right),
  table.header([], [Sum], [By hand], [reflux]),
  table.hline(stroke: 0.6pt + ink),
  ..rows.pos().flatten(),
  table.hline(stroke: 0.4pt + rule),
))
