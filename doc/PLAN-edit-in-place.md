# PLAN: edit-in-place API

Status: design agreed 2026-12-18. Steps 1-4 done and merged (#2893). Undo (steps 5-6) done (branch edit-undo).
Issue: [#632](https://github.com/hledgerorg/hledger/issues/632) "change transaction statuses in hledger-ui / random access editing".

## Goal

A general API for changing an existing item in the middle of a journal file, safely and with minimal diffs.
Its first use is toggling transaction status in hledger-ui.
Later uses: per-entry editing in hledger-web, an edit endpoint for GUIs (such as Ledgeline), perhaps a built-in `edit` command.

Until now hledger only appends to journal files (`add`, `import`, web's add form) or replaces a whole file (web's edit form).

## Principles

- The core replaces regions of text; it knows nothing about transactions. Item kinds are thin layers on top.
- Edit the source text, never re-render an item that only needs a small change. Everything outside the edited region stays byte-identical.
- No permanent transaction ids, hashes or side databases. Items are addressed by the source positions the reader recorded, and each edit is verified against the file at write time.
- Never write a journal that the next read would reject.
- An item that can't be edited (generated, or not from a journal file) gets a clear message, never silence.

## Design

### Layer 1: regions

Module in hledger-lib (suggested: `Hledger/Write/Edit.hs`), with a pure core and a thin IO wrapper.

An edit is:

- the file path
- a line range (1-based start line, and a count or exclusive end line; an empty range means insert before that line)
- the expected old text of that range
- the new text (empty means delete)

Suggested shape (names are up to the implementer):

```haskell
data FileEdit = FileEdit
  { feFile     :: FilePath
  , feStart    :: Int    -- first line, 1-based
  , feEnd      :: Int    -- line after the last line (so feEnd == feStart inserts)
  , feExpected :: Text   -- the current text of those lines
  , feNew      :: Text   -- their replacement
  }

-- pure: apply one file's edits to its text
applyEditsToText :: [FileEdit] -> Text -> Either EditError Text
```

The pure function:

- checks every edit's expected text against the given text, and fails if any differs ("file has changed")
- rejects overlapping edits
- applies all of a file's edits against the one snapshot (eg bottom-up), so they don't shift each other
- preserves the file's line endings (LF or CRLF) and whether it ends with a newline. Edits are expressed with `\n`.

The write sequence, for a batch of edits that may span several files:

1. Read each affected file fresh.
2. Apply the edits to that fresh text (so other people's changes elsewhere in the file are kept, not reverted).
   If an expected text doesn't match, write nothing and return the "file has changed" error.
3. Re-read the whole journal with the edited texts overriding those files, without writing
   (`journalReloadWithOverrides` / `journalCheckChange` in hledger/Hledger/Cli/Utils.hs do this for one file today;
   note they want `\n` line endings). If that fails, write nothing and return its error.
4. Just before writing, re-read each file and check its bytes are unchanged since step 1 (more reliable than size and modification time,
   whose resolution varies); if any changed, write nothing and return "file has changed".
5. Write in place (not temp file + rename, which would break hard links and symlinks and upset watchers and sync tools).
   No numbered backup files: one per keypress would litter the directory.
6. Return the journal from step 3, so the caller need not read again.

Known limits, accepted for now:

- A write by another program in the instant between step 4 and step 5 would be lost. Closing that needs a lock every writer honours.
- An editor with unsaved changes can overwrite our write when it saves (editors warn about this; `add` and `import` have the same exposure).
- Two hledger writers at once (eg ui and web). An advisory lock file among hledger tools could be added later.
- Multi-file batches are validated together but written one file at a time, so a failure part way (eg disk full) can leave some files written.

Step 3 needs CliOpts-level reading, which lives in the hledger package.
Keep the pure core and the file IO in hledger-lib, taking the validation step as a function argument
(or put the orchestrating function in hledger/Hledger/Cli/Utils.hs next to `journalCheckChange`).

### Layer 2: items

Find the region of an item from its recorded positions, and fetch its current source text to use as the expected text.

- Transactions: `tsourcepos`. Periodic rules: `ptsourcepos`.
- Other top-level items (directives, including auto posting and periodic rules; comment lines; comment blocks; includes):
  the `ItemLines` in their `JournalItem` constructor (step 1). It holds the file path, the first line and the line after the last,
  like `tsourcepos`'s lines, whether or not the last line ends with a newline.
  The first line may begin with a directive's `!` or `@` prefix, which is not in the item's text.
  Blank-line items (`JIBlank`) have no position; a gap between items can be located from its neighbours.
- A transaction's region is from `tsourcepos`'s start line to the line before its end line
  (its end position is line N+1, column 1, for an entry of N lines; check the no-final-newline case).
  The region must cover the item's own lines and not a following blank line.
- An item is editable only if it was read from a journal-format file that exists on disk.
  Not editable: forecast (generated) transactions, CSV, timeclock and timedot entries, stdin. Return an error saying which.
  A journal transaction that merely had auto postings added to it is still editable; the generated postings are not in its source text.
- Preceding comment lines (`tprecedingcomment`) are not part of a transaction's region.

### Layer 3: operations

Small pure transformers from an item's source text to new source text, each returning `Either` (they can decline text they don't understand):

- `setStatus :: Status -> Text -> Either EditError Text` - the first one. Rules, operating on the entry's first line only:
  - the mark's place is after `DATE[=DATE2]` and optional spaces, as `statusp` (Read/Common.hs) and `transactionp` parse it
  - unmarked to marked: insert `* ` or `! ` before the code or description; for a bare date, append ` *`
  - marked to unmarked: remove the mark and one following space
  - `*` to `!` or back: swap the character
  - the line count never changes
  - posting-level status marks are left alone (to confirm)
- Later: set description, add or remove a tag, replace with a rendered transaction, delete, insert at end or in date order.

After transforming, the generic write sequence validates the result. For `setStatus`, also check that the re-read transaction differs from the old one only in status.

### First client: hledger-ui

On the register and transaction screens:

- `*` toggles cleared, `!` toggles pending; pressing the same key on an entry that already has that mark unmarks it. Both keys are unbound today.
- No separate edit mode.
- On success, use the returned journal (or `uiReload`), keeping the selection index. With a status filter active the entry drops out and the next is selected.
- On "file has changed", reload and show a message. On other errors, show the message.
- Document in hledger-ui/hledger-ui.m4.md and the help dialog. New messages need `just i18n-pot`.

These ui details (keys, posting marks, whether hledger-ui needs a switch to disable writing like web's `--allow`) were proposed but not explicitly confirmed; check with the maintainer at step 4.

## Implementation steps

Each step is a separate commit, discussed before starting.

1. **Line positions for all journal items.** Done. Agreed on condition that it doesn't hurt performance.
   Lines only, not columns: items are whole lines, and line numbers survive the reader's CRLF and BOM normalisation.
   Each non-blank item records an unpacked `ItemLines` (24 bytes), computed with one `getSourcePos'` call at its end
   (price directives reuse their `pdsourcepos` instead).
   Measured with hyperfine against the previous build, `stats` on examples/100ktxns-1kaccts.journal (100k transactions and 100k P lines):
   time +0.7% (within noise), peak memory +1.0%; on a file of 100k P lines only: time +3.1% (within noise), memory +4.6%.
   An INLINE pragma on `recordItemWith` was needed: without it the 100k sample was 5% slower.
2. **Region layer.** Done: hledger-lib/Hledger/Write/Edit.hs (`FileEdit`, `EditError`, `applyEditsToText`, `applyFileEdits`, with unit tests),
   and `journalApplyEdits` in hledger/Hledger/Cli/Utils.hs, which checks with `journalReloadWithOverrides` (already multi-file)
   and returns the re-read journal with its last-read time set, so hledger-ui won't reload it again.
   Details decided while implementing: files must be UTF-8 (others are refused); a byte order mark is kept;
   new lines get the file's first line ending (so a mixed-ending file stays mixed, outside the edit);
   two edits may not start at the same line (so two inserts at one line are refused, as their order would be ambiguous).
   `journalApplyEdits` is not yet tested end to end; step 3's functional tests will do that.
3. **Item layer and `setStatus`.** Done, in Hledger/Write/Edit.hs and hledger/Hledger/Cli/Utils.hs:
   - `transactionEdit :: Journal -> Transaction -> Either EditError FileEdit` gives an edit of the transaction's entry that initially changes nothing.
     A transaction is editable if `jitems` has a `JITransaction` at its start position (only the journal reader makes these);
     otherwise it is refused with a `CantEdit` message saying it was generated, not read from a file, or read from a non-journal file.
     The expected old text is sliced from `jftext`, so no extra read is needed.
   - `entrySetStatus` rewrites only the mark on the entry's first line. Posting marks are left alone.
   - `journalApplyEdits` now also takes a check of the re-read journal, run before writing; `applyFileEdits`'s check returns an `EditError`.
   - `journalSetTransactionStatus opts j t status` ties these together, refusing the edit unless the re-read transaction
     at the same position differs only in its status (comparing `showTransaction` renderings).
   - Tested with unit tests (18 for `entrySetStatus`) and end-to-end IO tests in `tests_Cli_Utils`, using temporary files:
     main file, included file, unmarking, a file changed after reading, forecast and CSV transactions refused.
     No CLI command uses it yet, so there are no shelltests.
   - Messages are not translatable, like other hledger-lib errors.
4. **hledger-ui keys.** Done:
   - `*` and `!` on the register and transaction screens toggle cleared and pending (the same key again unmarks); both were unbound.
   - The register may show a collapsed or pivoted journal, so `uiToggleTransactionStatus` (ErrorScreen.hs, beside `uiReload`)
     looks the transaction up by `tsourcepos` in `auncollapsedjournal`, and calls `journalSetTransactionStatus`
     with the options hledger-ui loads with (`uiLoadOpts $ uiAdjustOpts (astartupopts ui) copts`).
   - Success: `regenerateScreens d ui{auncollapsedjournal = j'}`, no second reload. `FileChanged`: reload, and say nothing was edited.
     Other errors (eg forecast transactions): show the reason in `aWarnings`, joined into one line, until the next keypress.
   - No switch to disable writing: hledger-ui's `a` already writes without one.
   - Found while testing:
     - Watch mode is on by default, and its reload (after an outside change, arriving late on macOS) replaced `aWarnings`,
       hiding the "nothing was edited" message. Reloads now add to the warnings being shown (`uiAddWarnings`), which still clear at the next keypress.
     - A file included from stdin got as far as the re-read, which can't read stdin twice. `journalApplyEdits` now refuses
       when any input is `-`, and `transactionEdit` refuses a stdin transaction up front.
     - The `FileChanged` message now starts "nothing was edited:", since the overlay cuts off long paths.
   - Docs: hledger-ui/hledger-ui.m4.md (Other keys, and the stdin note) and the help dialog.
   - Tested by driving hledger-ui in tmux with a scratch journal (main file, included file, forecast rule, stdin):
     marking and unmarking on both screens, an outside change just before a keypress, forecast and stdin refusals; plus 2 more unit tests.
5. **Undo, library part.** Done:
   - `applyFileEdits` (and `journalApplyEdits`, `journalSetTransactionStatus`) also return an `Undo`:
     for each edited file, one edit restoring the original lines, and a hash (hashable) of the bytes written.
     One edit per file, spanning the first to the last edited line, since reversing each edit separately
     can give two edits starting at the same line, which `applyEditsToText` refuses.
   - `undoFileEdits` / `journalUndoEdits` apply it through the same path (expected text, re-read check, changed-file check),
     and also refuse with `FileChanged` unless each file's bytes still have the hash: line positions alone
     would not notice an outside edit that shifted lines, where identical text could match at the wrong place.
     They return an `Undo` too, which redoes.
   - Memory per undo step is the edited lines plus one hash per file, not a copy of the files.
6. **Undo, hledger-ui part.** Done:
   - Each successful `*`/`!` shows a transient message ("Marked cleared 2026-01-05 Grocery store") on the bottom line,
     cleared after 3 seconds by a `MessageExpired n` event from a forked thread; the number makes sure only the latest
     message's timer clears it. `UIState` holds `aSendEvent` (a function, since a `BChan` has no Show instance),
     and the event channel is now created with or without watch mode. Warnings, if any, are shown instead.
   - Edits are pushed on `aUndos` (latest first, at most 100, this session only). `u`, handled in `uiHandle` for any screen
     in normal mode, undoes the latest one ("Undone: marked cleared ..."), or says "Nothing to undo".
     If a file has changed since, the edit is dropped from the stack, a warning says so, and the journal is reloaded.
     No redo.
   - Docs: hledger-ui/hledger-ui.m4.md (Other keys) and the help dialog.
   - Tested by driving hledger-ui in tmux: three edits in two files undone in turn (files byte-identical afterward),
     undo in a filtered view (a transaction that the filter had hidden came back), an outside change before `u` (refused),
     the transaction screen, `--no-watch` (the message still clears), and `u` in the help dialog (ignored).

## Future uses

User features the API could support, roughly by value. Reconciling and recategorising seem the most requested,
and with the safety and validation layer done, they are mostly UI work.

- Reconciling: a reconcile mode (hledger-ui, or a command) to tick off transactions against a statement,
  marking them cleared and adding a balance assertion at the end. Builds directly on status toggling.
- Recategorising: change a posting's account in hledger-ui or hledger-web, for one transaction or all matching a query
  (eg after an import, fixing `expenses:unknown`); an in-place `rewrite`/`--alias`.
- Renaming an account across all files: postings, `account` directives and assertions, checked by the re-read.
- Small edits to one transaction: description, date, amount or comment; adding or removing a tag
  (eg `reviewed:`, a receipt link); deleting or duplicating it. Each touches only its own lines.
- Posting status: the same `*`/`!` toggle for one posting (eg a transaction spanning two statements).
- Fixes for `check` errors: insert missing `account` or `commodity` directives (strict mode), fix out-of-order dates.
- Editing directives: a `P` price, a periodic or budget rule, an account's type or tags (using the item positions from step 1).
- hledger-web: per-transaction edit and delete, instead of editing the whole file; and a JSON API for these edits,
  so GUIs like Ledgeline could use hledger's own parser and checks rather than reimplementing them.

## Tests to write

Unit tests (pure):

- apply: replace, delete, insert; first and last line of file; several edits in one file; overlapping edits rejected
- apply: expected text mismatch gives the "changed" error and no result
- apply: CRLF file stays CRLF; file without final newline stays so; non-ASCII text
- setStatus: each of the six transitions; with and without code, description, secondary date, same-line comment;
  extra spaces after the date; bare date; indented or odd spacing preserved; idempotent when already in the target state
- region lookup: transaction with trailing blank line, at end of file without newline, in an included file, followed directly by another entry

Functional or IO tests:

- status change in a main file and in an included file; only that line differs
- file changed between load and edit (lines inserted above): nothing written, error reported
- edit that would break the journal (eg via a future operation): nothing written
- generated/forecast/CSV transactions: refused with a message

hledger-ui has no automated key tests; test the keys by hand, and keep the logic in the lib functions.

## Background

- hledger-edit (hledger-utils, Python) addresses transactions the same way, by file and line range from `tsourcepos` in `print -O json`,
  and splices edited regions into the original lines. It has no guard against the file changing while the editor is open,
  does not check the result parses, normalises line endings, and handles transactions only.
- Ledgeline (github.com/zmre/ledgeline, Rust) has a mature write path (`crates/ledgeline-core/src/edit.rs`):
  span-addressed edits, expected-text guards on line edits, whole-journal re-parse before commit, content-hash change detection, atomic writes.
  It edits transactions, periodic rules and directives, which is why this API is region-based and all items get positions.
  It refuses if anything in a file changed since load; we instead re-read and require only that the edited region is unchanged.
