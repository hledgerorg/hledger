---
name: ai-usage
description: Measure and record this session's AI usage, as hledger's AI policy (doc/AI.md) requires - the "AI usage:" line in each AI-assisted commit, a record of usage no commit carries, and a check at the end of a session. Use whenever committing work this session helped with, when asked how much usage there has been or what is unrecorded, and before a compaction or topic switch.
---

# Recording AI usage

hledger's AI policy (doc/AI.md, "Rules for developers") requires disclosing non-trivial AI usage.
The project totals it in doc/ai/ai.journal and reports it in doc/AI.md, "Usage report".
Every bit of usage should be recorded once: in a commit's `AI usage:` line, or (for maintainers) in an ai.journal entry.

## The commit line

Add one line to each commit this session substantially helped with, without being asked,
in every hledger repo (hledger, and site or finance if you work there):

    AI usage: Claude Opus 5.5, ~12k output tokens

- Name the model the session actually ran on, as its system prompt says (not an editor's model picker).
  If it changed during the work (eg at a compaction), count the transcript's assistant entries by `message.model`
  and name the one that did (nearly) all of it; if several contributed, name them after one "Claude",
  joined by "/", with one combined count: `Claude Fable 5.1/Opus 5.5, ~38k output tokens`.
  Never give per-model counts; tools/aicommits parses one count per line.
- For a series of commits, split the total between them; never repeat it.
- Use the figure the user gives, if any; "none" means omit the line.
- `;doc: ai usage` commits (which only record usage) need no line.
- No `Co-Authored-By` lines.

## Measuring

Measure; don't guess. Unmeasured guesses have run about half the real figure.

    just ai session SESSIONID 'SINCE'

prints this session's output tokens in kt, including its subagents, counting only entries after SINCE.
- SESSIONID is the session's UUID: the transcript's file name in ~/.claude/projects/*/,
  also part of the scratchpad directory path in the system prompt, when there is one. It works across compactions.
- SINCE is when this session last recorded usage, in any GNU `date -d` syntax:
  for a commit, `git log -1 --format=%cI COMMIT`; omit it for the whole session.
- Round to the nearest 1k (or 5k for large figures).

It counts just this session, so it is right even when other sessions run at the same time.
It reads the local transcripts, so it can't measure a session run elsewhere (eg Claude Code on the web);
there, use the session's own usage display, or estimate and say so.
It needs jq and GNU date (see doc/ai/Justfile).
Don't use `ccusage session --id` (it counts repeated log lines, about 2x) or plain `ccusage session` (it groups by project).

## Usage with no commit

Usage that no commit will carry (research, reviews, planning, abandoned work, or upstream work disclosed elsewhere)
still needs recording.

Contributors: add it to the `AI usage:` line of your pull request's main commit
(only commits are counted); if there's no commit, mention it in the issue or pull request, and a maintainer will record it.
Don't edit ai.journal; the maintainers keep it.

Maintainers: append an entry to doc/ai/ai.journal, copying the most recent entry's layout exactly:

    2026-11-18 sm | site: CSV workflows review/doc
        (ai)                                          34 kt

- The description starts with your initials and ` |` (`just ai reconcile` finds your entries by them),
  then says briefly what the usage was for.
- Align the amount's end with the entries above; one blank line between entries; keep the file in date order.
- Commit just that file as `;doc: ai usage`.

Recording an entry moves the session's SINCE point, even before it is committed.

## End of session

Before a compaction, a topic switch, or when asked "anything pending?",
measure the usage since the last record. If it's over about 20kt and no commit will carry it,
offer to record it as above (in a commit line or ai.journal entry).

## Monthly

Early each month, a maintainer imports the commit lines into ai.journal, reconciles their local usage
against what was recorded, and regenerates the report: see doc/ai/README.md, "Monthly update".
