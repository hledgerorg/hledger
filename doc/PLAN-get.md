# Plan: get command and data-fetching setup UX improvement

Status: all steps and issues done (2026-12-24). See "Later" and "Open questions" for what remains.

Released so far:

- In 2.0.2 (2026-12-24): steps 1 and 2, and `get`'s warning about unsafe `getprices` scripts (see PLAN-release-2.0.2.md).
- For 2.1: steps 3-5 (in main's changelogs), step 6's changes to `getdata`, issues 4 and 13, and step 7.

Goal: a new user can go from `hledger init` to `hledger import --get` and reports using
downloaded transactions and prices, with each step working or saying what to do next.

This came from a review of 2.0.1's `get` command, its helper scripts, and their
interaction with `init` and `import`, by trying them in a scratch directory.

## Issues found

Starter files (`init`):

1. [x] `import` failed after `init`: the example rules file had no `source` rule.
   This also stopped any other rules files being imported.
2. [x] The starter journals didn't include the `prices/*.prices` files saved by `get`, so they had no effect.
3. [x] `get` fetches prices in standard codes (USD), but the starter journals use `$`,
   so value reports showed separate `$` and `USD` amounts.
4. [x] The example CSV's dates are always in 2026, though the years layout's journal is named for the current year.
   So were the default and simple layouts' journals. Now all the example data is dated in the current year.
5. [x] `init`'s next steps don't mention `import` or `get`.

The `get` command:

6. [x] It created `data/` and `prices/` directories even with `--dry-run` or when there were no scripts
   (eg in the home directory, for users of `~/.hledger.journal`).
7. [x] It doesn't say when the prices files it writes are not included by the journal.
8. [x] When a script is missing, it doesn't say how to get one. Get.md doesn't mention `init` either.
9. [x] When a script fails or is not executable, it warns but exits with success, and `import -g` continues.
   This turned out to be right for failed downloads, but not when a script can't be run, see Decisions.
   Permission errors are shown as raw Haskell exceptions.
10. [x] Scripts receive an empty stdin, and their output is shown only when they finish.
    So they can't ask for a password or 2FA code, and slow downloads look like a hang.
11. [x] Each run refetches every commodity's whole price history. Not changing this, see Decisions.
12. [x] A price parse error in the new prices is reported as "could not read existing prices: could not parse new prices".
13. [x] A commodity symbol containing `/` gives a prices file path in a subdirectory, which `prices/*.prices` doesn't match.
    (Or outside `prices/`, if it contains `../` or begins with `/`; or a hidden file, if it begins with `.`.)
    Now these characters are replaced by `_` in the file name.

The scripts:

14. [x] `simplefinjson` and `paypaljson` failed when GNU date was not installed as `gdate`, as on most Linux systems
    (their `date` function called itself endlessly).
15. [x] `getprices` ran its command with `eval`, with the commodity symbol unquoted,
    so a journal's commodity symbol could run shell commands.
    Upgrading doesn't fix copies which users have already installed (from 2.0, 2.0.1 or a 1.99 preview),
    so `get` warns about those, and the 2.0.2 release notes, announcement and get manual say to replace them.
16. [x] `getprices` tried to fetch prices for symbols which can't be tickers (eg "My Fund").
17. [x] `getprices` documented a `-v` option which it didn't have, and which was read as the base currency.
18. [x] `getprices` showed just "command not found" when `pricehist` was not installed.
19. [x] That message is repeated for every commodity.
20. [x] SimpleFIN setup needs three scripts copied, and secrets pasted into two of them.

Docs:

21. [x] There's no single walkthrough of automated downloading. site/src/simplefin.md's workflow doesn't mention `get`,
    and its `hledger import *.rules` predates `import`'s reading of the `rules/` directory by default.
    Its `source` rule also didn't work in a `rules/` directory.

Found in step 6:

22. [x] When a download failed, `simplefinjson` and `paypaljson` printed nothing and exited with success, so `get` couldn't warn,
    and the old data was replaced by an empty file.
23. [x] `simplefincsv` failed if SimpleFIN reported a problem with any bank, which stopped the import of all accounts,
    when used in a rules file as a data cleaning command. An empty file caused a python traceback, similarly.

## Steps

### 1. Fix the small bugs - done

Issues 6, 14-18. `get` now never creates `data/` or `prices/`; a script can't exist without its directory.

### 2. Make the starter files work together - done

Issues 1-3.

- The example rules file reads the example CSV with a `source` rule, so `hledger import --dry-run` shows something right after `init`.
  Its balance assertions are disabled, since they need the account's opening balance.
- The starter `commodity $` directive has `alias:USD`.
- The starter journals have `include prices/*.prices`. An include pattern matching no files is an error,
  so there is a new `prices/manual.prices` file, containing only comments. It's also a place for prices entered by hand.
- The simple layout and the year-dirs example were updated similarly, where applicable.

### 3. Make `get` say what to do next - done

Issues 5, 7, 8, 9, 12, 19.

- When it writes a prices file that the journal doesn't include, it shows the `include` line to add.
  A new file may be matched by an existing glob pattern, so it re-reads the journal to find out (only if needed).
- When a script is missing, it says how to add one (see step 5).
- When a script is not executable, it says so, with the `chmod` command.
- When some data could not be fetched, a final warning says so. When a script can't be run at all,
  it does the rest and then exits with an error (see Decisions).
- The prices phase ends with a one-line summary.
- When `getprices` exits with 127 (a needed command was not found), it's not run for the remaining commodities.
  (Changed in step 9.)
- `import --get` stops if `getdata` can't be run at all.
- `init` suggests `import --dry-run`, when there is example data.

### 4. Let scripts use the terminal - done

Issue 10.

- `getdata`'s output goes straight to our stderr. For `getprices`, only its stderr does, since its stdout is the data.
- Scripts inherit stdin, but only if it's a terminal. Otherwise it's empty, as before,
  so that they can't consume commands which `hledger run` is reading from stdin.
- Ctrl-C stops both hledger and the script. (Ctrl-C handling is not delegated to the script,
  because then interrupting one `getprices` could just move on to the next commodity.)
- Tested in a pseudo-terminal: a hidden 2FA-style prompt, in `get` and in the REPL; live output;
  Ctrl-C in both scripts, leaving no processes behind. The functional tests can't cover these.

### 5. Add a `get` template to `init` - done

`hledger init --template get DIR` adds just the starter scripts and `prices/manual.prices` to an existing setup,
and suggests next steps. When a script is missing, `get` shows this command.

### 6. Write the walkthrough - done

Issues 20-23.

- "Automating downloads" (site/src/automating-downloads.md) goes from `init` to `import -g`, using SimpleFIN's public demo account,
  so readers can try it without signing up. It's written for main/2.1, and says so.
  (The demo account's transaction ids change with every request, so `dedup uid %id` re-imports them; the page mentions this.)
- simplefin.md now covers just SimpleFIN setup, and use with hledger 1.50+.
- `simplefinjson` reads `SIMPLEFIN_ACCESS_URL` from the environment, and no longer needs GNU date.
  `simplefinsetup` asks for the setup token. So no secrets need to be pasted into scripts, except perhaps `getdata`.
- `simplefinjson` and `paypaljson` exit with an error when credentials are missing or the download fails.
- `simplefincsv` shows SimpleFIN's messages about banks as warnings, without failing.
- The starter `getdata` has a `fetch FILE COMMAND` function, which replaces the old file only on success,
  continues after a failure, and makes the script exit with an error at the end.

### 7. Check the scripts in `setup` - done

`hledger setup` has a "downloads" group, checking that the scripts exist, are executable, and are not the unsafe `getprices`;
whether `pricehist` is installed, if `getprices` mentions it other than in comments (just as info, since a custom script might not need it); that there are rules files; and that the prices files are included.
Missing scripts or rules files are shown as info, not problems, since downloading is optional. It doesn't run the scripts.
There are no functional tests for `setup`, since it makes a network request.

### 8. Tidier output - done

- Prices: one line per commodity (new or unchanged, and the latest price's date), instead of 2-4 lines with long paths.
  `getprices`' stderr is captured, and shown only if it fails or provides no prices; or always, and immediately, with `--debug`.
  This changes step 4's behaviour. The drawback: if `getprices` asks for input, the question isn't seen without `--debug`,
  unless it uses the terminal directly (`/dev/tty`, tested).
  The manual just says to use environment variables or a password manager.
- `getdata`'s output is still shown immediately, since it's more likely to ask for input.
- The commands shown (by `--dry-run`, `--debug`, and after a failure) can be run in a shell.
  They no longer seem to overwrite the prices files.
- The starter `getdata`'s "sample stub" message is one line.

### 9. Faster, easier currency prices - done

- The starter `getprices` now gets currencies' prices from frankfurter.dev, using curl, instead of from alphavantage.
  Tested 2026-12: free, no API key, no daily cap (alphavantage: 25 requests per day, 1 per second); it had daily USD prices for
  103 of the script's 108 other currencies (the rest are TVD, and the discontinued BGN, HRK, VEF, ZWD); within 0.14% of ECB's rates on average.
  Drawbacks: no uptime guarantee; its rates are blended from several sources; it has weekend prices, so prices files are bigger.
- Not yahoo, for currencies: it lacked more of them, and pricehist 1.4.16 dates summer rates a day early when run in winter
  (it applies the current UTC offset to all dates).
- Stocks still use yahoo, and cryptocurrencies coinmarketcap, with pricehist. No better free, keyless source was found.
  Stooq now blocks scripts. If yahoo stops working, Tiingo (free signup) might be the best replacement.
- The `sleep 0.5` is gone; only alphavantage was seen to need a delay.
- So `pricehist` is needed only for some commodities, and after an exit code of 127, `get` now tries the remaining ones.
  A message which is the same as last time is not repeated.

### 10. Parallel price downloads - done

- `get` runs up to 4 `getprices` at once. The output is the same, in the same order, and files are still written one at a time.
- 2.0's starter script gets currencies from alphavantage, which rejects simultaneous requests. So when a download fails,
  `get` waits for the others to finish, then tries it once more, alone, showing only the second result.
  Drawbacks: commodities which always fail are tried twice, and the retries might use up some of alphavantage's 25 requests per day.
- There's no retry when a command is missing (127), or when there's just one commodity, or with `--debug`, which downloads one at a time.
- If a `getprices` asks for input with `/dev/tty`, several questions could appear at once.
- Rejected: running in parallel only if the script says that's safe (a hidden rule, and no gain for existing scripts).
  A `--jobs` option could be added if someone needs it.

### 11. Show which data files were saved, and tidy the layout - done

- After running `getdata`, `get` shows the files created or rewritten in `data/` ("2 files saved: a.csv, b.json", or "no files saved in data/"),
  so that it's clear whether a quiet script did anything. More than 5 are just counted.
- It compares modification times and sizes. So a download which keeps the server's modification time (eg `curl -R`),
  and has the same time and size as before, is not noticed.
- Not the number of new transactions, as for prices: only the rules files can tell that, and reading them is `import`'s job.
  To see that without importing, run `import --dry-run` after `get`.
- Each phase has a heading, bold if supported, with its results indented below; the last line for prices is eg "6 commodities: 1 updated, 5 unchanged".
  Starting with "6 commodities", so it doesn't look like another commodity's line. It's omitted when there's just one.
- Not fetching transactions and prices at the same time: prices now take just a second or two, and there could be two password prompts at once.

### 12. Notice bad downloads - done

- 2.0.2's `simplefinjson` and `paypaljson` ignored curl's errors, so in a network outage they saved bad data and reported success. Fixed earlier (step 6),
  but users must update their copies.
- The starter `getdata`'s `fetch` treats empty output as a failure, and `get` points out empty files, for any `getdata`.
  Data which is wrong but not empty (eg an error message in JSON) can be detected only by the download script.
  `paypaljson` now checks for this, and warns if there are more transactions than it can get (500). It could fetch the other pages, but that needs testing with a real account.
- `import` reports a `source | COMMAND` which fails, and leaves that file's `.latest` or `.seen` file alone.

### Later

- Perhaps opt-in templates for particular services, eg `init --template simplefin`, adding the scripts and an example rules file, if users ask.
  Not in the default or `get` templates: most users wouldn't need them, and there would be more old copies to keep updated.
  To decide: where the scripts go, and how rules files find them.
- Ask for prices only since the last saved one, instead of the full history each time.
- Report the pricehist date bug.
- Remove `get` and `setup`'s check for unsafe `getprices` scripts, after a few releases.

## Open questions

- Should `get` write prices in the journal's own symbols (`$`)? It would help existing users with no alias,
  but could mix symbols in their existing prices files. Recommended: not for now; rely on the alias, and hint about it.

## Decisions

- `get` doesn't create the `data/` and `prices/` directories: they do nothing without a script in them,
  they would appear in unexpected places like the home directory, and `init` creates them with the scripts.
- `get` is lenient about failed downloads, as it was in 2.0: they are often temporary, so it collects what it can, shows warnings, and exits
  successfully; and `import --get` imports what was downloaded. (At first, on main, any failure was an error, and `import --get` stopped
  if `getdata` failed.) But when a script can't be run at all (not executable, or exit code 127), which needs fixing, it's an error,
  and `import --get` stops if that's `getdata`. A drawback: a cron job can't detect failed downloads by the exit code, only by the output.
- `get` keeps fetching each commodity's whole price history, up to today. This fills in past gaps,
  caused by failed requests, rate limits, or changing providers. And fetching just the new prices would save little:
  in a rough test (on a slow link), one year's prices took no longer than three days' (from yahoo or coinmarketcap).
  A possible improvement: for commodities no longer held, stop at the date the balance reached zero,
  which would also avoid repeated errors for delisted ones.
- `init`'s `--layout` option was renamed to `--template`, which is a better fit for `get` (not a whole layout),
  and avoids giving `--layout` a third meaning, besides those in the balance commands and print.
  The old name, released in 2.0, still works, with a deprecation warning.
