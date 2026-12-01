# Plan: hledger 2.0 release

Target: Tue Dec 1, 2026. Planned Sat Nov 28.
A major release, ending the 1.99.x preview series, following doc/RELEASING.md's release script.

## Scope

Deliverables for a major release: changelogs, release notes, github release with binaries,
hackage upload, updates to the Install and Upgrading pages, website manuals for 2.0,
website scripts/redirects, announcements, then a new dev version on main.

State on Nov 28:

- 153 commits since 1.99.6 (to 49dc110f), including: assert rules (assert directive, check arguments,
  skip lines), change:/balance: query terms and amt: with a commodity, holdings gains during the report
  period, the init command, files --tree/JSON, find: searching hidden and inherited tags,
  amount expressions in costs and CSV rules, apply year scoping, fixes for changes that would make
  the journal unreadable (add, import, web; #2869), lots fixes, and perf work.
- 1 breaking change marked with `!`: register hides zero-amount postings unless -E is used (#2836).
  Found in phase 1 cleanup: account names with an empty part are an error; apply year is scoped,
  and an unmatched end apply year is an error (#2852); Ledger-style `assert EXPR` is an error,
  and hledger-check-fancyassertions is removed. For the API: Query's Amt has a new field; jfiles and jauxfiles changed type.
- Open PRs: #2868 (draft, web refactor).

## Changelogs

The changelogs get two views of 2.0:

1. **1.99.6 -> 2.0**: the changes since the last preview, drafted and polished as usual
   (the changelogs skill's phases), one package at a time: hledger-web, hledger-ui, hledger, hledger-lib, project.
2. **1.x -> 2.0**: additional changelogs combining the whole 1.99.x series, for users upgrading from
   the last 1.x release, 1.52.4.

At release time, the 1.99.1-1.99.5 changelog sections are hidden, and the 1.99.6 -> 2.0 and
1.x -> 2.0 changelogs are provided.

- The 1.99.1-1.99.5 release notes are kept for a while in relnotes199.md.
- The 1.99.6 -> 2.0 and 1.x -> 2.0 changelogs and release notes both go in the usual
  CHANGES.md and relnotes.md files; exact presentation to be decided.

Phase 1 removals are listed, for later review, in a scratch file
(changelog-2.0-removals.md in the session scratchpad).

## Decisions

- The 2.0 changelog sections cover only the changes since 1.99.6, like the previews';
  the 1.99.x series is rolled up separately (above).

## Pre-release tasks

In order.

- [x] Draft changelogs from 1.99.6 (`just changelogs`, Nov 28)
- [ ] Polish the 1.99.6 -> 2.0 changelogs
  - [x] phase 1 cleanup: hledger-web, hledger-ui, hledger, hledger-lib, project (Nov 28; to review)
  - [x] phase 2 edits (Nov 28; to review)
  - [x] phase 3 links, `just changelogs-check` passes (Nov 28)
  - [ ] review; re-run `just changelogs` for later commits before finalising
  - [x] second batch, 49dc110f..6688d535 (mostly web and charts): drafted and polished into the since-1.99.6 sections (Dec 1; to review).
        New breaking change: more than one CSV `source` rule is an error (#2862).
        Removals and merges listed in changelog-2.0-removals-2.md (session scratchpad).
  - [x] copy the second batch into the since-1.52.4 sections (Dec 1; to review)
- [x] Look for new breaking changes since 1.99.6, including ones not marked with `!` (Nov 28).
  None beyond those found in phase 1 cleanup. Checked and not breaking: CSV amount expressions
  (common amount forms like `$-5`, `USD -5`, `€-1.234,56` parse as in 1.52; changed ones were errors);
  jfiles' JSON (no command or endpoint outputs a whole Journal). Lots, holdings and init are new in 1.99.x,
  so their changes don't affect 1.x users.
- [x] Update the Upgrading to hledger 2 page (site/src/upgrading.md, site repo; Nov 28, uncommitted):
  init, row queries and assert rules in What's new; empty account name parts, Ledger-style assert and
  stray end apply year in Errors; apply year in file reading; fancyassertions, register zero amounts,
  change:/balance: prefixes, files and accounts --locations in commands.
  Dec 1, uncommitted: the CSV source rule error, and hledger-web's new defaults.
  The new links point to /2.0/hledger.html, which exists only after the release's manuals snapshot;
  the older /1.99.6/ links (also in start-tracking-lots.md) are switched to /2.0/ too (Dec 1, anchors checked against the 2.x manual).
- [x] Draft the 1.x -> 2.0 changelogs (from 1.52.4), all five (Nov 28; to review).
  Each changelog now has, below the commit hash heading: `# 2.0 (since 1.52.4) 2026-12-01` (the overall changes)
  and `# 2.0 (since 1.99.6) 2026-12-01` (the recent changes), then the old 1.99.x sections, still to be dropped.
  Rules used: net change from 1.52.4 only (no fixes for preview-only bugs, nothing already in 1.52.x,
  nothing added then removed); successive changes merged; features new in 2.x described as they are in 2.0;
  breaking changes collected at the top (hledger's follow the Upgrading page); shared changes are pointers to the hledger changelog.
  hledger's overall view is grouped by workflow (Nov 28; the recent view has the same order, with flat headings): Breaking changes, Highlights (overall view only), Running hledger,
  Getting data in, Journal format, Investments, Reporting, Performance, Other; the former sections are third-level headings within these.
  In the overall view, Highlights comes before Breaking changes; new errors are last within Breaking changes;
  and items within each section go roughly in the order a user meets them, simplest first, with fixes after features and lot-related items last.
  tools/relnotes demotes changelog headings by two levels, so check how the third-level headings look in the release notes.
  Any later change to a "since 1.99.6" section may need making in the "since 1.52.4" section too.
- [ ] Decide how CHANGES.md and relnotes.md present the two views
- [ ] Move the 1.99.1-1.99.5 release notes to relnotes199.md; hide the 1.99.1-1.99.5 changelog sections (at release time)

## Release process

To schedule; see doc/RELEASING.md's release script (major release steps).
