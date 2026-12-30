# Plan: hledger 2.0.4 release

A small bugfix release for 2.0.3 (2026-12-27), made from 2.0-branch, mainly for lot tracking and hledger-web in Firefox.
Planned and backported on 2026-12-30. No security fixes, so nothing is embargoed.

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
- [ ] Binaries from the final commit (`just ghbin`, by the maintainer); check `--version`
- [ ] Install page: the `--version` example, by hand
- [ ] Tags, Hackage
- [ ] Push 2.0-branch and the tags; GitHub release
- [ ] Then push main and the site repo (these go live on hledger.org)
- [ ] Update the site's 2.0 manuals for 2.0.4
- [ ] Announce, briefly
- [ ] main: update the changelogs, leaving out what was announced in 2.0.4
