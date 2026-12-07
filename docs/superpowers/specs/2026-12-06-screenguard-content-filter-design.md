# Content Filter — Design

Date: 2026-12-06
Status: approved (brainstormed with owner)
Scope: ScreenGuard fork (public portfolio repo)

## 1. Background & intent

Network-level content filtering — DNS sinkholing plus a forward proxy that
inspects URLs and search queries — is operationally painful: per-device
DNS/proxy configuration, browser DoH bypasses, Docker, and an always-on
server that must stay up for the alerts to mean anything.

This design adds a first-class, per-machine **Content Filter** to
ScreenGuard:

- Block visits to known-bad domains.
- Block searches for explicit content: pornstar names (exact + fuzzy) and
  harmful word combinations.
- Log blocks in a tamper-evident local history.
- Alert a trusted partner out-of-band (Phase 2).
- Be cloneable per Linux machine — no 24/7 server, no DNS, no proxy.

ScreenGuard already provides every enforcement primitive needed: a 3s daemon
tick loop, a kiosk lockout overlay (relentless relaunch), desktop
notifications, an SQLite store, and session/idle awareness. The filtering core
it needs is small and pure: a matching engine (normalize, edit distance,
pornstar exact/fuzzy, category intersection, and a single decision function)
over two bundled read-only SQLite list files, a category wordlist, and a
whitelist.

## 2. Goals

- G1: Block known-bad domains and explicit search queries on the local
  machine, enforced with the existing lockout overlay.
- G2: Tamper-evident local history: hash-chained event log; list-integrity
  checksums; a deliberate, loud decommission path.
- G3: Phase 2 partner witness: ntfy heartbeats (active-use only), block and
  decommission alerts, daily digest email — detectable by someone else.
- G4: Cloneable per Linux machine; each install is self-contained.
- G5: Portfolio-grade: clean architecture, thorough test suite, clear docs.

## 3. Non-goals (Phase 1)

- No POST-body / page-content inspection, no HTTPS MITM.
- No subdomain matching (bare-domain only).
- No Windows/Android; Linux machines only.
- No custom phone-side software (standard ntfy app only).
- No runtime list auto-update (lists are bundled at package build time).
- No changes to upstream ScreenGuard behavior outside the additive feature.

## 4. Architecture

### 4.1 ListEngine (new, `lib/services/filter/`)

A pure Dart matching engine. No I/O in decision functions.

- `FilterState`: in-memory sets — `pornstarSet`, `domainSet`, `whitelist`,
  and the four category sets (`EXPLICIT`, `NUDITY`, `PERSON`,
  `SEXUAL_INTENT`).
- Functions:
  - `normalize(String)` — lowercase, strip all non-alphanumerics.
  - `levenshtein(String, String)` — true DP edit distance.
  - `checkPornstar(String query, FilterState)` — whitelist short-circuit,
    exact match, then fuzzy (edit distance <= 1, length prefilter |len diff|
    > 2 skips). Returns rule `pornstar_exact` / `pornstar_fuzzy` / null.
  - `checkCategories(String query, FilterState)` — tokenize
    `[a-z0-9]+`, intersect with category sets. Rules: `category_explicit`
    (tokens ∩ EXPLICIT), `category_nudity_person` (NUDITY ∩ PERSON),
    `category_sexual_person` (SEXUAL_INTENT ∩ PERSON),
    `category_nudity_sexual` (NUDITY ∩ SEXUAL_INTENT).
  - `decide({String? domain, String? query, String? titleText, FilterState
    state})` — pure decision, in priority order:
    1. domain in `domainSet` → `domain_block`.
    2. query present → `checkPornstar` (exact + fuzzy) then
       `checkCategories`.
    3. else titleText present → `checkCategories` on the title text only
       (token intersection; no pornstar fuzzy over free text — a 162k-entry
       edit-distance scan per tick is not worth the false-positive surface).
    Returns rule + matched term.
