# SPEC: balance: and change: queries

Design notes for the `change:` and `balance:` query terms, new in hledger 2.0,
which match report rows by their summed amounts.

User docs: hledger manual, Queries > balance: and change: queries.
Code: Hledger.Query (Change, Balance, querySplitRowTerms, matchesRowAmounts), and the reports
(MultiBalanceReport, BudgetReport, PostingsReport, AccountTransactionsReport, EntriesReport, holdings).
History: designed and implemented 2026-11-08..14 in PR #2847, from a plan which is in git history
(doc/PLAN-balance-change-queries.md). An earlier single `sum:` term was replaced by these two before release,
when the assert directive's design (see SPEC-assert.md, the terms' main user) showed that its meaning wasn't fixed.

`amt:` tests individual posting amounts, before aggregation (SQL's WHERE).
These terms test report rows' summed amounts, after aggregation (SQL's HAVING):

```
hledger bal expenses change:'>100'    # accounts which changed by more than 100
hledger bal assets balance:'<0'       # accounts with a negative balance
hledger reg gifts -M change:'>100'    # months with more than 100 in gifts
hledger areg checking balance:'<0'    # transactions after which checking was overdrawn
hledger print not:change:0            # entries with a tolerated imbalance or unbalanced virtual postings
```

## Grammar

`amt:`'s value grammar: `N`, `<N`, `<=N`, `>N`, `>=N`; a leading `+`/`-`, or N=0, means a signed comparison,
otherwise the magnitude is compared. An optional commodity symbol selects one commodity's part
(`balance:'<0 EUR'`, `change:'>$100'`); otherwise a multi-commodity amount matches if any single-commodity part does.
`amt:` gained the same commodity symbol form at the same time (parseAmountQueryArg is shared).

The terms may be combined with others only by AND (top-level conjuncts, or negated); one nested under `or` is an error,
since it can't be separated from the posting query. Several terms are ANDed, so `change:>100 change:<500` is a range.

## What they test

Query terms must not be command-specific, so each term's meaning is fixed by the kind of item matched,
not by the command or its display options:

| item matched                                | `change:` tests                     | `balance:` tests                                 |
|---------------------------------------------|-------------------------------------|--------------------------------------------------|
| an account row (bal, bs, is, cf, budget...) | its change over the report period   | its balance at the end of the report period      |
| a posting or period row (reg)               | its amount                          | the balance after it (running total)             |
| a transaction row (aregister)               | its change to the account           | the account's balance after it                   |
| an entry (print, descriptions, notes, codes)| its sum at cost, including unbalanced virtual postings | the same (an entry has no balance) |
| a holdings line (account + commodity)       | its change in units, or that change's value or cost | its units, or their value or cost  |
| items with no amount (accounts, tags, ...)  | ignored (matches everything)        | ignored                                          |

## Decisions

- **Balance means the actual balance**: all postings from the start of the journal (within the query's other terms)
  to the end of the item's period, with or without `-H`. So a `balance:` term makes bal fetch the earlier postings,
  and an account it matches is shown even if it had no postings in the period
  (else `bal assets balance:<0` would miss a dormant overdrawn account).
  Without `-H` the displayed amounts are still changes, so the manual says "add -H to see the balances tested".
  In registers, the balance tested is the historical running total, even without `-H`, and the total, not the average, with `--average`.
- **Real signs**, as `amt:` tests: `--invert` and bs/is/cf's sign normalisation don't affect the test,
  so `is revenues change:<-1000` finds large revenues, as `amt:<-1000` would.
  Amounts are tested after `-B`/`-V` conversion (they convert what is summed), before any display sign changes.
- **Balance reports test each account's own amounts**, and drop the non-matching accounts' postings,
  as an account query would, so parent balances, totals, percentages and tree pruning follow with no special code,
  and the test doesn't depend on the display mode. To test inclusive balances, limit the depth (`bal -1 change:>100`).
  Budget reports instead hide rows whose actual (inclusive) amount fails, since dropping postings would lose
  goals set on parent accounts.
- **Registers hide rows after running totals are computed**: hidden rows still count in the running total and balance,
  so the balances shown and tested are true balances. (Unlike `amt:`, which is a posting filter; the manual notes this.)
- **Multi-period balance reports** test each row's total change (`change:`) or end balance (`balance:`).
  Columns are not filtered: one term shouldn't silently pick an axis.
- **Costs are stripped before comparing**, so a commodity's amounts at different `@` costs, kept apart in a MixedAmount,
  are compared as one total.
- **holdings** tests each line (one commodity in one account), which has units and a value: a term with no symbol tests units,
  one with a symbol whichever amount is in that commodity, or with `-B` the cost. The totals and tree headings cover the matched lines;
  Weight stays relative to all the holdings, so screening shows each line's real share.
- Account names beginning with `change:` or `balance:` now need `acct:`, as for other prefixes.
- Internally, the terms are kept in the parsed query (for validation), then moved by querySplitRowTerms to ReportSpec's `_rsRowQuery`,
  which the reports apply after aggregating. The posting and transaction matchers ignore them,
  so commands with no rows ignore them for free (a naive `matchesPosting (Not q)` would make `not:change:0` exclude everything).

## Rejected

- One `sum:` term testing "whatever the report displays" (implemented, never released):
  its meaning depended on `-H`, `--invert` and the command, so a query couldn't say which amount it meant,
  and the assert directive needed extra keywords to pin it down.
- Other names: `total:` (collides with the Total column and totals rows), `having:QUERY` (more syntax, only `amt:`/`cur:` would go inside),
  `net:`, `row:`, a Ledger-style `--display EXPR` (a second grammar).
- `balance:` switching the report to historical mode: `depth:` is a precedent for a query term changing the report,
  but changing the accumulation mode is too much.
- `--percent` computed before filtering: it would make `change:>10` mean ">10%".
- In holdings: a holdings-only `cost:` term; value with no symbol (less like bal); testing each account's units
  (in a multi-commodity account it showed lines of any value, and `balance:'>$1000'` matched nothing).

## Possible later work

- Filtering a multi-period balance report's columns.

