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

Presentation (decided Dec 1): the changelogs and relnotes.md describe stable releases only;
the previews live in relnotes199.md.

- Each CHANGES.md has `# 2.0 2026-12-01` (the 1.x -> 2.0 view, whose intro points to relnotes199.html),
  then 1.52.4 and older. The 1.99.x sections and the 1.99.6 -> 2.0 view are removed (they're in git history).
  This works the same on GitHub and Hackage, and needs no special cases in the tools.
- relnotes199.md (doc/, symlinked into site/src and listed in SUMMARY.md under Release notes):
  a "2.0 (since 1.99.6)" entry assembled from the removed changelog sections, then the 1.99.6-1.99.1 entries moved from relnotes.md.
- relnotes.md: the 2.0 entry is generated at release by `just relnotes` from the 1.x -> 2.0 view.
  tools/relnotes now takes a non-preview release's previous release to be the previous non-preview one,
  so 2.0's credits are since 1.52.4 (trial run Dec 1: 20 authors).

Phase 1 removals are listed, for later review, in a scratch file
(changelog-2.0-removals.md in the session scratchpad).

## Decisions

- The 2.0 changelog sections cover all changes since 1.52.4; the previews, and 2.0's changes since 1.99.6,
  are only in relnotes199.md (above). (Superseded: since-1.99.6 sections in the changelogs.)

## Pre-release tasks

In order.

- [x] Draft changelogs from 1.99.6 (`just changelogs`, Nov 28)
- [x] Polish the 1.99.6 -> 2.0 changelogs
  - [x] phase 1 cleanup: hledger-web, hledger-ui, hledger, hledger-lib, project (Nov 28; to review)
  - [x] phase 2 edits (Nov 28; to review)
  - [x] phase 3 links, `just changelogs-check` passes (Nov 28)
  - [x] review; re-run `just changelogs` for later commits; finalised Dec 1 (c4d8fa384): hash headings removed, both 2.0 headings dated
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
- [x] Decide how CHANGES.md and relnotes.md present the two views (Dec 1; see Changelogs above)
- [x] Move the 1.99.x release notes, and the 1.99.6 -> 2.0 changes, to relnotes199.md; remove the 1.99.x changelog sections (Dec 1).
  relnotes199's 2.0 credits (since 1.99.6) were taken Dec 1; recheck at release if more authors' commits land.
  Still to do at release: `just relnotes` for the 2.0 entry, and update relnotes.md's intro ("A reminder of current status"), which describes the preview period.

## Release process

Following doc/RELEASING.md's release script (major release steps). Dec 1 progress:

- [x] Phase 1: trial `just oldest`/`just ghbin` on b798b36a7 all passed (mac-x64's Nov 19 failure gone);
  options help, command docs, manuals, anchortest; site scripts/redirects (site f6877c421, 1.99.6 snapshot dropped)
- [x] Phase 2: `just relbranch 2.0`; rel manuals; `just manuals-site` (site 6451cb506; moved after relbranch,
  since it needs VER-branch and the 2.0 version - fix the script's order); relnotes with summary and
  a "hledger 2 and AI" intro (also at the top of ANNOUNCE); CREDITS; announcements; installpage and
  preview wording removed from site pages (site 58f906c6b); ghrelnotes preface (upgrading, AI)
- [x] `just ghbin` from 2.0-branch 30d558d27 (started ~15:00)
- [x] cherry-picked CREDITS, relnotes, announcements/AI/README/ghrelnotes to main
- [x] Phase 3: release builds passed; reltags; hackage upload (all four live); pushed site, 2.0-branch, tags, main;
  `just ghrel` draft reviewed (mac-arm64 binary shows 2.0-g30d558d27), published as Latest
- [x] Phase 4: server: `rm -rf out2/1.99.6`, `make build` (needs `bash -lc` for mdbook), caddy restarted
  (`make caddy-validate` fails without the Cloudflare token; `caddy adapt` checks syntax);
  unversioned manual urls now redirect to /2.0/. main: version 2.0.99 (`just devver` would have set 1.99.99),
  manuals, changelogs
- [x] announced (matrix, irc, mail list, mastodon, bluesky, x, forum, pta.o)
- [x] push main's post-release commits
- [x] update RELEASING.md (manuals-site order, server build/caddy notes) and `devver` (now takes the release version): b74c6ce72
- [x] commit this plan; RELEASING: jj-colocated cautions, no SUMMARY.md (summary drafted in the plan or announcements)
