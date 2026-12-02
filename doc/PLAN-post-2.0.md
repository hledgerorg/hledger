# Plan: after hledger 2.0

Follow-ups and ideas collected on 2.0's release day (2026-12-01), to be worked on later.
The release itself is recorded in doc/PLAN-release-2.0.md.

## hledger.org home page: highlight 2.0

The page (site/src/index.md) has the logo and tagline, three screenshots, a rotating quote, and a quick example.
Ideas, roughly from quickest to most involved; 1-3 together are about an hour, 6 best explains why 2.0 matters.

1. [ ] A "hledger 2 is here" banner under the tagline: one line, with links to What's new (relnotes),
   Upgrading, Install, and hledger 2 and AI. Easy to remove in a few months.
2. [ ] "2.0 by the numbers": a small strip of checkable facts (from CREDITS and the changelogs):
   19 years, 17.1k commits, 204 contributors, 12 languages, 6 previews, 2-3x faster.
3. [ ] Refresh the screenshot strip to show what's new: a built-in chart (site/src/images/charts/ has SVGs,
   eg bal-balances.svg), a holdings report, and hledger-web's report pages or dark mode.
4. [ ] The tagline in all twelve languages, cycling like the quote widget. Non-English versions would be
   machine-made, needing a light check as with the catalogs.
5. [ ] A short terminal demo (site/src/demos/ has asciinema casts): `hledger init`, a couple of entries,
   `bal -M --chart`, then a lot sale with its gain inferred.
6. [ ] Make the quick example show lot tracking: after the basic transactions, buy shares, sell some,
   and show the inferred cost basis and capital gain. Keep home-page-example.journal in sync.

## Release follow-ups

- [ ] Packaged binaries: Homebrew, Scoop, Winget, Chocolatey, Docker, FreeBSD and Arch will pick up 2.0 on their
  own schedules; their Install page badges are red until then. Nudge maintainers where useful;
  refresh the badges with the binary-badges skill.
- [ ] GitHub issues and discussions saying "coming in 2.0" or "in the previews": close or relabel.
- [ ] Watch for 2.0 install problems on each platform, especially mac-x64 (its CI build failed on Nov 19, then passed).
- [ ] The release workflow's actions (dawidd6/action-download-artifact, softprops/action-gh-release)
  target the deprecated Node.js 20: update them.
- [ ] Regenerate main's manuals (`just manuals`): hledger.m4.md's "hledger 1 and hledger 2" intro changed (48238a904).
- [ ] Optional: the manuals' "Since 1.99.x" notes could say "Since 2.0", which means more to hledger 1 users.
- [ ] jj: the conflicted `csv-currency` bookmark in the main repo.
