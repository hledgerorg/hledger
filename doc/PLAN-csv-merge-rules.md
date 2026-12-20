# PLAN: CSV rules - merge by, merge while, each row (#2883)

Working plan for grouping a variable number of CSV records into one transaction,
and generating postings per record. Discussed with zmre (Patrick) on #2883, 2026-12-07 to 12-14.
Status: design agreed on the issue (2026-12-14). Implemented (merge by, merge while, each row) on zmre's csv-merge-rules branch (#2896);
review fixes added 2026-12-19 (unused rows warning, legacy amount rules in each row files, plan updates).

## Goals

- Re-read `hledger print -O csv` output (records grouped by txnidx).
- Convert QuickBooks "Journal" report CSV exports (expected to be a common need).
- Importer output and Xero exports where related records share an id (zmre's use cases).
- Stay understandable for new users: each rule has a one-sentence explanation.

## Chosen design

### Three forms of merge

```rules
merge [N]              # join the next N records (default 1), as now
merge by REFS          # join the following records with the same key as this one
merge while MATCHER    # join the following records while they match
```

`merge by`:
- REFS is one or more space-separated `%field` references or `%{...}` expressions, eg `merge by %txnidx`, `merge by %date %ref`.
  Two records have the same key when each reference has the same value in both.
- Strict: a record whose references are all empty has no key and is not merged.
  (Rejected: "same or blank id merges", too loose - bank CSVs with mostly blank reference numbers would merge wrongly.)
- In an `if` block, the rule applies when the group's first record matches. Following records join when their key
  equals the first record's, whether or not they match the `if` (as `merge N` treats the records it joins).

`merge while`:
- MATCHER is an ordinary `if`-style matcher, tested against each following record on its own.
- Covers header + detail row layouts (QuickBooks), and lets the user constrain continuation rows as tightly as needed,
  eg `merge while %id ^$ && %date .`.
- Does not supersede `merge by`: a matcher can't say "same value as the first record" (its regexp is fixed text).

Common to all:
- As now, rows' fields are referenced as `%field_ROWNUM`, and an empty `accountN` generates no posting.
- Group size is unlimited (a transaction can still have at most 99 numbered postings).
- A group with more rows than the highest `_ROWNUM` referenced (and no `each row` block) warns once per file.
  Only for `merge by` and `merge while`, whose group sizes vary: with `merge N` the rules chose the size,
  and using only row 1 is legitimate (eg to drop a duplicate row).
- `%FIELD_1` means the first row's field, everywhere (useful in `each row`, where `%FIELD` is the current row's).
- The merge rule in effect for a group's first record decides which following records join it.
  The joined records' own merge rules are not consulted (as now, see `applyMergeRules`).
  So the three forms can be mixed freely in one file, eg in different `if` blocks; no mixture is an error.
  With several merge rules in effect for a record, the last wins, as with field assignments.
- `merge %field` (row count from a field) remains an error for now.

### each row (design "6A" on the issue)

One top-level `each row` block per rules file. For each row of a merged group, it generates postings, in the order written.

```rules
# short form: one posting per row
each row
 account    %account
 amount-in  %debit
 amount-out %credit
 comment    %description

# several postings per row
each row
 posting
  account expenses:%category
  amount  %cost
 posting
  account expenses:sales-tax
  amount  %tax
```

- Inside the block, the unnumbered names (`account`, `amount`, `amount-in`, `amount-out`, `currency`, `comment`, `balance`)
  set that posting's fields and nothing else: none of the top-level posting 1/2 special behaviour
  (no negated copy to posting 2, no cost conversion, no discarding).
- The account works as for numbered postings (`getAccount`): an account set to empty generates no posting
  (so header rows and memo rows drop out); no account rule in effect but an amount gives `expenses:unknown`
  (`income:unknown` if negative); neither generates no posting.
- Possible follow-up: warn when a per-row posting has an amount but an empty account. It is dropped silently,
  and if another posting has no amount, that one absorbs the difference and nothing fails.
  (Top-level rules have the same hazard today.)
- Numbered names (`account1` etc) are not allowed inside the block: they would clash with their top-level meaning,
  add a third numbering scheme next to `%field_ROWNUM`, and make posting numbers in messages ambiguous.