- Loading: `FilterState.load({pornstarsDb, domainsDb, categoriesJson,
  whitelistTxt})` — opens the .db files read-only
  (`SELECT name FROM pornstars` / `SELECT domain FROM domains`), validates
  presence of all four category keys, raises on missing/empty/malformed.

Rule names are stable identifiers: they appear in the `filter_events` log and
in Phase 2 alerts, so they are fixed by this spec.

### 4.2 TitleParser (Phase 1 URL source)

The daemon already captures the active window title every 3s
(`WindowInfo{app, rawClass, title, pid}`). `TitleParser` converts a browser
window title into a decision input:

- `parse(String title) → {String? domain, String? query, String titleText}`.
- Domain extraction: titles carrying a domain-like token (e.g. `Page Title —
  example.com`); validated with a domain regex, lowercased. Note: most real
  browser titles show a site *name*, not a domain, so this fires rarely —
  it is a bonus signal, not the primary one.
- Search-query extraction: titles of the form `<query> - Google Search`
  (and the Startpage equivalent) — the reliable Phase 1 signal, so
  pornstar/category matching works on searches without a browser extension.
- `titleText`: the title string itself (minus the browser suffix), always
  returned, for category-word matching in `decide`.
- `domain`/`query` are null when nothing parseable — the common case, not
  an error.

A browser is identified by app id (existing alias map in
`app_resolver.dart`: firefox, chromium, chrome, etc.). Non-browser windows
never reach the filter.

### 4.3 Tracker hook

In `Tracker.handle()` (`lib/services/tracker.dart`), alongside the existing
`_checkAppLimit` / `_checkFocusMode`:

- Only when not idle and the active app is a browser and the filter is
  enabled.
- `TitleParser.parse(title)` → `ListEngine.decide(...)`.
- On a match: block action (4.4) + `filter_events` row (4.5) + desktop
  notification.
- On no match: nothing. No per-tick log noise.

### 4.4 Block action — "Site Blocked" kiosk overlay

Reuses the existing lockout machinery end-to-end:

1. Minimize the browser window (existing `WindowBackend.minimizeActiveWindow`
   with `switchAwayFromActiveWindow` fallback).
2. Launch the kiosk overlay: `screenguard --site-blocked=<domain-or-query>`,
   a new arg sibling to `--times-up=` / `--focus-block=`. Routed in
   `lib/main.dart` to a new `SiteBlockedScreen` (shows what was blocked, the
   rule, and a Back-to-dashboard action; no "add time" escape hatch).
3. Relaunch cadence: every 5s *while the active title still matches* (same
   throttle pattern as `_lastLimitScreenMs`). Navigate away → title changes →
   overlay stops returning.
4. Kiosk window behavior is inherited from
   `linux/runner/my_application.cc` (override-redirect on X11, fullscreen on
   Wayland, re-raise timer) via the same lockout-arg detection.

### 4.5 `filter_events` table — hash-chained log

New table (added to both `lib/services/db.dart` and the C twin
`src/store.c` `ensure_schema()`):

```sql
CREATE TABLE IF NOT EXISTS filter_events (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  at TEXT NOT NULL,            -- ISO-8601 UTC
  kind TEXT NOT NULL,          -- block | list_check | tamper | decommission
  app TEXT,
  domain TEXT,
  rule TEXT,
  matched_term TEXT,
  title TEXT,
  detail TEXT,
  prev_hash TEXT NOT NULL,
  hash TEXT NOT NULL
);
```

- `hash = SHA-256(prev_hash || id || at || kind || app || domain || rule ||
  matched_term || title || detail)` over canonical (empty-string-for-null)
  fields; `prev_hash` is the previous row's `hash` (genesis constant for the
  first row).
- A verifier walks the chain and fails on any gap, edit, or deletion.
- 90-day retention matches the existing `events` table policy, *except*
  `decommission` rows are never pruned.

### 4.6 List integrity

