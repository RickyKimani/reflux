// M14 step 0: every text token against the backgrounds it's drawn on, both
// themes; criterion 11 asks 4.5:1 for text, 3:1 for symbols' strokes.
import fs from "node:fs";
const css = fs.readFileSync("tokens.css", "utf8");
const block = (sel) => Object.fromEntries([...css.split(sel)[1].split("}")[0].matchAll(/--([\w-]+):\s*(#[0-9a-f]{6})/g)].map((m) => [m[1], m[2]]));
const light = block(":root {"), dark = { ...light, ...block(':root[data-theme="dark"] {') };
const lum = (hex) => { const c = [1, 3, 5].map((i) => parseInt(hex.slice(i, i + 2), 16) / 255).map((v) => v <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4); return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2]; };
const ratio = (a, b) => { const [x, y] = [lum(a), lum(b)].sort((p, q) => q - p); return (x + 0.05) / (y + 0.05); };
const text = ["text", "text-2", "text-3", "accent", "ok", "warn", "error", "vapour", "liquid", "liquid2", "ink"];
const backs = ["bg", "bg-chrome", "bg-hover", "bg-sunken", "accent-bg"];
let worst = [];
for (const [name, t] of [["light", light], ["dark", dark]])
  for (const f of text) for (const b of backs) {
    const r = ratio(t[f], t[b]);
    worst.push([r, `${name}: --${f} on --${b} ${r.toFixed(2)}`]);
  }
worst.sort((a, b) => a[0] - b[0]);
console.log("below 4.5:1:", worst.filter((w) => w[0] < 4.5).map((w) => w[1]));
console.log("lowest five:", worst.slice(0, 5).map((w) => w[1]));
