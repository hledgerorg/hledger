# Plan: uid-based deduplication for import

Status: implemented on the import-dedup branch (2026-12-09), steps 1-4 done.

## Background

`import` (and `print --new`) detect new records by date: `.latest.FILE`
holds the latest date previously imported, repeated once per record on
that date, and records before it (and the first N on it) are skipped.
This relies on the conditions listed in Import.md > Overlap detection,
notably 4: "the newest items have the newest dates".

Some banks violate 4: an item shows up in the CSV days late, with a date
older than items already downloaded (eg a dec 12th purchase appearing on
dec 19th, after dec 17th and dec 18th items were imported). It is
then skipped silently, and importing more often makes this more likely.

Some CSVs carry a unique (or mostly unique) id per record, which allows
more thorough deduplication. Today users can do that with a `source` 
filter script, id tags in the journal, and deleting `.latest` before each
import (tested and working, but clumsy).

## Design

- **Naming:** the new method is called **deduplication**. 
  The existing date-based method keeps the
  more limited name **overlap detection**: it only finds where a new
  download overlaps the previous one.
- **A `dedup` CSV rule** selects how import avoids re-importing
  records. It is a top-level rule, with four forms:

      dedup date          # overlap detection, as now (the default)
      dedup uid TEMPLATE  # deduplication, keyed by this field template
      dedup record        # deduplication, keyed by the whole raw record
      dedup none          # import every record, keep no state

  `dedup uid` names the record's unique key: eg `dedup uid %id`, or
  `dedup uid %date %id` if the bank reuses ids over time. It need not
  be a real id: a template of the fields that are stable between
  downloads (eg `%date %amount %description`) is more robust than
  `dedup record`, which misfires if any field changes (a recalculated
  running balance, a pending/posted status, an expanded description).
  `dedup none` is for users who select the new records themselves, eg
  in a `source` command: no state file is read or written, and
  `--catchup` does nothing (and says so).
  ("dedup" is used loosely in the rule name, for all of these.)
- **With `dedup uid` or `dedup record`, the key alone decides whether a
  record is new.**
  The date never overrides it (that would lose late items).
- **One state file per source, whose name follows the method:**
  `.latest.FILE` for overlap detection, exactly as now (a few bare
  `DATE` lines, for the records on the latest date); `.seen.FILE` for
  deduplication, with one line per seen record: `DATE KEY` (the date, a
  space, and the rest of the line is the key). Each name has one format
  and one meaning, and users never rename anything. The lifecycle is
  unchanged: written only after a successful import, not on
  `--dry-run`, filled by `--catchup`. Each import with deduplication
  records all records in the data, including skipped ones.
  `.seen` lines include the date so that a source can be switched back
  to `dedup date` if needed (see below), and to help
  troubleshooting/repair.

  Pros: one state file per source, with a name that says what it holds;
  the `.latest` format never changes, so older hledger versions never
  meet a keyed file, and users who don't use the `dedup` rule see no
  change;
  repairing by hand is still editing or deleting one file.
  Cons: the `.seen` file grows with every record; and see the old
  versions limitation below.
- **Keys are counted.** A key seen N times is listed N times (as
  `.latest` does with dates); a record is new if it is a later occurrence
  of its key in the data than the number seen. Duplicate records are
  fairly common (eg a retried card transaction), and this handles them,
  whether they arrive together or in successive downloads.
- **A record whose key is empty** (with `dedup uid`, a template whose
  fields are all empty for that record)
  falls back to the whole raw record as its key, as with `dedup record`.
  With counting, duplicate records are not a problem for this;
  its weakness is a bank changing a record's text between downloads,
  which causes a second import.
  A whole-record key is stored in `.seen` as a hash (`DATE #HASH`), not
  as text, so that `.seen` does not become a hidden, ever-growing copy
  of the bank data (`.latest` files hold only dates, and users would
  not expect otherwise). `dedup uid` keys are stored as text.
- **Switching between overlap detection (`dedup date`) and
  deduplication (`dedup uid` or `dedup record`) is automatic, in both
  directions:**
  - On the first import after switching to deduplication, there is a
    `.latest.FILE` but no `.seen.FILE`: the date filter is applied one
    last time, all records in the data are recorded in `.seen.FILE`,
    and `.latest.FILE` is deleted.
  - On the first import after switching back to `dedup date`, there is
    a `.seen.FILE`: its latest date and the number of records on it are
    used for overlap detection, `.latest.FILE` is written, and
    `.seen.FILE` is deleted.
