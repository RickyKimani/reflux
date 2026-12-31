#import "/style.typ": *
#show: chapter.with(
  "keys",
  "Keys",
  lede: [Everything can be done from the keyboard. Ctrl+Shift+P lists every command, with its key.],
)

// The window's own list, read from it by keys.mjs.
#let commands = json("keys.json").filter(c => c.at("key", default: none) not in (none, ""))
#let pressed(k) = {
  let parts = if k.ends-with("++") { k.slice(0, -2).split("+") + ("+",) } else { k.split("+") }
  let names = (
    Plus: "+",
    Minus: "−",
    Left: "←",
    Right: "→",
    Up: "↑",
    Down: "↓",
    PageDown: "Page Down",
    PageUp: "Page Up",
  )
  keys(..parts.map(p => names.at(p, default: p)))
}
#let listed(title, rows) = block(breakable: false, above: 0pt, below: 1.6em, {
  heading(level: 3, title)
  table(columns: (1fr, auto), align: (left, right), inset: (x, _) => (
      left: if x == 0 { 0pt } else { 6pt },
      right: 0pt,
      y: 3.9pt,
    ), ..rows.flatten())
})

#columns(2, gutter: 10mm, {
  for menu in ("File", "Edit", "View", "Flowsheet", "Basis", "Run") {
    let rows = commands.filter(c => c.menu == menu).map(c => (c.title, pressed(c.key)))
    listed(menu, rows)
  }
  listed([On the drawing], (
    ([Open a unit's form], key[Enter]),
    ([Rename it], key[F2]),
    ([Remove it], key[Delete]),
    ([Its menu], [#keys[Shift][F10]]),
    ([Move it a square], [#key[←] #key[→] #key[↑] #key[↓]]),
    ([Move it five], [#key[Shift] and an arrow]),
    ([Select everything], [#keys[Ctrl][A]]),
    ([The next unit, the one before], [#key[\]] #key[\[]]),
    ([Close the form, then clear the selection], key[Esc]),
  ))
})
