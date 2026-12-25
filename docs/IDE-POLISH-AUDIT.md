# IDE polish retrospective audit

Scope is M0–M7 at `13a0288` plus the polish branch. Paths below refer to this tree. Historical evidence is in [LAZARUS_MIGRATION.md](LAZARUS_MIGRATION.md). High means data loss, incorrect build result, crash or stuck process. Medium means a recoverable error, misleading result or resource leak. A static finding needs a reproduction before being counted as verified. Protected infrastructure is review-only.

## Round 2 evidence

| Area | Impact and reproduction | Outcome |
|---|---|---|
| M0 build and execution | High. Clean on a text file deleted the sibling executable. A fake compiler under a spaced path closed output before exiting. Completion and cancellation returned 259 instead of 37 and 1. | All three failed on 64ca502. All passed after restricting Clean and waiting on the process handle while observing cancellation. |
| M0 project edits | High. Template and .dev filenames collided. Duplicate additions and undeclared sections could corrupt project contents. A relative unit resolved against the process directory. Clean accepted an input as target. A missing source was not named. | Six failures on 64ca502, six passes on resume. The old log truncated the final two detail messages. Checked by IdePolishProjectTests. |
| M0 secondary outputs | High, static. Private resources, objects and generated Makefile clean commands need separate input protection. | Open. |

The standalone suite uses a private Win64 SDK, FPC range, overflow and I/O checking, isolated fixture directories, and no qualification runner. Checks are sequential. The first resumed run returned 31 tests, 0 failures, 0 errors. The preserved pre-fix run had 31 tests, 9 failures and 0 errors.
