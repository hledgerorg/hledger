// The journal and register views show the newest 1000 matching transactions
// and link to the older pages, so that a page stays small however large the
// journal is (#586). The server-rendered contracts (which rows a page holds,
// the links, the years row, the running balance) are covered by the
// yesod-test cases in Hledger/Web/Test.hs; this spec covers what only a
// browser shows. It starts its own hledger-web on a generated journal of 2300
// transactions, one a day from 2023-01-01, each moving 1 into assets:cash.
const { test, expect } = require('@playwright/test');
const fs = require('fs');
const os = require('os');
const path = require('path');
const { startServer } = require('./server');
const { watchViolations, watchPageErrors, expectNoViolations } = require('./helpers');

let server, URL, tmpdir;

test.beforeAll(async () => {
  // starting the server can take longer than the 30s hook timeout, eg on a cold stack
  test.setTimeout(120000);
  tmpdir = fs.mkdtempSync(path.join(os.tmpdir(), 'hledger-web-paging-'));
  const journal = path.join(tmpdir, 'paging.journal');
  const entries = [];
  const day = new Date(Date.UTC(2023, 0, 1));
  for (let i = 1; i <= 2300; i++) {
    entries.push(`${day.toISOString().slice(0, 10)} txn ${i}\n    assets:cash    1\n    income\n`);
    day.setUTCDate(day.getUTCDate() + 1);
  }
  fs.writeFileSync(journal, entries.join('\n'));
  ({ child: server, url: URL } = await startServer(['-f', journal, '--serve', '--host', '127.0.0.1', '--port', '0']));
});

test.afterAll(() => {
  try { if (server) process.kill(server.pid); } catch (e) { /* already gone */ }
  try { fs.rmSync(tmpdir, { recursive: true, force: true }); } catch (e) { /* fine */ }
});

test('a paged journal loads and pages without policy violations or errors', async ({ page }) => {
  const violations = await watchViolations(page);
  const pageErrors = watchPageErrors(page);

  await page.goto(URL + '/journal');
  await expect(page.locator('tr.title')).toHaveCount(1000);
  await page.locator('p.paging-nav a', { hasText: 'Older' }).first().click();
  await expect(page).toHaveURL(/\/journal\?depth=1&page=2$/);
  await expect(page.locator('p.paging').first()).toContainText('Showing 1,001 to 2,000 of 2,300 transactions');

  await expectNoViolations(page, violations);
  expect(pageErrors).toEqual([]);
});

// Shift-clicking a year extends the selection from the marked year(s) to
// the clicked one, as an end-exclusive date:FIRST..END search term, whose
// years the row then marks. With no year marked, it selects the clicked
// year in the same tab, as a plain click does; the browser's own
// shift-click (a new window) never happens.
test('shift-clicking a year selects a range of years', async ({ page }) => {
  const pageErrors = watchPageErrors(page);
  const newPages = [];
  page.context().on('page', p => newPages.push(p.url()));

  await page.goto(URL + '/journal');
  const row = page.locator('p.years').first();
  await expect(row.locator('a.current')).toHaveText(['All']);
  // the years row sits with the other controls, behind the disclosure,
  // which stays open across pages once its cookie is saved
  await page.locator('#main-content details.report-controls > summary').click();
  await page.waitForFunction(() => /showcontrols_\d+=1/.test(document.cookie));
  await row.locator('a', { hasText: '2024' }).click({ modifiers: ['Shift'] });
  await expect(page).toHaveURL(/date(%3A|:)2024&depth=1$/);
  await expect(row.locator('a.current')).toHaveText(['2024']);
  await row.locator('a', { hasText: '2026' }).click({ modifiers: ['Shift'] });
  await expect(page).toHaveURL(/date(%3A|:)2024\.\.2027/);
  await expect(row.locator('a.current')).toHaveText(['2024', '2025', '2026']);

  expect(newPages).toEqual([]);
  expect(pageErrors).toEqual([]);
});

test('a link to a transaction on another page opens that page and scrolls to it', async ({ page }) => {
  await page.goto(URL + '/register?q=inacct:assets:cash&page=2');
  // the last row here is the oldest on the page; its account link opens
  // income's register, where it is also the 2,000th newest, on page 2
  const row = page.locator('#main-content .table-responsive tbody tr').last();
  await expect(row).toContainText('txn 301');
  await row.locator('td.account a').click();
  await expect(page).toHaveURL(/\/register\?account=income&txn=301&depth=1#transaction-1-301$/);
  await expect(page.locator('p.paging').first()).toContainText('Showing 1,001 to 2,000 of 2,300 transactions');
  await expect(page.locator('#transaction-1-301')).toBeInViewport();
});
