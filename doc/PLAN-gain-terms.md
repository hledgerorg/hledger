# Plan: short-term vs long-term capital gains

## Background

Many tax jurisdictions tax capital gains differently depending on how long
the disposed units were held (eg in the US, more than one year is long
term). hledger knows each lot's acquisition (basis) date and each
disposal's date, but doesn't currently classify gains by holding period.
The holdings report shows each lot's Age (SPEC-holdings.md), and its spec
lists "a long/short-term capital gains indicator" as a possible future
column.

There are two distinct needs:

- **Realised gains, for tax filing.** The term depends on the holding
  period at each disposal, not on a lot's age on the report date. A lot
  that is two years old today may have had a partial sale at six months.
- **Unrealised gains, for planning** (eg "what would be long term if I sold
  now", "when does this lot go long term"). Here the lot's age on the
  report date is the right test.

## Options considered

- **An `age:` query term filtering holdings.** Cheap, and fine for
  unrealised gains, but doesn't answer the realised gains question: RGain
  and XIRR mix disposals made at various ages, so filtering by today's
  age would misreport them, or need a second meaning for disposed units.
  Deferred until realised gains carry their term (step 3 below), when it
  can be defined properly for RGain too.
- **A term indicator built into holdings.** Cheap and useful for planning
  (step 4), but on its own also doesn't classify realised gains.
- **Classifying realised gains where they are computed** (step 3). The most
  useful for tax, and makes every report term-aware.

## Proposed steps

1. **A threshold setting, off by default.** Eg `--long-term=1y`, usable in
   the config file. Many jurisdictions have no such distinction, or a
   different period, so a built-in default would be noise for them.
   Per-commodity overrides could come later.

2. **A calendar rule, not days.** Long term means disposal date > basis
   date + period, adding the period as calendar months/years. (Holdings'
   Age approximates a year as 365 days, which is off by a day around leap
   years, exactly where people time their sales.)

3. **Tag realised gain postings with `term:short` / `term:long`.**
   `journalAddOrCheckGainPostings` (Lots.hs) already sums the gain per
   dispose posting (`postingDisposalGain`), so it can group by term and
   emit one inferred gain posting per term. Every report then works:
   `hledger bal type:G tag:term=long -Y`, `--pivot term`, etc.
   Estimate: 1-2 days.

4. **A Term column in holdings.** On lot rows, and on aggregated rows whose
   lots agree (blank when mixed, like Date and Age); a `term` field in
   csv/json. RGain could later be split by term using step 3's tags.
   Estimate: half a day to a day.

Step 4 is cheaper but serves planning only; step 3 is the tax-filing answer.

## Open questions

- **User-written gain postings** covering lots of both terms can't be
  split. Probably leave them untagged (still checking the total) rather
  than raise an error. Users wanting terms can write one gain posting per
  term with the tag; should hledger then check each term's amount?
- **AVERAGE/AVERAGEALL pools:** check whether disposals from a pool keep
  usable per-lot dates, or whether pools need a different rule (some
  jurisdictions treat pooled holdings differently anyway).
- **Tag vs subaccounts:** `revenues:gain:short` / `:long` would be more
  visible in `is`, but changes account names. A tag seems better as the
  default; users who want accounts can write them.
- **Special holding-period rules** (wash-sale tacking, inherited lots,
  gifts): out of scope; users can adjust the basis date, or write the tag
  themselves.

## Later, if asked for

- **`age:` query** for holdings (subset totals such as long-term UGain;
  `age:'<31d'` etc.), defined for RGain using the term/age at disposal.
- **A per-disposal listing**: acquired, sold, held, proceeds, basis, gain,
  term - the shape of the US Form 8949, and the most directly useful tax
  output, but a new report.

## Status

Deferred until after the 2.0 release (decided 2026-11-30).
