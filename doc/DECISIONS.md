# Decisions

A partial list of notable development decisions / design choices..

## 2022

### Replace "transaction price" terminology with "cost"

"Transaction price" never quite stuck. "Cost" is simpler, shorter, more intuitive, consistent with `--cost` and "cost reporting", and more distinct from "market price".

There is an (acceptable) ambiguity: "cost" could mean the `@ UNITCOST` price attached to the amount, or the total cost when the amount is converted (`QUANTITY * UNITCOST`).

Status: as of 2023Q1 this has been done in the manuals and is slowly ongoing in the code.

## 2023

### Plugin types

We will document and support where feasible several distinct kinds of plugin, written in haskell or other languages,
such as reader, processor, writer, formatter, command. See <https://hledger.org/scripting.html#plugin-types>.

## 2025

I think the keyword-first style for directives is right for us (`open 2025-01-01 ...`, not `2025-01-01 open ...`).
It avoids polluting/breaking transaction descriptions, it's similar to P, 
it keeps directives and transactions visually distinct,
and consistently beginning with letters and numbers respectively.

Yes we should support declaring aliases with alias: tags on account directives.

## 2026

### Release hledger 2.0 this year, with two main themes: lots and AI-assisted development

hledger 2 will explore ethical AI-assisted development, 
and will leverage that to ship automated lots and gains tracking.
There will be a substantial period for preview releases, discussion and testing before the 2.0 release.

### Shift "cost" terminology to "transacted cost" or "transacted price"

To distinguish transacted costs (@) from cost basis ({}).

### Compute realised gain from the disposal postings only

The generated gain posting is sized from `Σ aquantity × (B − T)`
over non-acquire postings with both basis and transacted cost — not from
the entry's full cost-basis residual. This isolates real capital gain
from acquire-side bookkeeping mistakes (eg a typo'd `{B}` or a fee being
double-counted into basis).

### Disposals balance at cost basis (historical cost accounting)

