# Plan: hledger 2.0.1 release

A bugfix release for 2.0 (2026-12-01), with some small improvements and one new import option,
made from 2.0-branch. Planned and backported on 2026-12-23.
Target date: not yet set; aim for before the new year, when many people start or return to hledger.

## Scope

77 commits from main, copied in main's order onto the local bookmark `backport-2.0.1` (based on 2.0-branch),
then one commit hiding two of the features they bring (7e77e80b6).
List them with `git log 2.0-branch..backport-2.0.1`; each copy ends with `(cherry picked from commit ...)`.

- **Regressions:** #2891 add/import don't create the default journal; #2410 add's colours on Windows.
- **Wrong numbers without an error:** #2892 import's decimal mark; #2882 lot costs with digit group marks.
- **Build:** #2878 modern-uri 1.0 and req 4.
- **Import:** #2884, #2057 the import check refusing valid entries (account types, lots, commodity aliases);
  rule-omitted amounts; glob file arguments (#2053); archive file dates.
- **Lots:** all fixes to reading lot entries: 101bc840b, 27060ee42 (#2882), 430a742c0, 819f384bb, 074b34b47,
  54a7d2b65 and 1aade4ff3 (#2894), 0d3067854, 5843c2ad8, 2bdf69ac3; and 589763e67 (--infer-equity: one conversion
  account per commodity pair).
- **Other fixes:** #1683, #2490 (hang guards), #702, #1532, #1829, #1849, #2056, #2441, #2459, #2470, #2789, #2876;
  holdings totals style; stats blank line; two hledger-web fixes.
- **Improvements:** stats MB/s, peak memory and market price counts; holdings XIRR blank under a year;
  check commodities marking P directives; the pre-1.50 balancing note deprecating --txn-tolerance=display (87fd969d1);
  #2854 Ledger's fixated costs rejected with a clear error.
- **One new option:** `import --to FILE` (#2884).
- **Hidden features:** import's dedup rule and CSV `if` comparisons (amounts, dates, day/month) are copied,
  to keep the import and CSV code identical to main's, but hidden by 7e77e80b6 (see Decisions).
- **hledger-web:** the report parameter refactor, journal/register links keeping all options, the dimmed Chart row.
- **Docs, packaging:** manual fixes (#2047, #2053, #2471, #2884, lots, print, value reporting, import advice,
  "Since 2.0", preview wording); nix flake; docker; .gitignore updates; test renumbering (1a2cfa8ef).
- **Already on 2.0-branch:** open-browser >=0.4 (f4c4829fe, for Stackage LTS 24 and Debian, #2875); Russian translation updates.

**Excluded:** CSV merge by/while and each row (newest, largest; its syntax should settle first); hledger-ui's
`*`, `!`, `u` and the edit-in-place code (#632); bse's unrealised gain and retained earnings rows (#1019) and their
follow-ups; performance work (80e797308, 5f53836fb, 877e79752 #2879); the stack snapshot bump (e646617b9);
main's version and generated-file commits.

## Decisions

- **2.0.1 now, 2.1 on 2027-03-01** as usual, rather than an early 2.1: 2.1's breaking changes need previews and a
  translation freeze, and packagers have only just caught up with 2.0. A 2.1 preview may follow 2.0.1 for
  people wanting the newest features.
- **Variant B** (with dedup, --to and the if comparisons): without them, three import fixes had to be ported by hand
  onto import code that never existed on main, and two of #2892's tests (one the only test of its read-back check)
  would have been dropped. With them, Import.hs, ImportState.hs, Lots.hs, the import tests and csv.test are identical
  to main; RulesReader.hs differs only by the merge code.
- **Hide dedup and the if comparisons** (7e77e80b6), as clearly new features, to keep to the usual policy for minor releases.
  The `dedup` keyword is dropped from the rules parser's directives, so it is an unknown rule and import always uses
  overlap detection, as in 2.0; and `csvFieldComparisons = False` in RulesReader.hs makes every field matcher a regular
  expression, as in 2.0. Their code stays, unreachable; their docs and tests are removed (a unit test checks the hiding).
  `--to` is kept: it answers #2884's problem with split journals, and is one option, not new rules syntax.
  So the release notes can say "fixes and small improvements, plus import's new --to option".
  (hledger-lib's API changes, from the fixes and the dedup work's module rename, don't matter much: it has few users.)
- **Breaking changes included deliberately:** #2882's lot names, 589763e67's conversion accounts, #2854,
  and the stricter lot disposal checks; better now than after more data depends on the old behaviour.
- **Keep 2.0's stack snapshot** (nightly-2026-11-18), adding only the haskeline 0.8.4.1 pin for #2410.
- **Don't require open-browser 0.5.1**: hledger calls it only on Windows, where 0.4 and 0.5.1 behave the same,
  and 0.4 is what Stackage LTS 24 and Debian ship.
- **The commitlint failure** of the copied "address comments" (7a8c5405b, a contributor's docker follow-up) is accepted.

## The backport

Done with `jj duplicate`, one commit at a time. Hand changes:

- 6cdfc52c8 (a bse fix): only its `postingCostIsRedundant` helper (Balancing.hs, Posting.hs, Lots.hs), a pure refactor
  the lots fixes build on, committed as `dev: lots: add postingCostIsRedundant, ...`.
- Dropped parts: changes to hledger/test/balancesheetequity.test (not in 2.0; from 6cdfc52c8, 430a742c0, 589763e67),
  doc/DECISIONS.md (430a742c0) and doc/PLAN-import-dedup.md (a7b1782d5, 727a23bee), which are main-only dev docs.
  Lost coverage: 430a742c0's check that unpriced disposals keep `bse -B` balanced.
- hledger-web/Hledger/Web/App.hs (a290df4f2): its lines without the bse-only `onBalancesheet`.
- stack.yaml (a876bce4c): 2.0's snapshot plus the haskeline pin.

Packaging notes for the changelog: hledger now needs text >=2.0 (2eeb31ba3), haskeline >=0.8.4 on Windows (a876bce4c),
and allows modern-uri 1.0 / req 4 and open-browser 0.4.

Verified on 2026-12-23 at the backport's tip (7e77e80b6): `stack build --ghc-options=-Werror` (all packages);
`just functest --hide` 2747/2747; hledger-web's test suite 227 examples, 0 failures.
Before the hiding commit, which changed no web code: browser tests 97/97; `just embedtest`. Not run: doctests.

## Breaking changes (for relnotes.md's list)

- Relative dates in periodic rules are relative to today, not January 1st (#1843, #1849).
- Ledger's fixated costs (`{=X}`, `@ =X`) are an error (#2854).
- Some lot disposals with equity conversion postings are now errors: conversion postings at the sale price
  instead of the cost basis, or not matching the lots' basis; a loss posted to an expense account there needs
  `type: G` (819f384bb, 074b34b47, 1aade4ff3).
- Lot names show costs without digit group marks (#2882).
- --infer-equity uses one conversion account per commodity pair (589763e67).
- Unpriced lot disposals are recorded at cost basis (430a742c0).

## Release process

- [x] Scope, backport, build and tests (2026-12-23)
- [x] Move 2.0-branch to `backport-2.0.1` (local), then delete the work bookmark
- [x] Set the version to 2.0.1; manuals (`just manuals`)
- [x] Changelogs (`just changelogs`; edit; `just changelogs-finalise`), mentioning --to and the packaging notes,
  and leaving out the hidden features (their copied commits will show up in the drafts)
- [x] Relnotes (`just relnotes`), with a summary and the Breaking changes entry above
- [x] Install docs (`just installpage`), ghrelnotes
  - the Install page changes are in the site repo, uncommitted until the release is published
- [x] Binaries from the final commit (`just ghbin`); check `--version`
  - `just oldest` passed at 185905676; the binaries are from 00f355edd, which changes only stack.yaml
  - it took three tries: 2.0's snapshot has encoding-0.10.3, which doesn't build with containers-0.8.1 (GHC 9.14.2);
    nightly-2026-12-07 has crypton-2.1.12, which doesn't build on Intel macs.
    So: 2.0's snapshot, plus encoding-0.10.4.
- [x] Copy the changelogs and relnotes to main
- [x] Tags (local), Hackage (all four packages match the tag)
- [x] Push 2.0-branch and the tags; GitHub release
- [x] Then push main and the site repo (these go live on hledger.org)
- [x] Announce
- [x] main: move stack.yaml off crypton-2.1.12: it doesn't build on Intel macs, and x86-64 binaries built with it
  (eg main's Windows binaries from 2026-12-07 to 12-23) can crash on machines without AVX2.
  Now nightly-2026-12-18, with crypton 2.3.4. (stack912.yaml and the scripts are still on nightly-2026-12-07.)
  - snapshots from 2026-12-20 on use GHC 9.14, and lack req, warp, yesod etc. for now
- [x] Update the site's 2.0 manuals for 2.0.1
- [ ] Maybe a 2.1 preview (2.0.99.1) soon after

## AI usage

Session 70f0d250 (Claude Opus 5.5), 2026-12-23: about 107k output tokens for the release planning, scope discussions,
backport and this plan. 5k is on 1a2cfa8ef (test renumbering); the rest, about 100k, is on this plan's commit.
Then 27k on 7e77e80b6 (hiding dedup and the if comparisons), and this update's on its own commit.
Later steps record their own usage, measured since the latest of these, in their commits.