- SHA-256 checksums of all four list artifacts (pornstars.db, domains.db,
  categories.json, whitelist.txt) computed at load and re-verified every 2h
  by the daemon.
- For the two .db files, the published checksums live in the
  `screenguard-lists` data repo (see 7.2) and are verified at package build
  time; for the two in-repo files, checksums are computed from the committed
  copies at build time. All four are embedded in the package and verified at
  runtime.
- Mismatch → `tamper` event + persistent in-app banner. The in-memory lists
  (valid at load) keep serving decisions.
- Missing/corrupt files at load → filter disabled, `tamper` event, banner.
  Fail-visible, never fail-silent.

### 4.7 Settings — new "Filter" tab

A new tab in `settings_screen.dart` (NavigationRail + IndexedStack pattern,
alongside the existing General / Limits & Pomodoro / Diagnostics / Updates /
Data tabs):

- Enable/disable toggle (`filter_enabled` setting).
- List status: entry counts, `built_at` (from the `meta` tables), checksum
  OK/FAIL.
- Danger zone: **Decommission filtering on this machine**.

### 4.8 Decommission flow

The legitimate removal path — deliberate and loud:

1. Confirm dialog (typed confirmation).
2. Append a `decommission` row to the chain (never pruned).
3. Phase 2: final ntfy alert "ScreenGuard filter decommissioned on
   `<machine>` at `<time>`".
4. Disable the filter (service itself keeps running for screen-time features;
   removing the whole app is the OS-level uninstall, which the decommission
   event makes visible in the history).

Quiet-stopping the daemon is not a decommission: it produces a chain gap
(Phase 1, locally visible) and stopped heartbeats (Phase 2, partner-visible).

## 5. Phasing

### Phase 1 — local, tamper-evident (this spec's build scope)

1. `ListEngine` + matching test suite.
2. `TitleParser` + title-corpus tests.
3. Tracker integration + `SiteBlockedScreen` + `--site-blocked=` routing.
4. `filter_events` hash chain (Dart + C twin) + chain-verification test.
5. List integrity checksums + `screenguard-lists` data repo + build-time
   fetch/verify script.
6. Settings tab; systemd `Restart=always` + `WatchdogSec` wiring. The
   existing 5-min daemon heartbeat is a GUI-liveness ping and is too slow for
   a watchdog — add a dedicated frequent `sd_notify` keepalive (e.g. 30s tick
   with `WatchdogSec=60`).
7. README/docs section (portfolio-grade).

### Phase 2 — partner witness + fidelity upgrade (specified, not built now)

- ntfy (public ntfy.sh, unguessable per-machine topic names, configured in
  settings):
  - Heartbeat every 5min **only during active use** (logged in + unlocked +
    not idle — states the daemon already tracks). Machine off/locked/idle →
    no heartbeats expected → no false alarms.
  - Block alerts in real time; decommission alert.
  - No watcher service: the partner's standard ntfy app topic history is the
    witness. Stopped daemon mid-session → pings stop → visible on the phone.
- Daily 21:00 digest email (SMTP): block counts, last blocks, chain head
  hash, daemon-uptime-vs-active-use gap report.
- Browser companion extension (Chrome/Firefox) reporting the active tab URL
  + search queries to the daemon over D-Bus, feeding the same `ListEngine`
  as a higher-fidelity source alongside `TitleParser`.

## 6. Data flow

Per tick (3s, existing loop):

```
WindowInfo{app,title,pid}
  → browser? → TitleParser.parse(title) → {domain?, query?, titleText}
  → ListEngine.decide() → match?
      → minimize + SiteBlockedScreen + notification + filter_events row
  → no match → nothing
```

Periodic: checksum re-verify every 2h → `list_check`/`tamper` events.

Phase 2 adds: active-use heartbeat → ntfy; block/decommission → ntfy;
daily digest email.

## 7. Data & repo layout (portfolio)

