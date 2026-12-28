# hledger 2.0.3 and 1.52.5 security releases

Status: done. Both released and announced 2026-12-27, from 2.0-branch and 1.52-branch. Bugfix releases, fixing security problems mostly in hledger-web.
Advisory: [GHSA-r6wg-6qwc-2h5x](https://github.com/hledgerorg/hledger/security/advisories/GHSA-r6wg-6qwc-2h5x), published the same day.
Everything was kept private until the first `just ghbin`, which disclosed the fixes.

## Decisions

- Prepare both in parallel, each in its own git worktree; publish one at a time, 2.0.3 first, then 1.52.5 straight after.
- Not waiting for the reporter's reply.
- One advisory for everything, no CVE. Publish it on release day, since the public release notes already described the problems and cited it.
- The maintainer reviewed all the code changes; the 1.52.5 notes say so, and cite the AI policy's exception for security fixes.
- Use 2.0's release workflow for both, since it finds binaries by the tag's commit; 1.52's takes the latest runs, which could be 2.0.3's.

## Results

- Released commits: 2.0.3 is fd5d16495, 1.52.5 is 2a46e0bba. 2.0.3 is marked as latest.
- Local builds of both branches were warning-free. 2.0.3: 2753 functional, web server and 97 browser tests passed.
  1.52.5: 1239 functional and web server tests passed; the browser tests were not run.
  1.52.5's later dependency changes were tested by the GitHub builds, not by another local functional test run.
- The exploits and foreign Host headers were refused by the final local builds of both.
  The exploits were also refused by both releases' mac-arm64 binaries from GitHub.
- A complete DNS rebinding attack in a browser was not tested; the advisory says so.
- 1.52.5's binaries needed three extra fixes on 1.52-branch, because things had changed since 1.52.4:
  - mac-arm64: GitHub no longer runs macos-14 builds, so it now uses macos-15.
  - windows: the runner's newer GHC couldn't compile encoding 0.10.3, so stack914.yaml now uses 0.10.4.
  - linux: cabal chose the new modern-uri 1.0, which changed its API, so it is now limited to <1.
    This would also have broken `cabal install hledger-1.52.5`.
- 1.52.5's mac binaries need macOS 15 or newer.
- 1.52's old release workflow did not start when the tags were pushed.

## Follow-up

- [x] Announce (mail list, mastodon, bluesky, x)
- [x] main: keep the two hledger-web fixes (host names, JSON API newlines) out of the next changelogs draft, since 2.0.3 announced them.
  Done by moving the changelogs' resume point past this release's commits, to 62cc7506.