2026-09, #2731. Disposal entries get a single realised gain posting, and are
understood to balance at cost basis: the disposed units count as `q × B`,
the gain posting supplies `q × (T − B)`, and the proceeds are `q × T`.
Previously an `equity:unrealised-gain` counter posting was also generated so
that disposals balanced at transacted cost; but with no revaluation postings
ever crediting that account, it accumulated a phantom balance equal to minus
the cumulative realised gains, so `bse` failed to balance even after
everything was sold. The alternative, mark-to-market accounting (keeping the
counter posting and generating revaluation postings as prices change), is
legitimate but more complex, and historical cost is what hledger 1 users
already do. Implementation: the balancer sets aside postings tagged
`_ptype:gain` (equivalent to basis balancing, since `q×B + q×(T−B) = q×T`,
and checkable before lot matching); the gain amount is verified after lot
matching. `-B`/`--value=cost` converts lot postings at cost basis too, so
cost reports agree with balancing (`bse -B` balances; a sold-out lot account
shows 0); `--value=transacted` gives the transacted-cost view (proceeds).
Revaluation postings could be added later as an optional layer.
(This reinstates the approach of 76696caec/24412e6e9 (2026-02), which
80b320acc (2026-04) had replaced with the counter posting to avoid a
balancing exception; the exception is now explained as basis balancing,
keyed on a tag set before balancing, and amountless gain postings are
allowed again. Plain `print` shows lot postings with their inferred basis
annotations so its output re-reads standalone under the default method.)
With `--infer-equity`, a disposal's conversion postings likewise record the
units at cost basis rather than at the sale price (#2751), so the entry and
the balance sheet sum to zero; there the disposal's cost is ignored and the
gain posting is counted, and the balancer accepts a conversion amount
matching the cost basis. (The alternative, transacted-cost conversion
postings, left the accounting equation off by the gain.)

### Basis = transacted cost in acquisitions, always

2026-09. An acquire posting writing both `{B}` and `@ T` with `B ≠ T` is an
error (previously accepted by default, with an opt-in `check basis`, for
compatibility with hledger 1 files, where `{}` was ignored and such entries
balanced at `T`). We could find no valid use: the entry balanced at `T`
while gains and cost reports used `B`, so the difference was unaccounted for
(`bse -B` is off by it, and it is neither gain nor income); and every real-world
case of a basis differing from what was paid (gifts, inheritance, RSUs...)
is better written with `B = T` on the asset and the difference funded by a
separate posting, which records where it came from. Ledger and Beancount
balance such an entry at `{}` and treat `@` as an informational market
price; hledger instead keeps one meaning for `@` (the transacted cost) and
puts market prices in `P` directives, so it rejects the entry rather than
adopting a second meaning. Making it an error also catches typos in either
annotation, which would otherwise silently miscalculate gains. The
comparison is at the precision of the written basis, and the exact
transacted cost is then used, so print output with a rounded basis re-reads
losslessly (see SPEC-lots "Acquire basis check"). Old files still load with
`--ignore-lots`.

### Lots are calculated in parse order

2026-11 (#2866). Lot calculation walks entries in date order, and same-date
entries in parse order, like balance assertions, and never reorders them to
make lots available. #2866 proposed retrying a failed transfer after a
uniquely determined same-day funder, for transfers recorded in two entries
through a clearing account (eg from two wallets' statements, imported into
files whose include order doesn't follow events). We declined it: whether
the retry applies depends on unrelated same-day entries (a new import could
make a passing journal fail with no explanation), it doesn't help when the
clearing account holds a residue, and reports would show an order different
from the one lots were calculated in. Lot movements need to be modelled
precisely, so journals, including generated ones, must be written in a valid
order. Instead the "no lots available" error names the later same-date entry
which would have supplied the lots, and the manual recommends recording such
a transfer as one entry. Timestamps would not solve this in general: both
sides of an on-chain transfer usually carry the same timestamp.

### Short positions are lots in liability accounts

2026-09 (#2756). A short position is tracked as lots in a Liability-typed
account, where the lot flow is reversed: a negative posting opens a short
lot (basis = the short-sale price) and a positive one covers it, with gain =
basis minus buying price. We chose this over detecting shorts by state in
asset accounts (a sale exceeding the holdings opens a short) because it is
stateless, like the rest of classification, which runs before lot matching
and before the acquire basis check; it keeps the "no lots available" error
for sales from an empty account, which is usually a mistake (the error now
hints at liability accounts); and it matches balance sheet semantics, a
short being something owed, so `bs -B`, `bs -V` and `--gain` need no
special cases. An explicit short tag was rejected as more syntax to learn
and forget. HIFO on short lots stays literal (highest short-sale price
first, realising the largest gain first, as Beancount does) rather than
silently inverting for one account type; SPECID, or a future LOFO method,
serves tax-minimising short sellers. Transferring short lots between
accounts is deferred: liability postings take no part in transfer
detection for now, which kept the change small. Lotful postings in
liability accounts, previously ignored (bare) or misread as disposals (with
`{}`), are now lot-tracked; `lots: NONE` opts an account out.

### Amount keys are commodity plus transacted cost only

`MixedAmountKey`, which decides which amounts combine in `MixedAmount` arithmetic and aggregated reports,
was simplified to commodity plus transacted cost.
Cost basis was removed from it, since in `--lots` mode lot identity is carried by lot subaccounts,
and no report aggregates by cost basis.
Transacted cost stays, because balance assignments and balance inference rely on keeping
same-commodity, different-cost amounts separate.
(Background: doc/NOTE-amount-keys.md in git history, removed 2026-09.)

### Error positions show file and line only

2026-09. Error messages from checks and lot processing give their position
as FILE:LINE, without a column range, even though the excerpt helpers in
Hledger.Data.Errors compute one. Those columns are positions in the
re-rendered excerpt line (eg a posting re-indented to four spaces), not in
the source file, and hledger doesn't keep per-posting source columns, so
reporting them would make editor integrations like flycheck-hledger
highlight the wrong text. Two ways to get true columns were considered:
storing each posting's account position at parse time (changes the Posting
type and JSON output), or searching the source line kept in the journal at
error time (needs the journal in the error helpers, and text search can
mis-match). Parse errors already report true columns.

### hledger-web is read only by default on a public address

When listening on a non-local address, hledger-web now defaults to read-only;
allowing writes requires saying so explicitly.
The safe default matters more than the convenience of the permissive one.

### Journal-adjacent data directories

CSV `source` and `archive` rules, and `import`, now work relative to the journal's data directory
rather than the rules file's directory, establishing a convention of journal-adjacent
`data/`, `data/archive/`, `rules/` and `prices/` directories.
Rationale: a journal plus its inputs, rules and fetched data should be one relocatable unit.

### Config files can no longer specify which command to run

Config files can no longer provide the first argument to specify which command to run -
that was confusing and made the CLI's argument parsing hard to reason about.
For similar reasons, `--conf`/`--no-conf` written inside a config file are also ignored.

### Consolidate documentation under the `help` command

`help` becomes the single entry point for hledger's docs:
it shows an overview by default,
the `commands` command is replaced by `help commands`,
--help is available via `help usage`,
it can open key website pages, etc.

### Detach from the tldr-pages project

Letting the tldr-pages project control part of our docs, and keeping in sync,
limited our content quite a lot (commands only, specific formatting rules)
and added lots of overhead. We'll leave the existing hledger docs in the tldr-pages repo,
for others to maintain. It's not essential that they be there, as having docs built in
to the program itself is more useful and efficient. But we'll keep using the format
for inspiration.
`--tldr` is renamed `--examples` and `help examples`.
Our local copy of the tldr pages, in `doc/tldr/`, will be moved under `examples/`,
which will become more integrated with `help examples`.

### Drop the `demo` command

The demos were too few, too costly to create and update,
and won't provide enough benefit over docs and examples.

### Syntax and parsing relaxations

### A single tab is not accepted as the "two space delimiter"

This was added in 1.99.4 for Ledger compatibility, then reverted in 2026-09,
because it added a source of incompatibility between hledger 1 and hledger 2.

### Apostrophe and underscore are accepted as digit group marks.

For Switzerland and for programmers.

### Inferred amounts no longer affect a commodity's display precision.

Amounts inferred to balance an entry no longer influence global display precisions,
or the entry's local balancing precision. Only explicitly-written amounts
(and those inferred from balance assignments) do.
This changes behaviour for the better, avoiding unexpected/unwanted increases in display precision.

### Autodetect the base currency

hledger guesses a journal's base currency, eg for fetching prices, and shows it in `stats`.

### Keep Open Collective, but steer small donations elsewhere

([#2660](https://github.com/hledgerorg/hledger/issues/2660))
Open Source Collective, our fiscal host, charges 10% on every donation, holds the funds
(they are legally owned by OSC, not by the project or by Simon), pays no interest,
and can add friction to routine reimbursements.
Now,

- Small donors are steered towards Github Sponsors / Liberapay / Paypal, avoiding the 10% fee.
- OC/OSC is kept for larger donors,
  where the 10% and the friction are the price of receiving funds via a 501(c)(6) nonprofit
  with corporate-friendly procedures and oversight.
- Docs and bookkeeping now make clear that funds in the hledger open collective are owned and disbursed by OSC.
- The balance held with OSC will be reduced and kept low (eg 1-2k), limiting investment losses
  and exposure to host wind-down, policy changes or disputes.

### Policies for AI usage

These are tracked in AI.md. Eg,

- Significant AI usage must be disclosed
- AI assistance is not allowed in PRs from first-time contributors.
- AI assistance using OpenAI tools is not allowed.
- Significant AI usage must be tracked, approximately, one way or another.
  Eg logged in commit messages, or when that's not appropriate, logged in `doc/ai/ai.journal`.

### RULES.md

Repo policies in general, including AI policies, are gathered in doc/RULES.md.

### Discontinue the regression bounties

They are now a magnet for AI slop.

### Formalise core developers

Core developers will be nominated and documented, and the higher levels of repo access will be restricted to them.

### Pay for review work

PR review work, especially now with AI, is costly and unrewarding. 
We will start paying a small reviewer stipend ($50/hr initially, via opencollective) to any core developer who does it.
Core developers can also nominate other contributors on a PR for the reviewer stipend.

### Move the repos to a Github organisation

To get more fine-grained access control, supporting more governance and funding structure in the project.
And for more future-proofing.
It seems likely we'll use `hledgerorg`, because the `hledger` username is taken and unreachable.

### Unpriced lot disposals are disposals at cost

When lots leave without a price - a transfer fee paid in kind, a gift, inventory used up -
hledger records them as disposed at their cost basis: no gain, and the receiving posting gets that cost,
so the entry balances at cost. Such postings get a hidden tag (`_atcost-disposal`), so they can be listed and reviewed with a query.
To record a realised gain, write the price (`@`).
At cost is often the correct record (inventory, gifts, losses); taking a price from market price data was rejected as fragile
(stale prices, and price changes would alter far-away entries); an error, or an optional check, would reject valid entries.
See SPEC-lots.md, "Disposals without a price (in kind)", and doc/PLAN-lots-inkind-disposals.md for the plan and the alternatives considered.

### hledger 1 won't be extended to read hledger 2 journals

2026-12. We considered making hledger 1.52.x tolerate more of hledger 2's journal syntax,
eg by ignoring the `skip` lines under assert rules, or accepting the Imbalance (`M`) account type.
(1.52.1 did a little of this, accepting the `G` and `U` account types.)
We decided against it:

- Once you start using hledger 2's features, it's increasingly unlikely that hledger 1 can read the journal anyway:
  it rejects amount expressions, dated or labelled lots, and included CSV files, for example.
  Tolerating a few more things would only postpone the problem.
- Reading without an error isn't the same as reading correctly. hledger 1 already ignores
  account and commodity aliases declared with `alias:` tags, so its reports can silently differ.
- hledger 1 is meant to stay stable. It gets mostly urgent and security fixes,
  and AI-assisted changes only for the latter (see [AI](AI.md)).

Instead: hledger 2 reads hledger 1 journals, mostly unchanged. If you need both versions,
keep the main journal readable by hledger 1, and put hledger 2-only things in a separate top-level file which includes it.
See [Staying compatible with hledger 1](upgrading.md#staying-compatible-with-hledger-1).

## 2027

### In an account, a commodity's postings are all lot-tracked, or none are

2027-01. A new user bought with `{}` and spent without it; hledger accepted this, and the account's lots
silently disagreed with its balance (lots shown which were already sold, gains missing).
Now mixing lot-tracked and untracked postings of one commodity in one account is an error, in the default `lots` check,
for accounts of any type. No use case was found which needs such a mixture; separate accounts or subaccounts serve.
Related rules adopted with it, each replacing silent wrong results with an error:
`close` requires `--lots` when a balance it moves has lots;
and an amountless posting can't receive lots along with other commodities.
Alternatives rejected: inferring `{}` on the unannotated postings (annotating one posting would change the meaning of others far away);
comparing lot totals with account balances over time (order-dependent, and harder to explain than a rule about notation);
a separate strict-mode check (the users who need it don't run strict checks).
See SPEC-lots.md, "Mixed lot postings".

### Lots are held only in asset and liability accounts

2027-01. Lots live in asset and liability accounts (and accounts of unknown type, when annotated there).
Revenue, expense and equity accounts hold nothing which could be sold or transferred later, so lot annotations
and lot subaccount names there are an error; and so are they in accounts tagged `lots: NONE`,
where until now an explicit annotation overrode the tag (surprising, and with no good use case).
When lots move to or from an account which doesn't hold them, without a price, the movement is recorded at the lots' cost basis.
This already applied to revenue and expense accounts (see "Unpriced lot disposals are disposals at cost", above);
now it applies to equity too, so closing and opening balances entries balance at cost, and a file starting
with just an opening balances entry has balanced cost reports.
Tracking (negative) lots in equity was considered and rejected: it needs lot balances below zero outside liability accounts,
and says something untrue (equity doesn't hold shares).
See SPEC-lots.md, "Lotful commodities" and "Equity transfers at cost".