Two public repos. Lists are curated offline — the filter's own block log and
daily digest drive additions — and only finished, normalized artifacts are
published.

1. **`screenguard-lists` (public, new)** — `pornstars.db`, `domains.db`,
   `CHECKSUMS` (SHA-256 of the two .db files). Updated after each list
   rebuild. Nothing else lives here.
2. **`ScreenGuard` fork (public)** — all code, plus the small human-curated
   files (`categories.json`, `whitelist.txt`, `domains.seed.txt`) committed
   in-repo so the tuning workflow is visible. These small files live *only*
   here (single source of truth); the data repo carries only the two big .db
   files. At package build time the .db files are fetched from the data repo,
   checksum-verified, and bundled into the .deb/rpm alongside the in-repo
   small files.

Runtime is fully offline: no network calls in Phase 1 at all; the only fetch
is build-time.

## 8. Failure modes

| Failure | Behavior |
|---|---|
| List files missing/corrupt at load | Filter disabled, `tamper` event, in-app banner. |
| Title unparseable | No decision, no log (expected common case). |
| Checksum mismatch at re-verify | `tamper` event + banner; in-memory lists keep serving. |
| Daemon killed | systemd `Restart=always` + `WatchdogSec` → back in seconds; gap visible in chain (P2: heartbeats stop). |
| ntfy unreachable (P2) | Drop + local chain row. Chain is source of truth. |
| On a blocked page when daemon restarts | First tick re-detects title → overlay returns. Nothing to replay. |

## 9. Hard constraints

- **C-port lockstep:** `src/store.c` `ensure_schema()` mirrors
  `lib/services/db.dart` exactly; `filter_events` is added to both, and any
  new API methods are mirrored in the C `policy`/`store` workers per the
  existing 1:1 pattern. The Dart daemon remains the working implementation
  through v1.5.
- **Licensing:** fork stays GPLv3 with upstream attribution intact; this
  feature is additive.
- **Purity:** `ListEngine` decision functions have no I/O, so the test suite
  stays fast and offline.
- **No runtime network in Phase 1.**

## 10. Testing

- Matching suite: `normalize`, `levenshtein` distances, pornstar
  exact/fuzzy/whitelist,
  all four category rules + allow cases, `decide` tree, list-loading
  validation (missing/empty/wrong-shape inputs raise).
- `TitleParser`: corpus of real formats — Firefox `Title — Site`, Chrome
  `Title - Site`, `query - Google Search`, Startpage, non-browser titles,
  adversarial titles (domain-looking text that isn't a domain).
- `decide` titleText path: category words in a page title block; clean
  titles allow; titleText is ignored when a query is present.
- `filter_events`: append + verify; tamper detection (edit/delete a middle
  row → verifier fails); decommission rows survive pruning.
- Integration: decide → block action with a fake window backend (pattern of
  existing `test/session_backend_test.dart`).
- Gate: `flutter analyze` + `flutter test` (per CONTRIBUTING.md).

## 11. Decisions log

| Decision | Choice | Rationale |
|---|---|---|
| URL source | Staged: titles now, browser extension later | Working pipeline immediately; extension is a fidelity upgrade, not a prerequisite. |
| Alerting | Staged: local now, ntfy later | Local value first; witness is what makes it non-cheat-able. |
| Non-cheat model | P1 tamper-evident locally; P2 out-of-band witness | A local-only service can always be quietly stopped; only a witness on the partner's side closes that. |
| Silence detection | None. Heartbeats only during active use. | Desktop off = not in use = not cheating. No watcher service needed. |
| Deployment | Per-machine clone, no 24/7 server | No DNS/proxy infrastructure; each machine is self-contained. |
| List distribution | Bundled in package; big .db files from public data repo at build time | Offline runtime; public repo stays a clean portfolio; checksums feed integrity feature. |
| Block action | "Site Blocked" kiosk overlay (reuse lockout path) | Consistent with existing enforcement; no escape hatch. |
