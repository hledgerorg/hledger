# Plan: in-kind disposals without a price are disposals at cost

Status: specified 2026-12-13, not yet implemented.

## The problem

When a lot commodity leaves the lot accounts without a price,
to a non-lot account in the same commodity (a transfer fee paid in kind, a gift, spending),
lot calculation gives the disposing posting(s) a cost basis, but leaves the receiving posting bare:

```journal
commodity FOO  ; lots:

2018-01-01 buy
    assets:cash       $-100
    assets:ex1        FOO 0.1 @ $1000

2018-01-29 moved 0.05 FOO
    assets:ex1        FOO -0.050756
    expenses:fees     FOO  0.000756
    assets:ex2        FOO  0.05
```

`print -x` shows the second entry as:

```journal
2018-01-29 moved 0.05 FOO
    assets:ex1        FOO -0.000756 {2018-01-01, $1000}  ; dispose (fee split)
    assets:ex1        FOO -0.05 {2018-01-01, $1000}      ; transfer-from
    expenses:fees     FOO  0.000756
    assets:ex2        FOO  0.05 {2018-01-01, $1000}      ; transfer-to
```

The entry balances in FOO, but not at cost: `-B` converts the dispose fragment to $-0.756
and leaves the fee as FOO 0.000756. hledger has made a balanced entry unbalanced at cost. So:

- `bse -B` shows a Net like `$-0.756, FOO 0.000756`.
- `bse -V` values the leftover FOO at market, which can be far from zero.
- `bse -V --infer-equity` shows a small non-zero Net: the dispose fragment gets an unrealised gain offset
  (it has a basis, and no conversion postings), with nothing to cancel it.

A plain gift (`assets:ex2  FOO -0.01` / `expenses:gifts`) shows the same thing.
The priced form (`expenses:fees  FOO 0.000756 @ $1500`) already works: a priced disposal, with a realised gain.

## The decision

A priceless in-kind disposal is a disposal at cost basis.
SPEC-lots.md already says it "reduces lots but calculates no gain", which amounts to the same thing; now it is made explicit in the data:

- each dispose fragment gets a transacted cost equal to its lot's cost basis (so its gain is zero);
- the receiving posting(s) get a total cost equal to the basis of the lots they received.

So the entry above becomes:

```journal
    assets:ex1        FOO -0.000756 {2018-01-01, $1000} @ $1000
    assets:ex1        FOO -0.05 {2018-01-01, $1000}
    expenses:fees     FOO  0.000756 @@ $0.756
    assets:ex2        FOO  0.05 {2018-01-01, $1000}
```

and balances at cost; `-B`, `-V` and `--infer-equity` reports of it balance; the expense is recorded at what the coins cost.

At cost is often the correct record, not just a lenient default:
inventory expensed as cost of goods sold, gifts and donations (not a sale for the giver in many jurisdictions),
loss or theft, fees inside accounts whose gains don't matter, non-financial things tracked as lots.
A price is really needed only when paying with an appreciated asset in a taxable account (fees in kind, spending).
Net income is the same either way; only its split between gain and expense differs.
Users who need the realised gain write the price (`@`), as now. The docs should say so.

So that those users can review them, postings given an at-cost price are marked with a hidden tag,
and can be listed with an ordinary query (see the specification).

Alternatives rejected:
- Take the price from `P` directives (tax-accurate gain): fragile. The nearest price may be stale, silently;
  changes in price data would change the meaning of far-away entries; and a fallback is still needed when there's no price.
- Make unpriced disposals an error: rejects the valid cases above, and breaks existing journals over fees worth cents.
- An optional check (`hledger check ...`): a correct journal couldn't pass it without redundant prices,
  and it can't be limited to some commodities or accounts. A queryable tag does the job better.
- Put the lot basis on the receiving posting: makes expense accounts hold lots.

## Specification (to add to SPEC-lots.md, in "Auto-splitting lot transfer fees" and where priceless disposals are described)

1. **Scope.** A transaction's *in-kind outflow* of a lot commodity: its priceless dispose postings in that commodity,
   and its postings in non-lot accounts (not asset or liability) receiving that commodity without a cost,
   where the two total quantities are equal.
   This is the existing `isInKindOutflow` condition in `processDisposePosting`, applied to bare disposals too
   (bare ones are currently allowed without checking it).
   A priceless bare disposal with no such counterpart (eg a sale whose cost is inferred from a cash posting) is unaffected.
2. **Dispose fragments.** After lot selection, each fragment gets a unit transacted cost equal to its lot's unit cost basis.
   Its gain is therefore zero, and no gain posting is generated or required.
3. **Receiving postings.** The disposed fragments' quantities are distributed across the receiving postings in posting order,
   splitting fragments at posting boundaries (as transfer groups distribute lots across destinations).
   Each receiving posting gets a total cost (`@@`): the sum of quantity × unit basis of the portions it received.
   This is exact (no division), and the receiving posting is not split.
4. **Cost commodity.** If the lots received by one posting have bases in different commodities, that is an error
   (a posting has one cost). Say so, citing the entry.
