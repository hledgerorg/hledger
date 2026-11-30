// Security regression tests for the hledger-web UI.
//
// hledger-web is meant to be run locally, but journal data is not always
// trusted (imported CSV, shared files), and the browser is a hostile place to
// interpolate text. Yesod escapes template output by default; these tests
// exist so that a future refactor cannot quietly opt out of it.
//
// Run with: npx playwright test security  (see README.md)
const { test, expect } = require('@playwright/test');
const { watchViolations, expectNoViolations } = require('./helpers');

// A payload that executes if it is ever inserted as markup rather than text.
// Tests assert window.__xss stays undefined and the text is shown literally.
const PAYLOAD = '<img src=x onerror="window.__xss=1">';

let pageErrors;
test.beforeEach(({ page }) => {
  pageErrors = [];
  page.on('pageerror', err => pageErrors.push(String(err)));
});

async function xssFired(page) {
  return page.evaluate(() => window.__xss !== undefined);
}

test.describe('journal data is rendered as text, not markup', () => {

  // fixture.journal carries the payload in a description, an account name and
  // a comment, so every view that renders them is covered.
  test('the journal view escapes a payload in a description', async ({ page }) => {
    await page.goto('/journal');
    expect(await xssFired(page)).toBe(false);
    await expect(page.locator('#main-content')).toContainText(PAYLOAD);
    expect(await page.locator('#main-content img[src="x"]').count()).toBe(0);
  });

  test('the register view escapes a payload in a description', async ({ page }) => {
    await page.goto('/register?q=inacct:expenses:food:dining');
    expect(await xssFired(page)).toBe(false);
    expect(await page.locator('#main-content img[src="x"]').count()).toBe(0);
  });

  // The tooltip over a transaction is built by hledger.js from the entry's
  // text, line by line, so the payload reaches the page a second time there.
  test('the entry tooltip shows a payload as text', async ({ page }) => {
    await page.goto('/journal');
    const row = page.locator('#main-content tr.title', { hasText: 'Payee <img' });
    await row.locator('td').nth(1).hover();
    const tip = page.locator('.entry-tooltip');
    await expect(tip).toBeVisible();
    await expect(tip).toContainText(PAYLOAD);
    expect(await tip.locator('img').count()).toBe(0);
    expect(await xssFired(page)).toBe(false);
  });

  // The register chart's tooltips, SVG titles drawn by the server and shown
  // by hledger.js, name the register's account: in the payload account's
  // register, its name.
  test('the register chart shows a payload in an account name as text', async ({ page }) => {
    // the sidebar opened fully, as its + would, to reach the deep account
    await page.addInitScript(() => localStorage.setItem('sidebarDepth', '99'));
    await page.goto('/journal');
    await page.locator('#sidebar-menu a', { hasText: 'xss<script>' }).first().click();
    const chart = page.locator('.register-chart');
    const mark = chart.locator('g[data-tip]').first();
    await expect(mark).toHaveAttribute('data-tip', /xss<script>alert\(1\)<\/script>/);
    await mark.hover();
    const tip = page.locator('.chart-tooltip');
    await expect(tip).toContainText('xss<script>alert(1)</script>');
    expect(await chart.locator('script').count()).toBe(0);
    expect(await tip.locator('script').count()).toBe(0);
    expect(await xssFired(page)).toBe(false);
    expect(pageErrors).toEqual([]);
  });

  test('the sidebar escapes a payload in an account name', async ({ page }) => {
    await page.goto('/journal?depth=all');
    await expect(page.locator('#sidebar-menu')).toContainText('xss<script>');
    expect(await page.locator('#sidebar-menu script').count()).toBe(0);
    expect(await xssFired(page)).toBe(false);
  });

  // Completion data is <option> markup, so the payload must arrive as an
  // attribute value and nothing else: no element created, nothing executed.
  test('autocomplete options carry a payload inertly', async ({ page }) => {
    await page.goto('/journal');
    await page.locator('body').press('a');
    await expect(page.locator('#addmodal')).toBeVisible();
    expect(pageErrors).toEqual([]);
    expect(await xssFired(page)).toBe(false);
    // the payload is offered as a completion, as a value rather than markup
    expect(await page.locator('#descriptionnames option[value*="onerror"]').count())
      .toBeGreaterThan(0);
    expect(await page.locator('#descriptionnames img, #accountnames img').count()).toBe(0);
    expect(await page.locator('#descriptionnames script, #accountnames script').count()).toBe(0);
    expect(await xssFired(page)).toBe(false);
  });

  test('a payload typed into the search box is not executed', async ({ page }) => {
    await page.goto('/journal');
    await page.locator('#searchform input[name=q]').fill(PAYLOAD);
    await page.locator('#searchform input[name=q]').press('Enter');
    expect(await xssFired(page)).toBe(false);
    expect(await page.locator('#main-content img[src="x"]').count()).toBe(0);
  });

  // The upload form names the file you picked. A filename is text the user
  // supplies and can contain markup, so it is shown rather than parsed.
  test('the upload form names the chosen file as text', async ({ page }) => {
    const fs = require('fs'), os = require('os'), path = require('path');
    const name = 'x<img src=x onerror="window.__upxss=1">.journal';
    const file = path.join(fs.mkdtempSync(path.join(os.tmpdir(), 'hw-upload-')), name);
    fs.writeFileSync(file, '2025-01-01 x\n    a  1\n    b\n');

    await page.goto('/manage');
    await page.locator('a.btn', { hasText: 'Upload' }).first().click();
    await page.locator('#file').setInputFiles(file);

    await expect(page.locator('#file-info')).toHaveText(name);
    expect(await page.locator('#file-info img').count()).toBe(0);
    expect(await xssFired(page)).toBe(false);
    expect(await page.evaluate(() => window.__upxss)).toBeUndefined();
  });

  test('the edit form shows journal text as text', async ({ page }) => {
    await page.goto('/manage');
    await page.locator('a.btn', { hasText: 'Edit' }).first().click();
    expect(await page.locator('textarea').inputValue()).toContain(PAYLOAD);
    expect(await xssFired(page)).toBe(false);
  });

});