- **Other switches are not automatic.** Changing the key (a different
  `dedup uid` template, or between `uid` and `record`) makes the keys
  in `.seen` stale, so all records in the data look new. And
  `dedup none` leaves any state file untouched, so it is out of date
  when switching back. In both cases the user should run `--catchup`
  after the change (a dry run shows the problem first).

## Alternatives rejected

- **A separate `uid` rule** (a field assignment, usable in `if`
  blocks), alone or with a method rule such as
  `dedup latest|seen|none`: with both rules there are two ways to turn
  deduplication on, and combinations to reject; alone, there is no way
  to say "none", and whole-record keys needed an odd "`uid` with no
  value". Setting the key per kind of record in `if` blocks is lost,
  but a template can name fields that are empty in the other kinds
  (eg `%id %checknum`).
- **Naming the methods after the state files** (`latest`, `seen`):
  these mean little until you know the file names; `date`, `uid`,
  `record`, `none` say what decides that a record is new.
- **Whole-record keys only, with no templates:** simpler, but too
  fragile; see `dedup uid` above.
- **Keeping seen keys in the journal, as tags.** Noisy; and deleting or
  merging imported entries (eg the two sides of a transfer) loses the
  key, so the record is re-imported on every run while it remains in the
  CSV. Also needs scoping of keys per source; a state file per source
  gives that for free.
- **Requiring both the date and key checks to pass**, or either: the
  first loses late items again, the second re-imports duplicates.
- **A date cutoff for transitions, and a date window for lookups:**
  unnecessary with a state file.
- **A "probable duplicate" warning** (new key, but date and amount match
  an existing entry; would catch banks changing an item's id, eg pending
  to posted): scope creep, could be added later.
- **Reimplementing overlap detection as "key = date, all dates counted"**, for
  one mechanism and partial late item handling by default. It would
  change everyone's default behaviour and make it more fragile: an older
  item re-dated by the bank (harmless today, being before the latest
  date) would be imported twice; a late item inserted above others of
  its date would import the wrong record; and mixing hledger versions
  would misbehave. Overlap detection stays as it is,
  and deduplication is opt-in.
- **A `.seen.FILE` for keys in addition to `.latest.FILE`**, both kept
  up to date: two state files per source would be clutter, and harder
  to understand, with one deciding what is new and the other not.
- **Letting either file name hold either format** (read `.seen` if
  present, else `.latest`; users may rename `.latest` to `.seen` by
  hand): more flexible, but confusing; a name should imply one format
  and one method.
- **Keys in `.latest.FILE`** (`DATE KEY` lines there): one file with no
  renaming, but the name fits poorly, and it changes the `.latest`
  format, which older versions reject ("invalid date"; comments or
  other extra text are not allowed in it).
- **Pruning the state file automatically:** it would need a horizon
  setting and a guess at each bank's download window, and the file
  grows by only a few tens of bytes per record. Users may prune by hand
  (see the limitations below).
- **A floor date** (always skip records older than the oldest `.seen`
  line, or than an explicit `before DATE` line), to make pruning and
  long downloads safe: it brings back a date rule, and does not help
  with gaps in the middle. Could be added later if needed.

## Known limitations, to document

- It is hidden state, as now. If it is lost, or out of step with
  a restored journal, repair with `--catchup` or by editing it.
- `.seen` must stay complete. Records whose lines are missing (pruned,
  edited out, or lost by restoring an older copy) are imported again if
  they reappear in the data, eg when importing an old or longer
  download. Overlap detection does not have this weakness: it skips
  everything before the latest date, whatever data it is given. Old
  lines can be deleted by hand, eg those older than a year, as long as
  no later download includes records from those dates. A dry run shows
  any re-import before it happens.
- Counting misfires if earlier occurrences of a key have dropped out of
  the data when a new record reuses it. With the date in the key, that
  needs a download starting partway through a day's duplicates (overlap detection
  has the same weakness). With an id-only key and a bank that reuses ids,
  widen the key: `dedup uid %date %id`.
- If a source's `dedup uid` or `dedup record` rule is removed, and an
  hledger version from before this feature is then run on it before a
  newer one has been, it finds no `.latest` file and imports
  everything, silently. (While a `dedup` rule is present, older
  versions reject it.) A dry run shows it; the fix is to import once
  with the newer version.
