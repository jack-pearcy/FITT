# Stacked branches after a squash merge

Date: 2026-11-28. Pieces: P6 (#184), P8 (#190), P13 (#191).

## The setup

P8 (edit from History) and P13 (rest Live Activity) were built while P6 (client-made ids) waited for review. Both needed P6's code, so each branch started from P6's tip instead of from main:

```
main ── A
         \
          P6a ── P6b                 (feat/s0-p6, PR #184)
                    \── P8a ── P8b   (feat/s0-p8)
                    \── P13a ── P13b (feat/s0-p13)
```

This is a stacked branch. It lets work continue in parallel without waiting for each merge.

## What a squash merge does to the stack

FITT merges every PR with a squash. GitHub takes all of P6's commits and writes one brand new commit on main, `6847b44`. That commit has the same files as P6b, but a different id and a different parent.

```
main ── A ── S6                      (S6 = squash of P6a + P6b)
```

P8 and P13 still point back at P6a and P6b, which main never contains. If you open a PR from P8 as it is, GitHub shows P6's changes again inside P8's diff, and a rebase can stop on conflicts with code that is already on main.

## The replay

The fix is to copy only each piece's own commits onto the new main:

1. **Prove the squash matches the branch.** `git diff 399f69d 6847b44` printed nothing. P6's tip and the squash commit hold identical files, so P6's commits can be dropped with nothing lost.
2. **Cherry-pick the piece's own range.** `git cherry-pick 399f69d..feat/s0-p8` copies P8a and P8b and nothing before them. The range `X..Y` means "commits reachable from Y but not from X".
3. **Prove the result matches what was tested.** `git diff <old P8 tip> <new P8 tip>` printed nothing. The files are exactly the ones walked on the simulator, so that walk still counts.
4. **Run the tests again anyway.** 622 for P8 and 617 for P13, no failures. A tree being identical says the files match. Only a test run says the build on the new base works.

Then the branch name is moved to the new commits, and the PR is opened from main with only that piece's diff.

## Why not just rebase

`git rebase --onto main 399f69d feat/s0-p8` does the same thing in one line. The cherry-pick form was used here because the two tree checks before and after make the proof visible: anyone reading the log can see that nothing changed except the parent.

## One trap seen today

A background test run piped `swift test` into `tail -3`. The shell reported exit 0, but that was `tail`'s exit code, not the test run's. `swift test` also prints one "Test run with" line per test runner, and `tail` kept only the last one. The fix was to save the full log, take the exit code from `swift test` itself, and count every runner's total. A test result is only proof when you know which program the number came from.
