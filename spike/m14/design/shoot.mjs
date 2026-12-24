// M14 step 0: the static screens as 1440x900 PNGs through Edge, as the
// screenshot tests will take them (D15).
import { chromium } from "../tests/node_modules/playwright-core/index.mjs";
const browser = await chromium.launch({ channel: "msedge" });
const page = await browser.newPage({ viewport: { width: 1440, height: 900 }, deviceScaleFactor: 1 });
for (const name of process.argv.slice(2).length ? process.argv.slice(2) : ["main_window", "main_window_dark", "components", "models", "reactions"]) {
  await page.goto(`http://localhost:5175/${name}.html`);
  await page.evaluate(() => document.fonts.ready);
  const fonts = await page.evaluate(() => [...document.fonts].filter((f) => f.status === "loaded").map((f) => `${f.family} ${f.weight}`));
  await page.screenshot({ path: `${name}.png`, fullPage: true });
  console.log(name, "fonts loaded:", [...new Set(fonts)].join(", "));
}
await browser.close();