- If the bank changes an item's id or (for whole-record keys) its text
  between downloads, it is imported twice.
- `.seen` reveals the dates and ids of all imported records, so it is
  more sensitive than `.latest`; treat it like the data files.
  (Whole-record keys are hashed, but a hash can still confirm a guessed
  record.)

## Implementation decisions

Confirmed 2026-12-09.

1. **Can deduplication be used with no real id, with the whole record
   as key?** Yes, with `dedup record`; it is the same code path as the
   empty key fallback. (Revised 2026-12-09: was a `uid` rule with an
   empty value.)
2. **How are keys stored in `.seen`?** (Revised 2026-12-09.)
   Explicit keys as literal text, with no escaping: newlines in a key
   (from a multi-line CSV field; rare) are replaced by spaces, and
   leading and trailing whitespace is trimmed. Whole-record keys as
   `#` plus a hash of the raw record, for privacy and short lines.
   The hash must be stable across hledger versions and platforms (so
   not `hashable`): either a small new dependency (eg
   cryptohash-sha256) or a simple hand-written one (eg 64-bit FNV-1a);
   to be chosen at implementation. Keys are only ever compared as
   strings, so an explicit key beginning with `#` needs no special
   handling. A debug or dry-run output can show each record's key, to
   help match hashed lines to records.
3. **Is the key an ordinary field assignment, like `comment`?**
   No (revised 2026-12-09): it is the template in the top-level
   `dedup uid TEMPLATE` rule, so there is one rule and one way to
   select each method. It is not settable in `if` blocks. The template
   is rendered per record like a field assignment's value.
4. **Internally, how does the key get from CSV conversion to the import filter?**
   As a hidden tag `_uid` on each transaction, following
   the convention for internal tags (not shown by `print` by default).

`print --new` gets the same behaviour as `import`.

Decided during implementation (2026-12-09):

- The hash is 64-bit FNV-1a over the UTF-8 record fields (joined with
  the ASCII unit and record separators), written as 16 hex digits.
  No new dependency; the test suite pins example values.
- The `_uid` tag is added on every read with `dedup uid`/`record`, not
  only by import, so `hledger -f FILE tags _uid --values` shows the keys.
- The method reaches the import filter in a new Journal parse-state
  field, `jparsededup` (the tags alone can't say it: a download with no
  records has none, and would look like `dedup date`).
- With overlap detection, when no record is on or after the latest
  date, the previous latest dates are saved again (before, nothing was
  saved). Otherwise switching from `.seen` with such a download would
  delete `.seen` and save no `.latest`.
- `--catchup` with `dedup none` says the file can't be marked.
- The `dedup` rule is top-level only (an error inside `if`, like other
  top-level rules).

## Steps

1. Parse the `dedup` rule (an error for any other value); compute each
   record's key during CSV conversion.
2. Add the `.seen` state file, alongside the `.latest` code
   (Hledger.Read.LatestDates, now Hledger.Read.ImportState, and Hledger.Read's readJournalFileAndLatestDates, now readJournalFileAndImportState);
   filter by counted keys; automatic switching both ways; `dedup none`;
   `--catchup`; `print --new`.
3. Functional tests: late item, duplicates together and across downloads,
   empty key, `dedup record`, `dedup none`, transition, dry run, catchup.
4. Docs: the `dedup` rule in hledger.m4.md; a Deduplication section in
   Import.md, next to Overlap detection (the 2026-12-09 wording there
   about late items can then point to it). Import.md currently says "We
   don't call this deduplication"; that stays true of overlap detection,
   but the sentence should then point to the new section.
   The docs should present the two as a choice, something like:

   > We offer a choice of methods:
   >
   > 1. date-based overlap detection, which saves the latest date (and
   >    its count) in a .latest file (the default method)
   > 2. uid-based deduplication, which saves all uids seen (and their
   >    counts) in a .seen file
   > 3. none, if you select the new records yourself
   >
   > They each have strengths, and which is best depends on how data
   > updates behave. A downside of 2 is that you have to preserve the
   > full history of uids, otherwise you risk reimporting duplicates if
   > you accidentally reimport old downloads. (Unlike 1, where
   > reimporting old data is always harmless.)
