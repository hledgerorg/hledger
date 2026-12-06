---
name: pcc
description: Run hledger's pre-commit checks on the pending changes (build warning-free, tests, code review, docs, error examples) and report the results; with "pccc", also commit if nothing needs fixing. Use before every commit in this repo, whether or not the user asks, and when the user says pcc, pccc or "pre-commit checks".
---

# Pre-commit checks

Run these checks before every commit, even when not asked.
The user can also ask for them with two commands:
**pcc** means: run these checks on the pending changes and report the results.
**pccc** means: run them, report the results, and commit if there are no problems.

Scale the build and tests (steps 2 and 3) to the change: run what could catch a problem in it,
and don't spend time and energy on builds or tests the change can't affect. CI runs the full suite anyway.
The review steps (1, 4-7) are cheap; always do them.
If the user waives a specific step (eg "no need to retest"), skip only that one and say so in the report; a general "go ahead" or "quick commit" waives nothing.

## Steps

1. **See what's being committed.** Review the whole diff of the pending changes, including new files not yet tracked.
   If only some changes are meant for this commit, confirm which.

2. **Build warning-free**, if Haskell code or package/build files changed.
   `stack build hledger --ghc-options=-Werror`; if hledger-ui or hledger-web changed, `stack build --ghc-options=-Werror`.
   -Werror only sees modules that recompile; to recheck a whole package, touch its changed .hs files first.
   Skip it if the change can't affect the build (eg docs, notes, skills; but files embedded in the binaries do).

3. **Run the tests the change could affect.**
   - A change confined to one command or feature: its test files, eg `stack exec -- shelltest --execdir --hide -j8 hledger/test/holdings.test`
     after step 2's build (`just functest FILE` would run the whole suite too).
   - A change with wide reach (core hledger-lib modules, parsing, shared options or output rendering),
     or when you can't tell what it affects: all of them, `just functest --hide` (it includes the unit tests).
   - hledger-web changes: its tests (see doc/TESTS.md). Changed haddock examples: `just doctest`.
   - Nothing, for changes that can't affect test results (eg docs not embedded in the binaries, notes, skills).
   In the report, say what was run and what wasn't.

4. **Review the code** in the diff for:
   - partiality and runtime errors: `error`, `undefined`, partial functions, incomplete patterns
   - verbosity: prefer concise, idiomatic code, and well-named helpers
   - performance and leaks: thunks building up, lazy accumulators, `T.snoc` or `++` in loops, repeated work per item
   - compatibility with the oldest supported GHC (CLAUDE.md, "GHC Compatibility")
   - leftover debug output or commented-out code
   (We don't use hlint.)

5. **Check the docs.**
   - Related SPEC or PLAN docs in doc/: still accurate?
   - Manuals (`hledger*/hledger*.m4.md`), command docs (`hledger/Hledger/Cli/Commands/*.md`),
     and option help strings (in `*Options.hs` and command modes): do they need updating?
     Edit only the sources (see CLAUDE.md, "Editing docs").

6. **Check error examples.** If a new kind of user-visible error message was added, or an error's layout changed,
   add or update its example in `hledger/test/errors/` (one per distinct message kind; see its README, "What belongs here").

7. **Check tests for the change.** Does new or changed behaviour have a functional test? If not, propose one.

## Report

List each step with its outcome: passed, fixed (what), needs a decision (what), or skipped (waived by the user).
Keep it short; detail only the problems.

## Committing (pccc, or any commit)

Commit only if every step passed, or its problems were fixed and rechecked. Otherwise stop after the report.

1. Write the commit message following CLAUDE.md's "Commit Conventions", including the `AI usage:` line, in a temporary file.
   If this session helped make the change, the message must have that line (unless the user said "none",
   or it's a `;doc: ai usage` commit); never drop it because the change looks small or the figure is hard to measure.
   This is how most unrecorded usage has happened, and `just ai reconcile` finds it only later. Measure the figure with the `ai-usage` skill.
2. Check it: `tools/commitlint FILE`. (An argument containing `-`, `..` or `^!` is taken as a commit range,
   so if the file's path has a `-`, cd to its directory and pass just the file name.)
3. Commit the intended changes in the way the user prefers (their own instructions may say, eg git or jj).
   Check the branch first, so the commit doesn't land on a detached HEAD.
4. Show the resulting commit (`git log -1 --stat`), and run `tools/commitlint HEAD^!` on it.
