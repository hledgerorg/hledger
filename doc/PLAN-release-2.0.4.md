# Plan: hledger 2.0.4 release

A small bugfix release for 2.0.3 (2026-12-27), made from 2.0-branch, mainly for lot tracking and hledger-web in Firefox.
Planned, backported and released on 2026-12-30. No security fixes, so nothing is embargoed.

## Scope

Already on 2.0-branch since 2.0.3: 203e7c953, 79e72b11c and 2e66e2402 (lot labels containing colons,
and errors' line numbers, #2902), and two doc fixes.

Ten commits from main, copied with `jj duplicate`, with one conflict (an import line in Lots.hs):

- f323cba03, 1c0943f63 lots: a written gain can be rounded up or down (#2899)
- 8b2657f3e web: the sidebar appears below the title in Firefox (#2900)
- 1721d1696 run, repl, shell aliases: arguments containing `|` or `;`
- 65e18da12 add-ons receive options like -5 and -n5 unchanged
- 85c5c2eb8 import: report failed data commands
- eaca68ffb, c90e42461, 5721ba702, d4bc420c4 setup: small fixes and clearer messages

**Left for 2.1:** 203516ea1 (right line number in more posting errors: a large, new rework of the error code, affecting only error display);
a6c8b18ab (non-ASCII text in CSV errors and separators: it replaces the CSV parser); b24264362 and c16f5bc1c
(small `get` fixes which conflict with 2.0's Get.hs); performance work, including #2879; megaparsec 10; and all new features.

## Release process

- [x] Scope and backport (2026-12-30), local
  - import/source-failed.test's third test uses the `dedup` rule, which is hidden in 2.0.x; the branch's copy does without it
- [x] Set the version to 2.0.4; manuals
- [x] Changelogs and relnotes, dated 2026-12-30.
  If releasing on another day, update the date in both (on 2.0-branch and main), and in relnotes' current release link
- [x] Build all packages with -Werror, and test, at the release version: 2774 functional, 238 web server,
  99 browser tests and the doctests passed
- [x] Copy the changelogs and relnotes to main, dropping from main's drafts what 2.0.4 announces
- [x] Install page (`just installpage`), uncommitted in the site repo until the release is published. ghrelnotes needs no change
- [x] Binaries from the final commit, 81c9d79fc (`just ghbin`); checked `--version`.
  They were delayed for over two hours by a GitHub Actions outage
- [x] Install page: the `--version` example, by hand
- [x] Tags, Hackage. The first upload failed because Hackage was down (503 errors); nothing had been uploaded, and a retry worked.
  All four packages match the tag
- [x] Push 2.0-branch and the tags; GitHub release
- [x] Then push main and the site repo (these go live on hledger.org)
- [x] Update the site's 2.0 manuals for 2.0.4, before pushing the site
- [x] Announce, briefly (doc/ANNOUNCE.short)
- [x] main: update the changelogs, leaving out what was announced in 2.0.4

Follow-up ideas for the Linux binaries workflow are in PLAN-post-2.0.md.
