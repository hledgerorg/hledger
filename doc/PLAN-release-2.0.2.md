# Plan: hledger 2.0.2 release

A small bugfix release for 2.0.1 (2026-12-23), made from 2.0-branch,
mainly to fix a security problem in the starter `getprices` script. Planned and backported on 2026-12-24.
Release date: 2026-12-24.

**Released 2026-12-24.** Until then, main and 2.0-branch were not pushed, since their commits describe the problem.

## The security problem

`prices/getprices`, the starter script for `hledger get`, ran its download command with `eval`, with the commodity symbol unquoted.
So shell code in a commodity symbol was executed. Affected: the script provided with 2.0 and 2.0.1
(by `hledger init`, or copied from the repo), or in the repo since the 1.99.3 preview, and users' copies of it, which upgrading hledger doesn't change.

- **Severity: high.** It can run any command as the user, with nothing obvious on screen.
- **Likelihood: low.** The user must have this script, run `get` or `import --get`,
  and have a malicious commodity symbol in their journal, eg from importing data containing names chosen by others.
- The odd symbol would be visible in `import --dry-run` and in the journal. No known attacks.

## Scope

Four commits from main, on the local 2.0-branch.
The first three were copied with `jj duplicate`, without conflicts; the last was adapted by hand to 2.0's Get.hs,
and its manual section describes updating the script without `init --template get`. They change only the hledger package, helper scripts and examples.

- 260844fc7 `getprices`: the security fix; symbols that can't be tickers are skipped
- 5c6b3d461 `get` doesn't create unneeded directories; `getprices` explains a missing `pricehist`;
  `simplefinjson` and `paypaljson` work without `gdate`
- d6b0dd768 `init`: the starter files work with `import` and `get`
  (in 2.0.1, `import` fails right after `init`, and downloaded prices have no effect)
- b40dda27b `get` warns about an unsafe `getprices` script, and limits what it's passed (see Decisions)

**Left for 2.1:** `get`'s new guidance and error exit status, and letting scripts use the terminal
(larger, and they change behaviour); `init`'s `get` template and its `--template` option (new features).

## Decisions

- **Protect users who upgrade but keep their old script:** `get` recognises the unsafe script by its `eval "$CMD"` line,
  always warns, and doesn't pass it symbols containing shell characters. With any other script, no symbols are skipped,
  so people whose own scripts handle unusual symbols aren't affected. The remedy is to update the script,
  described in the get manual. This check could be removed after a few releases.
- **Don't publish example exploits** in the release notes, announcement or this plan. (The fix and its test do show the mechanism.)
- **A full release** of all four packages, as RELEASING.md recommends, though only hledger has changes.
- **Building the binaries discloses the fix,** since `just ghbin` pushes the branch to GitHub.
  So finish everything else first, then build, publish and announce with little delay.

## Announcement

The release note is in the changelogs and relnotes.md. doc/ANNOUNCE remains the 2.0 announcement.

> hledger 2.0.2 is released. It fixes a security problem in the starter `getprices` script,
> used by `hledger get` and `import --get` to download market prices:
> it could run shell commands contained in a commodity symbol.
> This is unlikely to affect you, but could be serious, especially if you import data containing names chosen by others.
>
> If you have a `prices/getprices` script which came from hledger 2.0, 2.0.1 or a 1.99 preview, please replace it;
> upgrading hledger does not update it. See https://hledger.org/hledger.html#updating-getprices.
>
> Also, after `hledger init`, `import` now works, and reports use the prices downloaded by `get`.
>
> https://hledger.org/relnotes.html
> https://hledger.org/install

## Release process

- [x] Scope and backport (2026-12-24)
- [x] Build and tests at the backport's tip (8bc8f37cb, 2026-12-24): `stack build hledger --ghc-options=-Werror`;
  `just functest --hide` 2753/2753
- [x] Build all packages there, with -Werror
- [x] Move 2.0-branch to the backport (local)
- [x] Set the version to 2.0.2; manuals (`just manuals`); functional tests again, 2753/2753
- [x] Changelogs, security first; dated 2026-12-24. If releasing on another day, `just changelogs-finalise`
- [x] Relnotes, with a summary. Rerun `just relnotes` if the changelogs or the date change
- [x] Announcement (above); install docs (`just installpage`); ghrelnotes needs no change
  - the Install page changes were committed in the site repo just before the release was published
- [x] Copy the changelogs and relnotes to main (again, if they change)
- [x] Binaries from the final commit, 0e791eb69 (`just ghbin`, by the maintainer; about 23 minutes); check `--version`
- [x] Tags, Hackage
- [x] Push 2.0-branch and the tags; GitHub release
- [x] Then push main and the site repo (these go live on hledger.org)
- [x] Update the site's 2.0 manuals for 2.0.2, before announcing: the release notes link to the new "Updating getprices" section
- [x] Announce
- [x] main: update the changelogs, leaving out what was announced in 2.0.1 and 2.0.2

Follow-up work on `get` and its scripts is in PLAN-get.md.
