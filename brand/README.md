# reflux's logo

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="logo/svg/reflux-horizontal-on-dark.svg" />
  <img src="logo/svg/reflux-horizontal-on-light.svg" alt="reflux" height="96" />
</picture>

**The idea:** it's reflux, drawn as a flowsheet draws it. Vapour leaves the top
of a column, a condenser turns it to liquid, a drum collects it, and the liquid
goes back in above the first tray. Only the top of the column is shown, since
that's where reflux happens. The liquid is the one thing in colour, the same
teal as in reflux's tables and plots (`--liquid`).

No product line leaves the drum, so strictly it's a column at total reflux.

![reflux in its application, a terminal, a README and a taskbar](mockups.png)

## Which file

| For | Use |
|---|---|
| A README, a page, a slide | `logo/svg/reflux-horizontal-on-light.svg` or `-on-dark.svg` |
| A square or narrow space | `logo/svg/reflux-stacked-…` |
| Where the name is already beside it | `logo/svg/reflux-symbol-…` |
| The same, from 20 to 40 px | `logo/svg/reflux-symbol-small-…`: thicker lines, a solid drum |
| The name alone | `logo/svg/reflux-wordmark-…` |
| One colour: a stamp, an engraving, a black-and-white print | `…-black.svg` or `…-white.svg` |
| Somewhere that takes no SVG | the same names in `logo/png/`, on a transparent ground |
| The application's icon | `icon/app/`: `icon.ico`, `icon.icns` and Tauri's PNGs |
| A web site's icon | `icon/web/`, with `head-snippet.html` for the page's head |
| The picture shown with a link to the repository | `social.png` |

The `on-dark` and `white` versions aren't recolourings alone: their lines are
half a unit thinner, since a light mark on a dark ground looks heavier.

In a README on GitHub, which follows the reader's theme:

```html
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="brand/logo/svg/reflux-horizontal-on-dark.svg" />
  <img src="brand/logo/svg/reflux-horizontal-on-light.svg" alt="reflux" height="96" />
</picture>
```

## Colour

| | HEX | RGB | Where |
|---|---|---|---|
| Teal | `#0E6E78` | 14, 110, 120 | The liquid on light, and the icon's tile |
| Light teal | `#4CC3CF` | 76, 195, 207 | The liquid on dark |
| Pale teal | `#9BE7EE` | 155, 231, 238 | The liquid on the icon's tile |
| Ink | `#16181B` | 22, 24, 27 | The equipment and the word on light |
| Paper | `#E6E8EB` | 230, 232, 235 | The equipment and the word on dark |

The contrast is 5.97:1 for teal on white, 8.05:1 for light teal on the
application's dark ground (`#1B1D21`) and 4.28:1 for pale teal on the tile.
Teal itself is only 2.83:1 on dark, so don't use it there.

There are no CMYK or Pantone values yet. They have to be matched against a
printed swatch: give a printer the SVG and the RGB values, and ask for a proof.

## Space and size

![The clear space: one drum's height on every side](guide/clear-space.svg)

Keep the drum's height clear on every side. The files carry a third of that
themselves, so leave the rest around them.

| | On a screen, at least | In print, at least |
|---|---|---|
| Horizontal | 32 px high | 9 mm high |
| Stacked | 48 px high | 14 mm high |
| Symbol | 32 px, or 20 px with `symbol-small` | 9 mm, or 5 mm with `symbol-small` |

Every icon size has its own layout, with each line on whole pixels, and the
smallest leave out the zigzag and all but one tray. So use `icon.ico` or the PNG
of the size you need, not a big one scaled down.

## Please don't

- change its colours, or put the liquid in orange: that's the vapour's colour
- turn, flip or stretch it
- add the rest of the column, or a product line, or close the gap where the
  reflux goes in
- give it a shadow or a gradient
- type the name in another font, or as "Reflux" or "REFLUX" beside it
- put it on a busy picture without its tile

## How it's drawn

![The mark on its grid of 8](guide/construction.svg)

The mark is 240 by 240 on a grid of 8, and every line is 8 thick. The column is
104 wide and the drum 104 long, and both start level. The column's head is
dished as a real vessel's is: a crown as wide as the column is, and a knuckle
of 16 at each side. The condenser is on the centre line. Beside the mark, the
word stands on the column's foot and its x-height is the reflux line's top.

The word is IBM Plex Sans Medium, from the application's own typeface, as
outlines. Plex is under the SIL Open Font License, which allows this.

`mark.mjs` holds the drawing and `build.mjs` writes every file from it, but this
one, `mockups.png` and `social.png`. Change the drawing there, never in a file:

```bash
node brand/build.mjs
```

## The picture for links

![reflux, "An open-source simulator for chemical processes", over a gas plant's flowsheet](social.png)

GitHub shows `social.png` wherever a link to the repository is shared. The
flowsheet is `examples/natural-gas.toml`, drawn by the application's own code. To
draw it again after a change to either:

```bash
node brand/social.mjs
```

GitHub doesn't take it from here: upload it by hand, in the repository's
**Settings › General › Social preview**.

## In the application

The application's icons are copies of these files. After a change here, copy
them again, from the repository's root:

```bash
cp brand/icon/app/* ui/src-tauri/icons/
cp brand/icon/app/32x32.png ui/public/icon.png
cp brand/icon/reflux-icon.svg ui/src-tauri/icon.svg
```

Don't make them with `tauri icon`: it scales one drawing down, so the lines
blur at the small sizes.

## Not done yet

- **A proper trademark search.** On 2026-12-23 about 100 live software and
  engineering marks on the US register that show vessels, towers, piping or
  plant were compared with it by eye. The nearest, a consultancy's pending mark,
  has an outlined heat exchanger and a blue arrow going back to it, but no
  column top and no loop overhead. Other countries weren't searched, and it
  isn't legal advice.
