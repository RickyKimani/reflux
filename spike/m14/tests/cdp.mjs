// M14 step 0: Playwright attached to the Tauri app's WebView2 over its
// debugging port (WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS=--remote-debugging-port).
import { chromium } from "playwright-core";
const t0 = performance.now();
const browser = await chromium.connectOverCDP("http://127.0.0.1:9333");
const page = browser.contexts()[0].pages()[0];
await page.waitForSelector("text=REPORTED", { timeout: 60000 });
const h1 = await page.textContent("h1");
await page.screenshot({ path: "probe_screenshot.png" });
console.log(JSON.stringify({ attached_and_done_ms: Math.round(performance.now() - t0), h1, url: page.url() }));
await browser.close();
