# SPEC: assert rules

Design notes for the `assert` directive, new in hledger 2.0,
which declares rules written as queries, checked whenever the journal is read.

User docs: hledger manual, `assert` directive; check command.
Code: Hledger.Data.JournalChecks.Assert, Hledger.Read.JournalReader (the directive parser).
History: designed and implemented 2026-11-08..10 in PR #2848, from a plan which is in git history
(doc/PLAN-assert-directive.md). Rules test balances and changes with the `balance:` and `change:` query terms
(see SPEC-balance-change-queries.md); designing assert rules is what led to those replacing the earlier `sum:` term.

Standing rules about the books, kept in the journal and checked like balance assertions:

```journal
assert none daily  type:A balance:<0                        ; no asset account is ever negative (in any commodity)
assert none monthly  liabilities:card balance:<-$5000       ; the card never owes more than $5000 at a month end
assert none  expenses:petty amt:>+500                       ; no single petty cash expense is larger than 500
assert none  assets:oldbank date:2025-                      ; nothing posted to a closed account
assert some monthly  income:salary                          ; there's a salary every month
assert some  assets:checking date:thismonth                 ; this month's bank import has been done
assert some  assets:savings balance:>=+10000                ; savings hold at least 10000 now
```

This replaces the hledger-check-fancyassertions script (#1738, #2719), with: rules kept with the data, under version control;
hledger's query language instead of a bespoke one; hledger's error format; and no script to install.

## Grammar

```
assert (none|some)[ PERIODEXPR][  QUERY]
  skip PERIOD    ; optional reason
```

One space after the quantifier begins a period expression; two or more begin the query. The query is optional.
Indented `skip` lines may follow a rule whose period expression has a report interval.

## Semantics

- Each checkpoint is the report `hledger bal -E -b START -e END QUERY` (or `hledger bal -E QUERY` with no period expression),
  over the rule's file tree. Its rows are the accounts with matching postings in the period, plus with `balance:` terms the
  accounts with earlier ones; a row matches if its change and balance pass the query's change:/balance: terms
  (always, if there are none). `none` fails if any row matches; `some` fails if none does.
- The periods are the period expression's, as bal calculates them (`date:` terms intersect with them, as bal's report period;
  open ends come from the journal span). A period expression with no interval is a single period.
  Without one, the rule is checked once: `balance:` then tests the final balances.
- Part of the assertions check: `-I` disables rules, `-s` or `check assertions` re-enables them.
  Checked at the end of journal finalisation, after lots and balance assertions. Scope: the file tree.
- Costs and valuation are ignored, as in balance assertions. Relative dates are relative to today.
- Forecast transactions are included only with `--forecast`. hledger-ui always generates them (so F can show them),
  marked display-only unless `--forecast` was used, and they are then left out of the check.
- `hledger check 'RULE'...` checks rules given as arguments, parsed by the same parser.
  These check all the files read, combined, and run even with `-I` (an explicit request), after any named checks.
- `skip PERIOD` skips checks, not data: postings in a skipped period still count in later balances (unlike `not:date:`,
  which makes a hole in every later balance). A check is skipped when a skipped date is among the dates it examines:
  the period's last day for a rule with `balance:` and no `change:` terms (the balance is tested at the period end),
  any day of the period for other rules.

## Errors

A failure shows the rule (and its skip lines), every period in which it failed (up to 5, then a count),
up to 10 matching items from all of those periods, labelled with their period, and a report command which shows them.
The items, and the noun used, follow the query's terms: "postings" (neither term; with a reg command,
since summed rows would hide which posting broke eg `assert none  charity amt:>90`), "changes", "balances",
or "accounts" with both amounts. The command has `-I`, so the failing rule doesn't stop it. When several periods failed,
it uses the rule's period expression and leaves out the change:/balance: terms,
since a multi-period bal tests those against each row's total, not each period.
Checking stops at the first failing rule.

## Decisions

- The directive reuses Ledger's name, which hledger used to parse and ignore; Ledger-style `assert EXPR` is now an error.
  Ledger's `check` directive stays ignored.
