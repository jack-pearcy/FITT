# Checking public claims against the code

Date: 2026-11-28. Piece: P19 (#193).

## Why a site sentence is a product decision

A privacy policy and a home page are promises. If the page says the app does something it does not, that is a false statement to users and, for the privacy policy, to Apple's review. So FITT treats `frontend/public/site/**` as a Tier 2 path: every change is asked on its own.

Stage 0 handled this in two steps:

1. **P1 toned the site down** to what the app did on 24 November. "Last time" became "Plan", "Editing a logged set" became "coming", and the coach moved to future tense.
2. **P19 brings claims back** only after the code that makes them true has merged: P11 (last time), P8 (set editing), P5 and P6 (set times, retry ids), and P15 (your own maintenance).

## How each claim was checked

Each restored sentence was tied to a file before it was written:

| Claim | Proof in code |
|---|---|
| "Last time: 80 kg × 8, 8, 7" | `LastTimeLine` in `WorkoutView.swift`; the exact string is pinned by `LastTimeTests.swift` |
| Fix a set from History | `SetEditSheet` in `HistoryView.swift` |
| Set time stored | `performed_at` in `V13`, stamped in `AppModel` at the tap |
| Your own maintenance and adjustment | `V14` columns, applied in `GoalService.java` |

## What the independent review caught

The first draft said "a workout logged offline keeps its real order". It sounded right, because the column exists for that purpose. But the reviewer read the code and found:

- the app has no offline queue, so you cannot log offline at all yet;
- sets are sorted by set number, not by the stored time;
- a retry stamps the retry's time, not the first tap's.

The column was built for a future feature. The policy must describe today's behaviour. The sentence was removed.

It also caught "they replace the estimate": true for maintenance, but the adjustment replaces the bulk or cut amount instead.

## The lesson

A migration comment says what a column is *for*. Only the code that reads and writes it says what it *does*. Public claims follow the second.