- `if` is allowed anywhere inside the block, and can contain whatever could appear in its place
  (postings, or a posting's fields). It tests the current row. Nested, indentation is significant.
  As implemented, an `if` can't contain both posting blocks and posting fields (split it in two),
  or another `if` rule or `ifs` table. `ifs` tables are allowed in the block and in posting blocks.
- In a rules file with an `each row` block, the unnumbered amount names (`amount`, `amount-in`, `amount-out`, `balance`)
  belong to the block, and their legacy top-level meaning (postings 1 and 2) isn't available (decided 2026-12-19):
  a `fields` list naming such a column doesn't assign it, and an explicit top-level rule (or one in an `if`) is an error,
  suggesting the block or a numbered name. So `fields ..., account, amount, ...` with `each row` / `amount %amount`
  just works. Considered: renaming the columns (a trap: `print -O csv`'s own header uses these names), a warning,
  or exempting only `fields` (then `amount` would have two meanings in one file).
- Inside the block, `%field` is the current row's value; `%field_ROWNUM` must also work there, for transaction-level conditions.
- When the block sets no currency, the top-level `currency` rule (and `if` rules setting it) is used, evaluated for the
  current row, so `currency %cur` gives each row its own currency (decided 2026-12-18; it had used row 1).
- A posting block's fields fall back to the block's defaults, and so do `%{...}` references:
  a field's own name gives the default it replaces, and another field's name gives the posting's final value.
- A second `each row` block in a file is an error (pointing to `posting` sub-blocks).
- Postings from top-level numbered rules (`account1`...) come first, then the per-row postings.
- Maximum indentation: each row > if > posting > assignment (3 levels), or 4 with an `if` inside a posting.

Example with alternates (6A):

```rules
each row
 if ! %type Invoice
  posting
   account    %account
   amount-in  %debit
   amount-out %credit
 if %type Invoice
  posting
   account %account
   amount  %net
  posting
   account liabilities:sales-tax
   amount  %tax
```

### QuickBooks example

Layout: an id-only header row, detail rows with a blank id, then a `Total for N` footer row.

```rules
# QuickBooks "Journal" report, exported as CSV
skip 1
fields id, date, type, num, name, description, acctnum, account, debit, credit

date-format %-m/%-d/%y
decimal-mark .
currency $

# drop the "Total for N" footer rows
if %id ^Total
 skip

# an id-only row starts a transaction; the blank-id rows below it join it
if %id ^[0-9]+$
 merge while %id ^$

# transaction fields come from the first detail row (row 2)
date        %date_2
code        %num_2
description %type_2 %name_2
comment     qbid:%id

# one posting per detail row; rows with no account generate none
each row
 account    %account
 amount-in  %debit
 amount-out %credit
 comment    %description
```

```journal
2026-01-01 (2102) Invoice Customer A  ; qbid:10350
    1200 Accounts Receivable      $100,000.00
    4000 Sales                   $-100,000.00  ; Some Company
```

Known gaps: memo rows with no account (eg "Purchase Order #...") are dropped; QuickBooks account names have no
`assets:`/`expenses:` prefix (users add account type declarations or `if` rules on `%acctnum`);
real exports may have title lines and a trailing timestamp line (only a screenshot has been seen so far).

### print -O csv example

```rules
skip 1
fields txnidx, date, d2, status, code, description, comment, account, amount, commodity, debit, credit, pstatus, pcomment
merge by %txnidx

each row
 account  %account
 amount   %amount
 currency %commodity
 comment  %pcomment
```

## Alternatives considered

- `merge by` treating blank ids as continuation (zmre): too loose as a default. Replaced by `merge while`.
- `fill %id` (fill-down) + strict `merge by`: composable, but two rules and a pre-pass ordering concept; confusing.
- Other spellings: `merge until`, `merge by ... or blank`, `merge under`, `merge blank`.
- each row designs, as numbered on the issue:
  1. one posting per block, several blocks interleaved row by row - order not obvious;
  2. `posting` sub-blocks - chosen, as refined in 6A;
  3. one-line posting templates (`posting ACCT  AMT  ; comment`) - journal-like, but awkward for debit/credit columns.
     Could later become shorthand for a sub-block, and/or a top-level "append a posting" rule; not now;
  4. each `account` line starts a new posting - order-sensitive, ambiguous inside `if`;
  5. one block in effect per transaction, a later/conditional block replacing the default (like field assignments) -
     a compatible later extension of 6, if files with several transaction types make 6A's negated conditions painful;
  6. one block per file - chosen. 6A: `if` around postings. 6B: `if` only inside a posting, relying on empty account.
- Numbered names inside each row (zmre's first idea): rejected, see above.
- Indented block directly under `merge` instead of `each row` (zmre, 2026-12-14): rejected - files have several
  `merge` rules, `merge` often sits inside an `if`, it joins grouping with generation, and it is less self-explanatory.
- Dropping the legacy top-level `amount` behaviour (sets postings 1 and 2): not feasible now, it is the mainstream form
  and 2.0 just shipped. Contain it instead: new constructs are uniform, and files with `each row` don't have it at all
  (see above). Possible cheap follow-up: warn when a rules file mixes numbered and unnumbered amount rules.

## Related

- Manual: a sentence on numbered vs unnumbered amount rule precedence was added to "amount field"
  in hledger/hledger.m4.md (2026-12-13; it went in with commit 430a742c0, an unrelated lots fix).
- Code: amount rule handling is `getAmount` in hledger-lib/Hledger/Read/RulesReader.hs; account defaults just below it.

## Next steps

1. Get a real QuickBooks CSV export to test against.
2. ~~Implement in stages~~: done in #2896, with review fixes.
3. Before merging: read the layered field evaluation (`rbelow`, `rcurrentrow`, `hledgerFieldValue`) carefully,
   and check that CSV conversion without `each row` is no slower.
