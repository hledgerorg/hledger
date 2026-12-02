# Note: lot tracking in other tools

Research done on 2026-12-02 to support a claim in site/src/whatsnew.md (Investments):
"As far as I know, hledger is currently the only tool that can do this privately, on your own machine",
where "this" is combining cost basis methods and scopes (per account, all accounts) and changing them over time,
eg for the US's 2025 switch from all-accounts to per-account lot tracking for cryptocurrency.

Sources were web searches, project READMEs and issue trackers. None of these tools was run.
Simon's own tests of Ledger, Beancount and hledger are at https://joyful.com/PTA+lot+tracking+tests .
This is intended to move to plaintextaccounting.org with that page (see doc/PLAN-post-2.0.md, Docs).

## The US rule change

- Before 2025, US crypto holders could track lots across all wallets and accounts as one pool ("universal").
  From 2025-01-01, lots must be tracked separately per wallet or account.
- This applies to digital assets only. Stocks and other securities were already tracked per account.
- The requirement is in Treas. Reg. § 1.1012-1(j) (2024 final regulations).
  IRS Rev. Proc. 2024-28 (issued 2024-06-28) is the transition relief: a safe harbour for allocating
  existing basis to each wallet or account as of 2025-01-01. It is the id most people search for.
- doc/SPEC-lots.md's "Eg in the US" example states the rule without limiting it to crypto; it could be narrowed.

## Local tools

| Tool      | Result as of 2026-12-02 |
|-----------|-------------------------|
| Ledger    | Very limited lot tracking (Simon's tests). |
| Beancount | AVERAGE booking is not implemented (v3.2.3 fails with "AVERAGE method is not supported"). Lots are not preserved in transfers between accounts; this needs a plugin (hoostus/beancount-asset-transfer-plugin) or the cost and date repeated by hand on both postings. |
| RP2       | Open source, local, privacy-focused US crypto tax calculator; FIFO, LIFO, HIFO, LOFO. All-accounts only. Its README says "Do not use RP2 for 2025 (and later) USA tax reporting until this issue is fully resolved" (issue #135, open since 2024-10; PRs #138, #155 unmerged). The bitcoinaustria fork has a draft per-wallet mode, but allows one application method per run, so it rejects a universal-to-per-wallet switch. |
| rotki     | Open source, local-first; FIFO, LIFO, HIFO, ACB. All-accounts only: "all accounts are treated as a single virtual depot". Wallet-based cost tracking is issue #2438, open since 2021-02; it depends on an accounting refactor and on #11097 "Track movement between accounts" (open, milestone 1.45.0). Latest release 1.44.3 (2026-11-11). |
| BittyTax  | Open source, local; UK rules only. |
| Clams     | Free, local or self-hosted (one binary, CLI and REST server); its site names no licence or source. "Deliberately Bitcoin-only": on-chain, Lightning and Liquid; altcoins, DeFi, NFTs and other assets are out of scope. FIFO, LIFO or HIFO, "tracked per wallet", "or pooled across wallets", "in line with the IRS rules in effect since 2025". Its site doesn't mention switching between pooled and per-wallet at a date, or the Rev. Proc. 2024-28 allocation. Vendor claims (clams.tech, 2026-12-02), not verified. So: can't do non-Bitcoin gains; a dated switch is undocumented, not ruled out. |
| basis-engine | MIT TypeScript library (profullstack), per-wallet lots; 4 commits, no stars. Does not handle pre-2025 universal records. |

## Commercial online services

Koinly, CoinLedger, CoinTracker, CoinTracking, ZenLedger, TaxBit and others support several cost basis methods
and added support for the 2025 transition (eg CoinLedger documents its per-wallet migration).
They need your full transaction history, so they don't affect a claim about doing it privately.
(From general knowledge and vendor pages; quality not tested.)

## Links

- RP2: https://github.com/eprbell/rp2 , https://github.com/eprbell/rp2/issues/135 , https://github.com/eprbell/rp2/pull/155 , https://github.com/bitcoinaustria/rp2
- rotki: https://github.com/rotki/rotki/issues/2438 , https://github.com/rotki/rotki/issues/11097 , https://rotki.com/features/open-source-crypto-tax
- Beancount: https://beancount.io/docs/glossary , https://beancount.io/docs/faq ,
  https://www.mail-archive.com/beancount@googlegroups.com/msg07038.html , http://www.mail-archive.com/beancount@googlegroups.com/msg07685.html
  (beancount.io is a third-party site; the primary trackers are beancount/beancount issues #213, #940 and PR #591, not checked)
- Clams: https://clams.tech/ , https://clams.tech/blog/best-bitcoin-accounting-software/
- basis-engine: https://github.com/profullstack/basis-engine
- CoinLedger: https://help.coinledger.io/en/articles/10309974-how-will-coinledger-support-new-per-wallet-cost-basis-tracking-rules-irs-rev-proc-2024-28
- The rule: https://rsmus.com/insights/tax-alerts/2024/end-universal-wallet-rev-proc-2024-28-safe-harbor-relief.html

## To recheck before relying on this later

- rotki 1.45.0 and RP2 issue #135: either may ship per-wallet tracking, which would not by itself give a dated switch.
- Clams: whether it can combine all-accounts tracking before a date with per-wallet tracking after it.
  Searched 2026-12-02 with no result: two web searches, and clams.tech's home, features, FAQ, CLI and docs pages
  (the docs are API, auth and CSV mapping references only; docs.clams.tech covers an older product, Remote).
  None documents a cost basis scope setting, a dated switch, or a safe harbour allocation.
  No public source repo or issue tracker found; the community is on Discord (https://discord.gg/eWfHuJZVaB), not searchable.
  Asking there, or trying the app, is the remaining way to find out.