// The Content-Security-Policy (#2703): scripts and styles from our origin
// only, and no inline script without the response's nonce. A violation is
// not a page error, so these tests collect the browser's own reports of one.
test.describe('the content security policy', () => {

  let violations;
  test.beforeEach(async ({ page }) => {
    violations = await watchViolations(page);
  });

  test('is sent with every page, with a fresh nonce on its inline scripts', async ({ page }) => {
    const first = await page.goto('/journal');
    const csp = first.headers()['content-security-policy'];
    expect(csp).toMatch(/^default-src 'self'; script-src 'self' 'nonce-[A-Za-z0-9+/]{22}=='/);
    const nonce = csp.match(/'nonce-([^']+)'/)[1];
    // every inline script carries it; the rest load from our origin
    const inline = await page.evaluate(() => Array.from(document.scripts).filter(s => !s.src).map(s => s.nonce));
    expect(inline.length).toBeGreaterThan(0);
    expect(inline.every(n => n === nonce)).toBe(true);
    const second = await page.goto('/journal');
    expect(second.headers()['content-security-policy']).not.toContain(nonce);
    const notFound = await page.goto('/nosuchpage');
    expect(notFound.status()).toBe(404);
    expect(notFound.headers()['content-security-policy']).toContain("script-src 'self' 'nonce-");
  });

  test('is not violated by any page or interaction', async ({ page }) => {
    await page.goto('/journal');
    await page.locator('body').press('h');
    await expect(page.locator('#helpmodal')).toBeVisible();
    await page.locator('body').press('Escape');
    await page.locator('body').press('a');
    await expect(page.locator('#addmodal')).toBeVisible();
    await expectNoViolations(page, violations);
    // a rejected submission re-renders the form on a page of its own
    await page.locator('#addform input[name=description]').fill('CspUnbalanced');
    await page.locator('#addform input[name=account]').nth(0).fill('expenses:food:dining');
    await page.locator('#addform input[name=amount]').nth(0).fill('10.00');
    await page.locator('#addform input[name=account]').nth(1).fill('assets:bank:checking');
    await page.locator('#addform input[name=amount]').nth(1).fill('99.00');
    await page.locator('#addform button[type=submit]').click();
    await expect(page.locator('#message')).toBeVisible();
    await expectNoViolations(page, violations);

    // the register chart: its styles come from /chart.css, and a drag across
    // it draws the selection through the DOM, both of which the policy allows
    await page.goto('/register?account=assets:bank:checking');
    await page.locator('.register-chart a').first().click();
    await expect(page).toHaveURL(/#transaction-/);
    await expectNoViolations(page, violations);
    // clicking went to the transaction's row, which can scroll the chart away
    await page.locator('.register-chart').scrollIntoViewIfNeeded();
    // hovering a mark shows its tooltip, coloured and placed through the DOM
    await page.locator('.register-chart g[data-tip]').first().hover();
    await expect(page.locator('.chart-tooltip')).toBeVisible();
    await expectNoViolations(page, violations);
    const box = await page.locator('.register-chart rect.plot').first().boundingBox(), y = box.y + box.height / 2;
    await page.mouse.move(box.x + box.width * 0.3, y);
    await page.mouse.down();
    await page.mouse.move(box.x + box.width * 0.4, y);
    await page.mouse.move(box.x + box.width * 0.7, y);
    await page.mouse.up();
    await expect(page).toHaveURL(/date(:|%3A)/);
    await expectNoViolations(page, violations);

    for (const url of ['/balance?period=monthly', '/balancesheet', '/balancesheet?equity=1',
                       '/incomestatement?period=quarterly', '/cashflow', '/manage', '/nosuchpage']) {
      await page.goto(url);
      await expectNoViolations(page, violations);
    }
    await page.goto('/manage');
    await page.locator('a.btn', { hasText: 'Edit' }).first().click();
    await expect(page.locator('textarea')).toBeVisible();
    await expectNoViolations(page, violations);
    await page.goto('/manage');
    await page.locator('a.btn', { hasText: 'Upload' }).first().click();
    await expect(page.locator('#file')).toBeAttached();
    await expectNoViolations(page, violations);
    expect(pageErrors).toEqual([]);
  });

  // The control: without this, the test above could pass because the policy
  // is absent or ignored, rather than because nothing violates it. It also
  // checks that a report survives the next navigation, which the test above
  // relies on.
  test('blocks an inline script that lacks the nonce', async ({ page }) => {
    await page.goto('/journal');
    const ran = await page.evaluate(async () => {
      window.__canary = false;
      const s = document.createElement('script');
      s.textContent = 'window.__canary = true;';
      document.body.appendChild(s);
      await new Promise(resolve => setTimeout(resolve, 100));
      return window.__canary;
    });
    expect(ran).toBe(false);
    await expect.poll(() => violations).toEqual(['script-src-elem inline']);
    await page.goto('/register');
    expect(violations).toEqual(['script-src-elem inline']);
  });

});
