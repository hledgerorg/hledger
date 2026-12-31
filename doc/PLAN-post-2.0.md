# Plan: after hledger 2.0

Follow-ups and ideas collected on 2.0's release day (2026-12-01), to be worked on later.
The release itself is recorded in doc/PLAN-release-2.0.md.

## hledger.org & home page updates

The home page (site/src/index.md) has the logo and tagline, a "hledger 2 is here" banner, three screenshots,
a rotating quote, and a quick example. Items in rough working order; the lot tracking example best explains why 2.0 matters.

- [x] A "hledger 2 is here" banner under the tagline, linking to What's new (relnotes), Install and Upgrading
  (882f774d7 in site/). Gold-bordered, easy to remove in a few months.
- [x] "2.0 by the numbers", inside the banner: 2-3x faster than hledger 1, 12 languages, 204 contributors,
  17k commits, 20 years of development. They count up on load (not with reduced motion).
- [x] The tagline in all twelve languages (9f413b948 in site/): alternating English with other languages in a random order,
  for a few seconds each, with gentle fades; and not with reduced motion. The translations are machine-made;
  ga and haw especially need checking by a speaker.
- [x] Clean up the announce / release docs flow more. Map them. Reduce duplication (Upgrading whats new.. AI notes..).
  More gradual and readable progression from home page/announcements to the wall-of-text relnotes.
  Done: a new What's new page (site/src/whatsnew.md) between the home banner and the relnotes, holding the AI note;
  upgrading.md reorganised and focused on upgrading, with a fuller "Staying compatible with hledger 1";
  the relnotes intro, AI.md and ghrelnotes (and the published 2.0 GitHub release) link to it.
- [x] update AI usage reports. Done 2026-12-04: Sep-Nov reconciled (new `just ai reconcile`; site/finance commits counted;
  monthly entries dated at month end). Next: December's "Monthly update" (doc/ai/README.md) in early January.
- [x] Upgrade the hledger-web demo (demo.hledger.org) to 2.0.
- [x] Refresh the screenshot strip to show what's new: holdings in the CLI, a built-in chart, hledger-ui, hledger-web light and dark;
  and the charts page's screenshots and example page. Done 2026-12-14: made by `just screenshots site/src/images`
  (tools/termshot.py, tools/screenshots.js); the charts demo page by `just chartsdemo-page`. Keys s/f/t/h added site-wide.
  Left: web.md's hledger-web screenshots are from 2020 (see the UI overview item).
- [x] Investigate/fix mdbook's "search index is very large (10458009 bytes)" warning when building the site.
- [x] Make the quick example show lot tracking: after the basic transactions, buy shares, sell some,
  and show the inferred cost basis and capital gain. Keep home-page-example.journal in sync.
- [x] Add examples/screenshots/demos to whatsnew ?
- [x] A short terminal demo (site/src/demos/ has asciinema casts): `hledger init`, a couple of entries,
  `bal -M --chart`, then a lot sale with its gain inferred.
- [x] home page general cleanup. Done 2026-12-15: links row under the tagline; the quote after the intro;
  a short quick example, then "What else it can do" with headings; outputs regenerated; page CSS/JS in site/src/home/,
  with Gabarito served locally.

## Release follow-ups

- [x] Check/update the cli quick reference and commands list
- [x] Monitor/share on HN
- [x] Packaged binaries: Homebrew, Scoop, Winget, Chocolatey, Docker, FreeBSD and Arch will pick up 2.0 on their
  own schedules; their Install page badges are red until then. Nudge maintainers where useful;
  refresh the badges with the binary-badges skill.
- [x] Watch for 2.0 install/upgrade/usage problems.
- [x] get back in stackage
- [x] GitHub issues and discussions saying "coming in 2.0" or "in the previews": close or relabel.
- [x] The release workflow's actions (dawidd6/action-download-artifact, softprops/action-gh-release)
  target the deprecated Node.js 20: update them.
