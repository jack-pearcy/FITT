# FITT Project Roadmap

Spring Boot + Angular Full-Stack Application

## Purpose

The FITT project is a full-stack fitness application built as a professional learning and portfolio project.
The goal is not speed, shortcuts, or demo-level code. The goal is correct architecture, clear reasoning, and
industry-standard development practices.
Each phase builds intentionally on the previous one. Nothing is added early, and no layer exists without a clear reason.

---

## Product Definition (Approved 2026-03-11)

FITT is a fitness tracking application for people who train with intention. The primary user is a lifter who wants
to track workouts, monitor body weight trends, manage progressive overload, and understand their calorie goals.

### Screens and Features

**Authentication**
Login and sign up screen with two buttons. Login: credential entry. Sign up: email, password, confirm email,
then onboarding. MFA deferred to production.

**Onboarding (one-time, slideshow style)**
One question per screen with smooth transitions. Collects: height, current weight, date of birth, biological sex,
activity level, units preference (lbs/kg), goal direction (Bulk/Cut/Maintain), target weight (optional),
timeline, and calorie goal via TDEE calculation with auto/manual toggle.

**Main Screen**
Tab navigation: Weight Log / Workouts / Goals. Settings icon top right.
Body: session streak, 7-day average body weight, calorie goal, large CTA button for Today's Lift.

**Weight Log Tab**
Past 7 days of body weight with date in column format. Dropdown to expand to 30/60/90 days.
Daily reminder notification at user-set time. Prompt on app open if today not yet logged.

**Workouts Tab**
Active workout plan displayed in full. Each day viewable and editable.
Dropdown to switch between saved plans with activate/delete options.
Create plan flow: days per week, split template (PPL/Upper-Lower/Full Body/Custom), exercise population from library.
Exercise library: fixed broad library by muscle group (Chest/Back/Shoulders/Arms/Legs/Glutes)
plus user-created custom exercises with edit and delete options.

**Active Session Screen**
Triggered by Today's Lift CTA. Global session timer from start.
Exercise rows from the active plan's current day. Set logging with reps, weight, and RPE inputs.
Prescribed set cap per exercise from the plan. Per-row rest countdown timer that disappears after all sets complete.
Finish button leads to an inline session summary: total volume, total time, sets logged.
Progression model selectable by user on the Workouts tab.

**Goals Tab**
Bulk/Cut/Maintain selection, target weight, timeline, auto/manual calorie goal toggle with info icon,
TDEE-based starter calorie recommendation, editable calorie goal.

**Settings**
Personal info, contact info, units preference, notification preferences, delete account.

### Platform
Web-first. Clean professional web UI designed for desktop and browser.
iOS gets its own native SwiftUI design in Phase 21 consuming the same API.

### Deferred (not v1)
Nutrition database and food logging, MFA, social features, barcode scanning.

---

## Finished phases (0 to 20)

Phases 0 to 20 are complete. Their full text is in `docs/roadmap-history.md` (moved word for word on 2026-12-05).

## Keeping this file small

- This file stays under 30 KB. It holds the product definition, the open phases and the cross-cutting notes.
- When a phase finishes, move its section word for word to the end of `docs/roadmap-history.md` and name it under "Finished phases" above.
- Check each move with a script: every moved line must appear in the history file, in order.
- Per-PR stories belong in the PR body, not here.

## Monetization Phase (Conditional — only if FITT goes public/commercial)

Tracked for the future; not scheduled.

- Freemium model: short full-access trial leading to a paywall on advanced features. Subscriptions outperform
  ads for solo indie fitness apps.
- Hetzner automated backups (worth the cost once there is real user data to protect).
- Cloud-config / infrastructure-as-code provisioning (fold the runbook into an automated bootstrap script).
- Cloudflare proxy / CDN (orange cloud) in front, with SSL mode Full (strict) to avoid loops.
- Formal required-reviewers approval gate (needs public repo or Enterprise).
- Secret rotation: the dev DB password and JWT secret were exposed in chat; production uses freshly generated
  values, and any further rotation should follow.

---

## Interview Readiness (cross-cutting, ongoing)

