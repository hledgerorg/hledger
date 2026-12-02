# Plan: after hledger 2.0

Follow-ups and ideas collected on 2.0's release day (2026-12-01), to be worked on later.
The release itself is recorded in doc/PLAN-release-2.0.md.

## hledger.org updates

The home page (site/src/index.md) has the logo and tagline, a "hledger 2 is here" banner, three screenshots,
a rotating quote, and a quick example. Items in rough working order; the lot tracking example best explains why 2.0 matters.

- [x] A "hledger 2 is here" banner under the tagline, linking to What's new (relnotes), Install and Upgrading
  (882f774d7 in site/). Gold-bordered, easy to remove in a few months.
- [x] "2.0 by the numbers", inside the banner: 2-3x faster than hledger 1, 12 languages, 204 contributors,
  17k commits, 20 years of development. They count up on load (not with reduced motion).
- [x] The tagline in all twelve languages (9f413b948 in site/): alternating English with other languages in a random order,
  for a few seconds each, with gentle fades; and not with reduced motion. The translations are machine-made;
  ga and haw especially need checking by a speaker.
- [ ] Refresh the screenshot strip to show what's new: a built-in chart (site/src/images/charts/ has SVGs,
  eg bal-balances.svg), a holdings report, and hledger-web's report pages or dark mode.
- [ ] Upgrade the hledger-web demo (demo.hledger.org) to 2.0.
- [ ] Make the quick example show lot tracking: after the basic transactions, buy shares, sell some,
  and show the inferred cost basis and capital gain. Keep home-page-example.journal in sync.
- [ ] A short terminal demo (site/src/demos/ has asciinema casts): `hledger init`, a couple of entries,
  `bal -M --chart`, then a lot sale with its gain inferred.
- [ ] Investigate mdbook's "search index is very large (10458009 bytes)" warning when building the site:
  every visitor who searches downloads it. Which pages dominate (relnotes, manuals snapshots?),
  and can they be excluded or the index split?

## Release follow-ups

- [ ] Packaged binaries: Homebrew, Scoop, Winget, Chocolatey, Docker, FreeBSD and Arch will pick up 2.0 on their
  own schedules; their Install page badges are red until then. Nudge maintainers where useful;
  refresh the badges with the binary-badges skill.
- [ ] GitHub issues and discussions saying "coming in 2.0" or "in the previews": close or relabel.
- [ ] Watch for 2.0 install/upgrade/usage problems.
- [ ] The release workflow's actions (dawidd6/action-download-artifact, softprops/action-gh-release)
  target the deprecated Node.js 20: update them.
- [ ] Regenerate main's manuals (`just manuals`): hledger.m4.md's "hledger 1 and hledger 2" intro changed (48238a904).
- [ ] Optional: the manuals' "Since 1.99.x" notes could say "Since 2.0", which means more to hledger 1 users.
- [ ] jj: review the conflicted `csv-currency` bookmark in the main repo.

## Docs

- [ ] Update or rewrite hledger by example (site/src/hbe.md and the pages in SUMMARY.md's HLEDGER BY EXAMPLE section)
  for hledger 2. hbe.md still says it "describes hledger 1, but is beginning to be updated for hledger 2".