- [x] Regenerate main's manuals (`just manuals`): hledger.m4.md's "hledger 1 and hledger 2" intro changed (48238a904).
- [x] Optional: the manuals' "Since 1.99.x" notes could say "Since 2.0", which means more to hledger 1 users.
- [x] jj: review the conflicted `csv-currency` bookmark in the main repo.
- [x] review/update lots issues
- [x] general scrub of open issues
- [x] CI workflows: make them faster, and make better use of GitHub's caches. Done 2026-12-30 (487045c52..f1fe7eeef).
  Minutes per run, with no caches / with caches:

  | workflow             | before  | now     |
  |----------------------|---------|---------|
  | binaries-linux-x64   | 24      | 20 / 6  |
  | binaries-linux-arm64 | -       | 19 / 6  |
  | binaries-mac-arm64   | 38 / 18 | 30-40 / 11-13 |
  | binaries-mac-x64     | 54 / 19 | 53-68 / 15 |
  | binaries-windows-x64 | 16 / 10 | 24 / 6  |
  | ci                   | 11-14 / 6 | 18 / 3 |
  | oldest-ghc           | 16      | 12 / 2  |

  (ci's "before" runs without caches still had some; its "now" with caches is a rerun of the same commit, the best case.
  binaries-linux-*: with stack, since 2026-12-31; x64's time with no caches is estimated, and arm64's with caches was measured with cabal.
  GitHub's macs vary a lot in speed. Installing ghc there with ghcup, without docs, takes about half as long as with stack.)
  GitHub drops caches after 7 unused days or when they total over 10GB, so a trial `just ghbin` in the week before
  a release keeps release day's builds fast.
- [x] ci also runs twice a week in main, and a new push to a pull request cancels its outdated run (f1fe7eeef)
- [ ] check that both of those work: the first scheduled run is due 2027-01-04, and cancelling needs a pull request
- [ ] maybe enable ci's haddock step for the scheduled runs (it's there, but disabled)
- [x] binaries-linux-x64 workflow: the binaries' `--version` now shows the git hash (487045c52)
- [x] linux arm64 binaries (#2904): a new binaries-linux-arm64 workflow builds and tests static ones (fc461273b),
  and the release workflow, recipes and release notes include them (3a3348a26)
- [x] copy these workflow changes to 2.0-branch (25dd734da); binaries are built with the release branch's own workflow files.
  A trial linux arm64 build of that branch passed.
- [x] build the linux binaries with stack like the others, not cabal, so that they use the tested, pinned dependencies and ghc
- [ ] test building with cabal somewhere, now that no workflow does; eg in ci's scheduled runs
- [ ] repl can miss a file change: one saved while the journal is loading isn't noticed until the next change, because
  journalFinalise records the read time after parsing (journalFileIsNewer compares that with the file's modification time).
  hledger-ui and hledger-web use the same check. Probably also why run.test's test 19 fails occasionally, on linux.
  Maybe remember each file's modification time, and reload when it differs.
- [x] Install page's Raspberry Pi section: recommend Homebrew and apt, drop the old unaudited binaries (2026-12-31)
- [ ] at the next release: check that the release has hledger-linux-arm64.tar.gz, then in site/src:
  - install.md: add linux arm64 to the official binaries, and recommend them in the Raspberry Pi section
  - get-hledger-installed.md: replace the note about ARM linux with an install command, like the x64 one
- [ ] after that, tell adept about the static linux arm64 binaries: they could be copied into an arm version of the
  dastapov/hledger docker image, with nothing to compile (wanted in #2002; #2904's reporter also uses docker on a Pi)
- [ ] maybe native windows arm64 binaries, when GHC provides a build for that platform
  (https://gitlab.haskell.org/ghc/ghc/-/issues/26645) and stack supports it. Copy binaries-windows-x64.yml.
  Until then the x64 binaries work there, emulated.
- [ ] reply to #2904

## Docs

- [x] clean up AI.md
- [x] analyse the three release note renderings' readability. Done 2026-12-27: hledger.org was the hardest to read
  (uneven line spacing, weak headings, loose lists, black text; Hackage's was best). Fixed in site/css/site.css,
  with a slightly narrower Open Sans that is also a smaller download. Full-width text is kept, by choice.
- [ ] release notes rewrite pass
- [ ] move the PTA benchmarks to pta.o, and update
- [ ] link PTA app benchmarks/overviews/comparisons in a central "PTA apps" place
- [ ] update the hledger UI overview
- [ ] review/trim old intro/features/comparison docs
- [ ] consolidate docs from joyful.com
  - Move https://joyful.com/PTA+lot+tracking+tests (and other cross-tool PTA pages) to plaintextaccounting.org,
    presented neutrally (tests, results, dates, tool versions); hledger-specific pages go to hledger.org or doc/.
    Add the local tools comparison from doc/NOTE-lot-tracking-comparison.md.
    Then update the link in site/src/whatsnew.md (Investments).
- [ ] review/update history/timeline docs
- [ ] review/improve credits
- [ ] Update or rewrite hledger by example (site/src/hbe.md and the pages in SUMMARY.md's HLEDGER BY EXAMPLE section)
  for hledger 2. hbe.md still says it "describes hledger 1, but is beginning to be updated for hledger 2".