- Skills-fluency practice track: deliberately drill every technology FITT touched (Spring Boot, Spring Security,
  JPA, bounded contexts, Flyway; Angular signals/RxJS/guards/interceptors/TestBed; JUnit/Mockito/Testcontainers/
  Vitest; Docker/Compose/Caddy/GitHub Actions/GHCR; Linux hardening, DNS, ACME; MySQL, JWT) until each can be
  explained and re-derived under questioning. Method: explain cold (quiz gate), rebuild small isolated versions
  in senior-dev mode, anticipate follow-ups (why this not the alternative, what I'd do differently).
- Mock-interviewer quizzing mode drilling stack choices, architecture, request lifecycle, security, testing,
  deploy, tradeoffs.
- FITT Mega Project Guide (post-development): cover-to-cover guide teaching all of FITT from the ground up,
  PLUS a complete set of project flowcharts, every relevant file, component, flow, bounded context, request
  lifecycle, data model/ERD, and frontend flow charted so the whole system is understandable from the diagrams.
- Interview cheat sheet: trimmed (<=2 page) FITT Bible covering stack, architecture decisions, key lessons, and
  what would be done differently.
- AI tool framing: transparent about AI use, framed as interactive learning with personal accountability (the
  quiz gate is the concrete proof point), not passive reliance.

---

## Post-FITT — Second Portfolio Project (planned working agreement)

Senior-dev mode: no Claude lectures. Claude directs to official docs (angular.dev, docs.spring.io,
typescriptlang.org), reviews the work, and pushes back. Lean practice toward Angular and TypeScript before
backend topics, since frontend is the weaker side.

---

## Phase 21 — Mobile (iOS) (In Progress)

Native iOS client consuming the same backend API.

Started 2026-11-15. The client lives under /mobile: a Swift package split into a plain-Swift
core (rules and API models, unit tested) and a UI module (one backend client, one app model,
the screens), a thin app target, and an XcodeGen project spec. iOS 17 or later.

SwiftUI native design for mobile form factor. Workout logging, weight log, goals, and onboarding.
Secure API integration with JWT. Designed specifically for iOS interaction patterns.

Completed this phase (as of 2026-11-16):
- Client scaffold shipped (PR #66): the Swift package, the app target, the XcodeGen spec, and the first two
  core types (token claims and set entries). Weights and RPE are decoded as exact decimals, never as Double.
- Sign in and account creation shipped (PR #67): one backend client that every request goes through, the
  session token kept in the Keychain, an app model that restores the session on launch, and one screen for
  both sign in and create account. Server field errors show under the field they belong to.
- Onboarding shipped (PR #68): biometrics and goals as two steps, with imperial input converted to metric
  on the device. The server decides which step comes next; the app reads the status back after each save.
- Refresh tokens shipped on the backend (PR #69, Flyway V5): POST /api/identity/auth/refresh and /logout,
  with rotation and reuse detection per RFC 9700 section 4.14. Register and login also return a refresh
  token. Only a hash of each token is stored. This closes the "no token refresh" API gap.
- Session kept alive on the client (PR #70): an expired access token is renewed before a request, a 401 is
  answered with one refresh and one retry, and only one refresh runs at a time. Sign out ends the login on
  the server.
- Home screens shipped (PR #71): Today (what to train next, from the server), Plans (list, detail, make
  active), and Account (sign out).
- Plan creation shipped (PR #72): a form with a split template, training days, and an exercise picker over
  the shared library. A new plan becomes active when no other plan is.
- Workout logging shipped (PR #73): start the next session from Today, log sets with weight, reps, and RPE,
  resume after the app is closed, finish or discard. Finishing advances the plan to its next day.
- Swift tests run in CI (PR #75): a mobile-test job runs "swift test" on a macOS runner for every pull
  request. Until then the test check covered the backend only. On its first run the runner's compiler was
  older than the one the code was written with, and every test passed. The job is not yet a required check
  in the branch ruleset.
- Weight log shipped (PR #76): a fourth tab with the 7 day average and the last 90 days, a form to log a
  day's weight, and swipe to delete. The server keeps one entry per day, so logging a day again replaces
  it, and the form says which value will be replaced.
- Goals after onboarding shipped (PR #78): the Account tab shows the saved goals, and a Change Goals screen
  reuses the onboarding form filled in with them. The app reads the goals back after a save, so the calorie
  figure shown is always the one the server worked out.
- Editing and deleting a plan shipped (PR #80): the plan form now serves a new plan and a saved one, and
  the plan screen has Edit and Delete. Workouts logged with a deleted plan are kept. The first simulator
  run found a backend defect: the update route answered with null ids for the rebuilt days and exercises.
  The app reads the plans back instead of trusting that answer, and the fix for the route itself is PR #81.
- Creating a custom exercise shipped (PR #83): the exercise picker has a New button that opens a form with
  a name and a muscle group. The saved exercise goes straight into the day it was being picked for and
  shows in the picker afterwards. Deleting one from the app is not built; it belongs with a library screen.
- Session history shipped (PR #85): a fifth tab lists finished workouts newest first, and a workout opens
  to its exercises and sets, with delete behind a confirmation. It needs no new request: the session list
  the app already read to find the unfinished workout is the same list.
- Progression suggestions shipped (PR #87): during a workout each exercise shows the server's suggestion
  for next time with its reasoning, and the Account tab has a picker for the three models. A suggestion
  that fails to load is left out, so it never blocks logging a set. The suggestion is shown only; it does
  not fill in the weight and reps fields.
- Adding and removing an exercise during a workout shipped (PR #89): the workout screen opens the exercise
  picker to add one for today only, and each exercise has a menu to remove it, with a confirmation when
  sets were logged. The simulator run found a backend defect: a new entry was numbered by the count of
  entries, so after a removal two entries shared an order index. The app breaks the tie by entry id, and
  the route itself was fixed in PR #90.
- The exercise library shipped (PR #92): the Plans tab opens the whole library, grouped and searchable,
  and a custom exercise can be deleted there. The server refuses one that a plan or a logged workout
  uses, and the app shows its reason. A custom exercise still cannot be renamed; the API has no route.
- Workout notes shipped (PR #93): a Notes field on the workout screen, saved when it loses focus and
  before the workout is finished, and shown in History. The API took notes only when a session was
  created, which is before anything can be typed, so the pull request adds a route to update them.
- Plan reordering shipped (PR #95): an exercise is dragged to a new place inside its day, and a day moves
  one place at a time with two buttons in its header. No server change was needed, because the plan
  update route replaces the whole plan and takes order from position. Moving days in a plan that already
  has sessions changes which day comes next, since the server counts finished sessions.
- Dark theme shipped (PR #97): one file of color tokens (a dark canvas, two card tones, two text tones,
  one lime accent), applied to every screen through list and form wrappers. Section headers are small
  uppercase labels, a logged set is a tile with no divider line, and the app is always dark. Styling
  only. Left out because they change behavior: a custom tab bar, a mini player for the active workout,
  bottom sheets in place of pushed screens, and haptics. Only four screens were checked by eye.
- App icon and release build settings shipped (PR #100, PR #101): the icon is an outline traced from a
  photo, and the project now carries the version, build number, export compliance answer, portrait
  orientation and automatic signing a TestFlight upload needs. A second tap on Log no longer records
  a set twice.
- Weights in kilograms shipped (PR #102): the app converts a set weight or body weight typed in pounds
  before it sends it, and shows stored weights in the user's unit with the unit named. The onboarding
  status route now returns the units preference, so the choice holds after a relaunch and on a second
  device. Flyway V6 keeps two decimal places of body weight. Rows stored before this change were not
  converted. For a user working in pounds the reason beside a progression suggestion is hidden,
  because the server writes it with kilogram numbers.
- Three data fixes from a review of the whole codebase shipped (PR #104, PR #105, PR #106). Two requests
  arriving together could give two sets the same number, so the session row is now locked while a set
  or an exercise is added or removed, and Flyway V7 adds a unique key on each numbering. The next plan
  day was worked out from a count of finished sessions, which went wrong once a plan's days were added,
  removed or moved; Flyway V8 stores the day on each session and the next day follows the last one
  trained. Sessions stored before V8 fall back to the count, and the week in the cycle still comes
  from the count. A decimal with more places than its column keeps was rounded on save while the
  response showed what was sent; the server now refuses it with a 400, and the app rounds metric
  height, weight and target weight to two places before sending.
- Delete account and change password shipped, server and app (PR #108, PR #109, PR #110, PR #111). Both
  are on the Account tab and both ask for the current password again.
  - Deleting removes the user and every row stored for them in one transaction. No table has a foreign
    key to users, so each context that stores user data has an eraser behind one shared interface, and
    a test reads the owned tables from the schema so a table added later fails until it is erased too.
  - Changing the password ends every earlier session. Flyway V9 adds a token version to the user, every
    access token carries it, and a token whose version is not the account's is refused. The device
    that made the change gets a new token pair back and stays signed in.
  - The token check now reads the user on every signed in request, one primary key lookup. That is
    what makes a deleted account's token and a superseded token stop working at once.
  - Both routes are behind the same rate limit as login.
  - Not built: a reset for a forgotten password. It needs email, which the project does not send yet.
  - Three more defects were found on the simulator while building the delete screen: a confirmation
    that covered the title, a button pushed under the keyboard, and a success message that a screen
    cleared before it was shown.
- Operations fixes from the 2026-11-17 review shipped (PR #113, PR #114, PR #115, PR #120, PR #121).
  - A deploy now runs deploy/deploy.sh on the server: it checks the new compose file, pulls the images,
    dumps the database (the last ten dumps are kept), starts the containers, and fails unless the backend
    reports healthy. Nothing rolls back by itself; choosing between the old image and the dump is left to
    a person.
  - Every production container rotates its logs (five files of 10 MB) and has a memory limit: MySQL 1 GB,
    the backend 768 MB, Caddy 256 MB. The backend heap is half its limit, and the JVM exits when it runs
    out of memory so Docker restarts it.
  - Caddy refuses an API request body over 1 MB, the login, refresh and register fields have size limits,
    and logout shares the login rate limit.
  - An uptime check asks /api/health from a GitHub runner every 15 minutes, and a failed run sends
    GitHub's notification email. Scheduled runs can start late or be dropped, and GitHub switches the
    workflow off after 60 days without repository activity.
  - A nightly backup script dumps the database and copies it off the server through rclone. It refuses
    any destination that does not encrypt before sending, and keeps remote copies for 30 days. It is not
    running yet: no storage provider is chosen, the server setup is by hand, and a failed night alerts
    nobody.
- An AI coach review shipped on the server only (PR #116). POST /api/users/{userId}/coach/review returns a
  short review of recent training written by Claude through the Anthropic API. The model receives exercise
  names, muscle groups, completed sets, how many days ago each session was, and the goal direction; never
  ids, email, dates, notes or body data. Five reviews per user per day. It is off unless FITT_COACH_API_KEY
  is set. Tried once against the live API. There is no app screen yet.
- A public website shipped (PR #117, PR #118, PR #119). fittapp.dev is now a landing page in the app's
  colors, with a privacy policy and a support page: plain HTML and CSS, no scripts, no cookies. The web
  app starts at /login. The app icon's waist was slimmed in the same batch.
  - Privacy rule, decided 2026-11-19: FITT stores only what the app needs, with no analytics, tracking,
    ads or sale of data, and sends the AI model only what a request needs. The policy is written to it.
  - support@fittapp.dev and privacy@fittapp.dev are Proton mailboxes, set up 2026-11-20 outside the
    repository, with SPF, DKIM and DMARC on the domain.
- The repository went public under a view-only license (PR #130, PR #132, PR #133). The site no longer
  calls the code open source, the LICENSE spells out that the code may be read and not reused, and the
  site footer links to it. A deploy now waits for an approval on the production environment.
- Deploy and CI were tightened (PR #124, PR #136). A deploy accepts only a commit that is in main's
  history, runs only from main, and queues behind a running one. Every CI job gets a read-only token
  unless it asks for more, and neither image is pushed unless both pass their scan. Dependabot groups
  the Angular packages into one pull request and skips major versions of Angular, vitest and TypeScript.
- A second uptime check shipped (PR #134): a Cloudflare Worker asks /api/health every five minutes, up
  to three times, and starts the Uptime workflow when every try fails. Once a day it starts the
  workflow anyway, so a green run shows the alarm path still works. That daily run has not been
  confirmed yet.
- The plan form keeps its draft (PR #135). An unsaved plan is stored on the device per user and per
  plan for seven days, out of backups, and comes back if the form is closed by anything but Save or
  Discard. A swipe no longer closes a form that has changes, and Cancel asks first.
- The auth rate limit counts percent-encoded paths (PR #139). It matched the raw request path, so one
  encoded letter in /login skipped the limit while the router still delivered the request.
- Two-step sign-in shipped on the server only (PR #143, Flyway V10). A six-digit code from an
  authenticator app (TOTP, RFC 6238) is the second step, with ten one-time recovery codes for a lost
  phone. Sign-in changes only for an account that turned it on. It is off unless
  FITT_MFA_ENCRYPTION_KEY is set. There are no app or web screens yet, and no passkeys.
- Motion and a visual pass over every tab shipped (PR #141, PR #142, PR #144, PR #145). One file gates
  all animation on Reduce Motion, under which everything becomes a short fade. Today leads with a
  "Next up" card, a workout shows its progress and a running timer, a saved set gives a haptic, lists
  animate on change, History opens to a summary card, and Weight has a trend line.
- The Apple Watch app was started (PR #146, PR #147, PR #160, Flyway V11).
  - The backend client moved out of the phone's UI module into its own package target, so the watch
    can use it without the phone's screens.
  - A watchOS app target ships inside the phone app. This first piece is the frame only: the watch
    reads its own Keychain and shows either that it is connected or that the phone has to connect it.
  - The server can connect a second device. The signed in phone asks for a code that lasts 60 seconds
    and works once, and the watch trades it for its own session. Only a hash of the code is stored.
    Ending the watch's session later does not sign the phone out.
  - Not built: the phone and watch sides of connecting, a list of connected devices, and the workout
    screens on the watch. Run on the watch simulator only, never on a real watch.
- The support page now says the progression style is one setting for the account (PR #152). The
  server has always kept one model per account; the page said it was chosen per exercise.
- Dependencies were brought up to date in one batch on 2026-11-23, among them Angular 21.2.26 and
  anthropic-java 3.11.0. One mismatch is left: the Angular command-line tool is on version 22 while
  the framework is on 21.

The loop a lifter needs now works end to end on the phone: account, onboarding, plan, workout, next day.
Each piece was run on the simulator against a local backend before it merged, and three defects were found
that way that the unit tests could not see (an unsigned build cannot write to the Keychain, the number pad
covered the Continue button, and a keyboard toolbar item did not appear inside the tab view). A fourth, in
the backend, was found the same way while building plan editing, and a fifth while building exercise
changes during a workout.

Deployed 2026-11-21: production runs 237d776, everything through PR #122. Before that it had not been
deployed since 2026-06-09, when it took the build from PR #28, so this deploy ran seven migrations (V3 to
V9), not the five this section used to name.
- The upgrade was rehearsed locally first: the June build and the current build made from source, the
  June stack seeded with duplicate set and entry numbers, then the steps of deploy.sh run in order. All
  migrations ran, every row was kept, and V7 renumbered the duplicates.
- A Hetzner snapshot was taken by hand before the deploy, and deploy.sh dumped the database before it
  started the new containers. The backend reported healthy ten seconds after it started.
- Checked live afterwards: health, the landing, privacy, support and sign-in pages, the security headers,
  the refresh route, and the 1 MB request limit.
- Not checked: a sign-in from the app against production. The coach is off until FITT_COACH_API_KEY is set
  on the server.

Deployed again 2026-11-21 (40ac2d3) and 2026-11-23 (14c1bce, everything through PR #139). Main is ahead
of production by two-step sign-in, the device codes, the motion work, the watch app and the dependency
batch. The next deploy runs two migrations, V10 and V11.

Remaining in this phase:
- Upload a TestFlight build, after a sign-in from the app against production. The production server
  needs its own FITT_COACH_API_KEY for the coach.
- A coach screen in the app.
- Two-step sign-in: the app and web screens, passkeys, and the second step on password change and
  account deletion. Production needs its own FITT_MFA_ENCRYPTION_KEY before it can be turned on.
- The watch app: connecting from the phone, a list of connected devices, and the workout screens.
- Turn on the off-server backup: choose a storage provider, set up rclone and the crontab on the server,
  alert when a night fails, and name the provider and the 30 day retention in the privacy policy.
- Settings: change the units preference after onboarding. It needs a route to read biometrics back
  first (see the gaps below).
- Make the mobile-test job a required check in the branch ruleset (a repository setting), and add a CI
  build of the app target. The job runs the package tests only (327 at PR #147).
- Exercise how-to videos: a how-to icon beside an exercise that plays a short generated 3D clip of the
  movement, with the clips served from the existing Hetzner server. Noted 2026-11-15; not started.

API gaps found while building the client:
- No route to read biometrics back. The units preference is now read from the onboarding status
  (PR #102); height, weight and the other biometrics still cannot be shown or edited after onboarding.
- The reason text of a progression suggestion has kilogram numbers written into it, so a client cannot
  show it to a user working in pounds.
- No route for the unfinished workout session, and no paging on the session list. The client reads the
  whole list to resume and to show history, which will slow down as history grows.
- No update route for a custom exercise, no password reset, no streak, and no profile or notification
  endpoints. These were known before the phase began and are still open.

Outcome: a native mobile client that demonstrates full-stack and mobile engineering capability.