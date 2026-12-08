# Readable Block Reason — Design

## Summary

The Content Filter kiosk overlay (`SiteBlockedScreen`) shows the raw rule
identifier (e.g. `pornstar_exact`) in a chip. End users don't know what those
identifiers mean. Map each identifier to a human-readable label at the display
layer only, so the stable machine identifier is preserved in the database, CLI,
and event log.

## Scope

Display-only. The readable label appears **only** on the block-screen chip.
The raw `rule` string is unchanged everywhere else:

- `filter_events.rule` column (DB)
- `--filter-rule=` CLI argument
- `FilterResult.rule` from the matching engine
- all existing tests that assert on the raw identifier

## Rule identifiers and labels

The engine (`lib/services/filter/list_engine.dart`) produces these `rule`
values, plus a `filter` fallback in `lib/main.dart`:

| rule identifier          | readable label                     |
| ------------------------ | ---------------------------------- |
| `domain_block`           | Blocked domain                     |
| `pornstar_exact`         | Matched pornstar name              |
| `pornstar_fuzzy`         | Matched pornstar name (close match)|
| `category_explicit`      | Explicit content                   |
| `category_nudity_person` | Nudity content                     |
| `category_sexual_person` | Sexual content                     |
| `category_nudity_sexual` | Sexual content                     |
| `filter` / anything else | Content filter (fallback)          |

Unknown or unmapped identifiers fall back to `Content filter`.

## Changes

### `lib/screens/site_blocked_screen.dart`

Add a private const map and a private helper:

```dart
const Map<String, String> _ruleLabels = {
  'domain_block': 'Blocked domain',
  'pornstar_exact': 'Matched pornstar name',
  'pornstar_fuzzy': 'Matched pornstar name (close match)',
  'category_explicit': 'Explicit content',
  'category_nudity_person': 'Nudity content',
  'category_sexual_person': 'Sexual content',
  'category_nudity_sexual': 'Sexual content',
};

String _readableRule(String rule) => _ruleLabels[rule] ?? 'Content filter';
```

Change the chip call site from `label: Text(rule)` to
`label: Text(_readableRule(rule))`.

No other files change. `list_engine.dart`, `tracker.dart`, `main.dart`, and
`db.dart` are untouched.

### `test/site_blocked_screen_test.dart`

- Update the existing assertion `find.text('domain_block')` to
  `find.text('Blocked domain')`.
- Add a widget test that pumps `SiteBlockedScreen` with an unknown `rule`
  (e.g. `'mystery'`) and asserts `find.text('Content filter')` (the fallback).

## Non-goals

- No change to stored data, CLI, or engine.
- No i18n / localization.
- No other UI surfaces (diagnostics/reports) — out of scope per decision.

## Verification

- `flutter test test/site_blocked_screen_test.dart` passes.
- Full `flutter test` suite passes (no other test depends on the chip showing
  the raw identifier).
