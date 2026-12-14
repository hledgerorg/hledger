// Make the screenshots used on hledger.org's home page and charts page, with Playwright.
// Usage (see `just screenshots`): node screenshots.js HLEDGER-WEB JOURNAL OUTDIR CLI.svg UI.svg
//
// - Starts HLEDGER-WEB on JOURNAL, and saves some of its pages as PNGs (at 2x), light and dark.
// - Saves the terminal screenshots CLI.svg and UI.svg (from tools/termshot.py) as PNGs (at 2x).
// - Saves a thumbnail of each home page image, NAME-thumb.png: the top left (or another chosen part),
//   3:2 and 420 pixels wide, for showing at 140x94.
//
// Needs @playwright/test, as installed for hledger-web's browser tests (hledger-web/test/browser);
// set NODE_PATH to that directory's node_modules. PW_CHANNEL=chrome uses an installed Chrome.

const { chromium } = require('@playwright/test');
const { spawn } = require('child_process');
const path = require('path');

const [web, journal, outdir, clisvg, uisvg] = process.argv.slice(2);
if (!uisvg) { console.error('usage: node screenshots.js HLEDGER-WEB JOURNAL OUTDIR CLI.svg UI.svg'); process.exit(1); }
const PORT = process.env.HLEDGER_WEB_PORT || '5097', BASE = `http://127.0.0.1:${PORT}`;
const out = f => path.join(outdir, f);
const THUMBW = 420;

// The hledger-web pages: name, url path, colour scheme, viewport, thumbnail area (css px, 3:2) or none.
const pages = [
  ['home-web', '/balancesheet?interval=quarterly&depth=2&value=end', 'light', [1600, 1000], [555, 150, 1040, 693]],
  ['home-web-dark', '/holdings?depth=4', 'dark', [1600, 1000], [560, 165, 1040, 693]],
  ['charts-hledger-web', '/incomestatement?interval=monthly&depth=2&q=cur:USD%20date:2026', 'light', [1200, 820], null],
];

// Screenshot the current page at 2x, and optionally a thumbnail of area [x,y,w,h], scaled to THUMBW pixels wide.
async function shoot(browser, url, name, scheme, [vw, vh], thumb) {
  for (const [file, scale, clip] of [[`${name}.png`, 2, null], ...(thumb ? [[`${name}-thumb.png`, THUMBW / thumb[2], thumb]] : [])]) {
    const ctx = await browser.newContext({ viewport: { width: vw, height: vh }, deviceScaleFactor: scale, colorScheme: scheme });
    const page = await ctx.newPage();
    await page.goto(url, { waitUntil: 'networkidle' });
    await page.screenshot({ path: out(file), ...(clip && { clip: { x: clip[0], y: clip[1], width: clip[2], height: clip[3] } }) });
    await ctx.close();
    console.log(out(file));
  }
}

// Screenshot an SVG file at 2x, and a thumbnail of its top left.
async function shootSvg(browser, svg, name) {
  const ctx0 = await browser.newContext();
  const p0 = await ctx0.newPage();
  await p0.goto('file://' + path.resolve(svg));
  const [w, h] = await p0.evaluate(() => ['width', 'height'].map(a => parseFloat(document.documentElement.getAttribute(a))));
  await ctx0.close();
  const tw = Math.min(w, h * 1.5);
  await shoot(browser, 'file://' + path.resolve(svg), name, 'light', [Math.ceil(w), Math.ceil(h)], [0, 0, tw, tw / 1.5]);
}

(async () => {
  const srv = spawn(web, ['-n', '-f', journal, '--serve', '--host', '127.0.0.1', '--port', PORT], { stdio: 'ignore' });
  try {
    let up = false;
    for (let i = 0; i < 100 && !up; i++) {
      try { await fetch(BASE + '/version'); up = true; } catch { await new Promise(r => setTimeout(r, 200)); }
    }
    if (!up) throw new Error(`hledger-web did not start on port ${PORT}`);
    const browser = await chromium.launch({ channel: process.env.PW_CHANNEL || undefined });
    for (const [name, url, scheme, viewport, thumb] of pages) await shoot(browser, BASE + url, name, scheme, viewport, thumb);
    await shootSvg(browser, clisvg, 'home-cli');
    await shootSvg(browser, uisvg, 'home-ui');
    await browser.close();
  } finally { srv.kill(); }
})().catch(e => { console.error(e.message); process.exitCode = 1; });