5. **Hidden tag.** Each dispose fragment and receiving posting given an at-cost price gets a hidden tag
   (suggested name `_atcost-disposal`; follow the naming of the other hidden tags in Posting.hs,
   and add it to the known hidden tags list in JournalChecks.hs, line ~302, and to the manual's hidden tags list).
   So `hledger print tag:_atcost-disposal`, or `hledger reg tag:_atcost-disposal cur:FOO`, lists them for review.
   `--verbose-tags` shows it, like the others. Re-reading `print -x` output loses the tag
   (the price is then written), which is right: the entry now states its price.
6. **Display.** `print` shows the entry as written; `print -x` and `print --lots` show the inferred costs.
   Re-reading that output gives the same lots and the same (zero) gain: it is the priced-fee form, with price equal to basis.
7. **Short positions.** The mirror case (a priceless covering posting in a liability lot account,
   with a non-lot account giving the commodity) follows the same rule if the existing in-kind condition is extended to it;
   otherwise leave it as it is and note it as a limitation. Decide after reading how shorts reach `processDisposePosting`.
8. **--ignore-lots.** Unaffected: no basis is added, so the entry stays balanced in its own commodity.

## Implementation notes

All in hledger-lib/Hledger/Data/Lots.hs unless noted. Read doc/SPEC-lots.md's pipeline section first (around "journalClassifyLotPostings", line ~1100).

- `processDisposePosting` (line ~2439) produces the fragments; `mkPosting` deliberately sets `acost = Nothing`
  for priceless ones ("keep no cost"). `isInKindOutflow` is computed there.
- `processTransaction` (line ~2061) sees the whole transaction, with fee-split disposes processed first.
  The natural place for the new step is at its end, on the rebuilt posting list:
  a function like `transactionPriceInKindDisposals :: Journal -> Transaction -> Either String Transaction`,
  which finds the in-kind outflows per commodity, sets the fragments' costs, and distributes them to the receivers.
- Check the stage order against the gain stage: `journalAddOrCheckGainPostings` (line ~1482) treats a transaction
  with `disposeHasPrice` as needing a gain posting (`addGain`). With price = basis the gain is zero:
  make sure no zero gain posting is added and no gain posting is demanded. If the gain stage runs after lot calculation,
  it needs a zero-gain guard; verify what it does today for a hand-written disposal with price equal to basis, and match that.
- The balancer: lot calculation runs after balancing. The new costs keep the transaction balanced at cost
  (fragments at -basis, receivers at +basis); confirm nothing re-balances afterwards with a different rule
  (see `postingBalancingAmountWith` in Balancing.hs, and `isSetAsideGainPosting`).
- `poriginal`: keep the receivers' `poriginal` so that plain `print` shows what the user wrote.
  Check how other inferred costs do this (eg cost inference for unpriced sales, "cost inference will resolve", line ~1351).
- `journalCollapseLotDetail` (line ~1658) merges per-lot fragments when `--lots` is off:
  fragments of one disposal consumed from several lots now carry different unit costs. Check that the merged posting
  is still right (a total cost summing the fragments would be exact), and add a test.
- AVERAGE methods: the stored lot cost is the pool cost; use it as the basis, like the fragments do.
- Decimal arithmetic stays exact: quantity × unit basis, summed; no division, no rounding.
- No partial functions or `error`; report problems with `Left`, in the standard error format (doc/CODE.md#conventions).

## Tests

Functional tests, in hledger/test/journal/lots-*.test (find the file with the existing fee-split tests, #2692) and hledger/test/balancesheetequity.test:

1. The fee transfer above: `print -x` shows the inferred costs; `bal -B` totals zero.
2. The same with the fee consuming two lots with different bases: the fee's `@@` is the sum; `print` (collapsed) and `print --lots`.
3. Two receiving postings (a fee and a gift) and two lots: costs distributed in order.
4. A plain gift from a bare disposal (no transfer).
5. Round trip: `print -x` output re-read gives the same `print -x` output and no gain posting.
6. The priced fee form is unchanged (existing tests should cover it; confirm).
7. `bse -B`, `bse -V` and `bse -V --infer-equity` on test 1's journal with a later `P` price: Net 0 in each.
8. `print tag:_atcost-disposal` lists test 3's fee and gift entry, and not a priced disposal.
9. Lots with bases in different commodities received by one posting: the error (and an example in hledger/test/errors/ if it's a new message kind).

Expect some existing `print -x` / `--lots` expectations for unpriced-fee transfers to change; review each, don't regenerate blindly.

## Docs

- doc/SPEC-lots.md: the specification above, replacing "the dispose portion is priceless - lots are still reduced, but no gain is calculated".
- hledger/hledger.m4.md: where transfer fees and priceless disposals of lots are described,
  say that an unpriced disposal (fee, gift, inventory used) is recorded at cost with no gain,
  that writing its price (`@`) records the realised gain, and how to list such disposals with the tag query.
- site/src/investments.md (separate repo): check whether it describes unpriced fees.
- Commit the spec and manual changes with the code. `fix: lots: ...`, since at-cost reports of such entries were unbalanced.

## Also worth checking afterwards

- The user-visible symptom that led here: a journal with unpriced in-kind transfer fees should then show `bse -Y -B` and `bse -Y -V` Net near zero each year (only the accumulated rounding described in the manual's "Accumulated imbalances").