- The quantifier is mandatory, with one spelling per concept: no optional keywords or implicit quantifier.
- The spacing rule (one space for the period, two for the query) replaced an earlier "first double space anywhere" rule,
  under which adding or removing a period expression could change how the rest of the line was read,
  and a heuristic had to catch queries beginning with period words. Now spacing alone decides,
  a missing double space is always a syntax error, and it matches periodic transactions.
- No interval is required for `balance:` rules: with no period expression they test the final balances,
  exactly what `hledger bal QUERY` shows, which allows present-state rules like the savings example.
  The trap (writing `assert none  type:A balance:<0` when `daily` was meant) is addressed in the manual, next to the first example.
- The finest grain is daily. There is no "after every transaction" mode (the script's default): same-day transactions
  have no meaningful order beyond file order.
- `skip` is a separate indented line (like `alias` under `account`), because exceptions accumulate, each needs a reason,
  and they can then be full period expressions with spaces. Named `skip` (first implemented as `except`),
  because it says what happens to the checks; `except`/`exclude`/`ignore` suggest data is excluded, `suspend`/`pause` one stretch.
  It is the first assert subdirective; others might follow, eg a note to show on failure.
- Rules as `check` arguments rather than a general `--assert` option: it fits check's model (arguments are checks to run),
  keeps check free of command-specific flags, and avoids a config-file `--assert` affecting every command.
  What was given up: live checking of such rules in hledger-ui/web.
- Implemented by direct accumulation over the date-sorted postings, rather than by running the balance report from
  journal finalisation (which would add a Read -> Reports dependency). Fidelity to `bal -E` is the contract, tested in
  hledger/test/journal/directive-assert.test. To stay fast: a matching-amount count per running balance, so a posting
  re-tests only its own commodities (`assertCountingEnabled`), and each rule's account terms evaluated once per
  distinct account rather than per posting (Hledger.Query.postingQueryForAccount, `assertAccountQueriesEnabled`).

## Rejected

- A bespoke expression language like the script's (`ACCT  >= AMT`, `*ACCT`, `&&`, `||`, `==>`), or balance assertion
  operators with a `*` suffix: a near-duplicate of balance assertions, with its own quirks, when the query language
  already exists. What is lost: comparing two same-signed accounts (opposite-signed pairs work by folding them into one
  row with `depth:0`), and conditions spanning several accounts (implication examples mostly reduce to `none` with two terms).
  The script's account-vs-account comparison was also ill-defined for multi-commodity balances.
- A positive "every row passes" form (`assert type:A balance:>=0`): a special case of `none` with the test negated,
  and a second kind of rule to explain. `none ... balance:<0` is also stricter for multi-commodity rows.
- An `all`/`only` quantifier: it needs a scope/predicate split which one query can't express; write `none ... not:X`.
- Implicit timing for balance rules with no period expression, tried in two drafts: "one check on the final balances"
  passes silently over a past dip, and "daily checkpoints, none = never, some = ever" makes
  `assert some  assets:savings balance:>=+10000` pass forever once 10000 was ever reached. (The final design checks the
  final balances, but says so, and offers `daily` explicitly.)
- The script's flags: `-C`/`-P`/`-U`/`-R` (use `status:`, `real:`), `--sunday` (use `every 7 days from SOMESUNDAY`), `-b`/`-e`.
- For skip: skipping any period which overlaps a skipped date, whatever the query (it would skip a month-end balance
  check for a mid-month date); making `balance:` ignore date terms; exceptions on the rule's own line;
  a query on a skip line, to skip only some accounts (too complicated; `not:acct:` in the rule leaves an account out always).
- A literal report command line in the directive (`assert empty  bal -E -H -D ...`): parsing option syntax inside
  a directive is a lot of machinery, and the semantics wouldn't match the report anyway.

## Possible later work

- Valuation (`-V`) or cost (`-B`) in rules.
- A warn-only variant (Ledger's `check` directive).
- A shorter way to test an account's inclusive balance than `^assets:checking depth:2`.
- More subdirectives, eg a note to show when the rule fails.
