# Content Filter Implementation Plan (Phase 1)

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a per-machine Content Filter to ScreenGuard that blocks known-bad domains and explicit search terms (title-based detection), enforced with the existing kiosk lockout, logged in a tamper-evident hash-chained table.

**Architecture:** A pure Dart `ListEngine` (matching core over two bundled read-only SQLite list files + category wordlist + whitelist) is fed by a `TitleParser` that extracts domain/query/title-text from the browser window title the daemon already captures every 3s. A `FilterService` orchestrator (load, integrity checksums, browser gating) is hooked into `Tracker.handle()`; on a match it minimizes the window, logs a chained `filter_events` row, and relaunches the kiosk overlay as a new `--site-blocked=` screen. The C store worker (`src/store.c`) mirrors the new table and write path per the existing lockstep pattern.

**Tech Stack:** Dart 3 / Flutter (existing), `sqlite3` (existing dep), `crypto` (new dep, SHA-256), C (store worker twin, sd-notify helper), systemd user units.

## Global Constraints

- Fork stays **GPLv3** with upstream attribution intact; this feature is additive.
- **C-port lockstep:** every schema change in `lib/services/db.dart` `init()` is mirrored verbatim in `src/store.c` `ensure_schema()`; every new storage write path is mirrored in the C worker and in `StoreWriteSink`.
- **No runtime network calls in Phase 1.** The only fetch in the whole feature is build-time (list download + checksum verify).
- **Purity:** `ListEngine` decision functions have no I/O.
- **Rule names are fixed** (they appear in the event log and Phase 2 alerts): `domain_block`, `pornstar_exact`, `pornstar_fuzzy`, `category_explicit`, `category_nudity_person`, `category_sexual_person`, `category_nudity_sexual`.
- Verification gate per task: `flutter analyze` (zero new issues) and `flutter test` (all pass). Tests are offline.
- Small curated list files live in-repo at `lists/` (committed). The two big `.db` files are **gitignored** and fetched at build time from the public `screenguard-lists` data repo.
- List files are installed to `/usr/share/screenguard/lists/` by the package.
- The filter is **disabled by default** (`filter_enabled` setting defaults to `'0'`).

---

### Task 1: ListEngine pure matching core

**Files:**
- Create: `lib/services/filter/list_engine.dart`
- Test: `test/list_engine_test.dart`

**Interfaces:**
- Consumes: nothing (pure).
- Produces: `FilterResult{bool blocked, String rule, String matchedTerm}`, `FilterResult.allow()`, top-level `String normalize(String)`, `int levenshtein(String, String)`, `FilterResult checkPornstar(String query, Set<String> pornstarSet, Set<String> whitelist)`, `FilterResult checkCategories(String query, Map<String, Set<String>> categories, Set<String> whitelist)`, `class FilterState{Set<String> pornstarSet; Map<String,Set<String>> categories; Set<String> domainSet; Set<String> whitelist; const FilterState({...}); FilterResult decide({String? domain, String? query, String? titleText})}`. Later tasks (3, 6, 7) call `FilterState.decide` and the check functions.

- [ ] **Step 1: Write the failing test**

Create `test/list_engine_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:screenguard/services/filter/list_engine.dart';

const cats = {
  'EXPLICIT': {'porn', 'xxx', 'hardcore'},
  'NUDITY': {'naked', 'nude', 'topless'},
  'PERSON': {'girl', 'woman', 'teen', 'man'},
  'SEXUAL_INTENT': {'sexy', 'hot', 'cute'},
};

void main() {
  group('normalize', () {
    test('strips non-alphanumerics and lowercases', () {
      expect(normalize('riley re id'), 'rileyreid');
      expect(normalize('Riley-Reid'), 'rileyreid');
      expect(normalize('riley  reid'), 'rileyreid');
      expect(normalize('A1 B2'), 'a1b2');
      expect(normalize(''), '');
    });
  });

  group('levenshtein', () {
    test('distances', () {
      expect(levenshtein('rileyreid', 'rileyreid'), 0);
      expect(levenshtein('rileireid', 'rileyreid'), 1); // deletion
      expect(levenshtein('rileyreed', 'rileyreid'), 1); // substitution
      expect(levenshtein('kitten', 'sitting'), 3);
      expect(levenshtein('', 'abc'), 3);
    });
  });

  group('checkPornstar', () {
    test('exact match', () {
      final r = checkPornstar('riley re id', {'rileyreid', 'jessicabang'}, {});
      expect(r.blocked, isTrue);
      expect(r.rule, 'pornstar_exact');
      expect(r.matchedTerm, 'rileyreid');
    });

    test('fuzzy match (distance 1)', () {
      final r = checkPornstar('rilei reid', {'rileyreid'}, {});
      expect(r.blocked, isTrue);
      expect(r.rule, 'pornstar_fuzzy');
      expect(r.matchedTerm, 'rileyreid');
    });

    test('no match', () {
      final r = checkPornstar('weather today', {'rileyreid'}, {});
      expect(r.blocked, isFalse);
      expect(r.rule, '');
      expect(r.matchedTerm, '');
    });

    test('whitelist short-circuits', () {
      final r = checkPornstar('naked eye', {'nakedeye'}, {'nakedeye'});
      expect(r.blocked, isFalse);
    });

    test('length prefilter skips far entries', () {
      final r = checkPornstar('a', {'rileyreid'}, {});
      expect(r.blocked, isFalse);
    });
  });

  group('checkCategories', () {
    test('explicit alone blocks', () {
      final r = checkCategories('porn', cats, {});
      expect(r.blocked, isTrue);
      expect(r.rule, 'category_explicit');
      expect(r.matchedTerm, 'porn');
    });

    test('nudity + person blocks', () {
      final r = checkCategories('naked girl', cats, {});
      expect(r.blocked, isTrue);
      expect(r.rule, 'category_nudity_person');
      expect(r.matchedTerm, 'girl+naked');
    });

    test('nudity alone allows', () {
      expect(checkCategories('naked eye', cats, {}).blocked, isFalse);
    });

    test('person alone allows', () {
      expect(checkCategories('girl', cats, {}).blocked, isFalse);
    });

    test('sexual + person blocks', () {
      final a = checkCategories('sexy girl', cats, {});
      final b = checkCategories('hot teen', cats, {});
      expect(a.rule, 'category_sexual_person');
      expect(b.matchedTerm, 'teen+hot');
    });

    test('sexual alone allows', () {
      expect(checkCategories('hot coffee', cats, {}).blocked, isFalse);
    });

    test('nudity + sexual blocks', () {
      final r = checkCategories('naked sexy', cats, {});
      expect(r.rule, 'category_nudity_sexual');
      expect(r.matchedTerm, 'naked+sexy');
    });

    test('whitelist short-circuits', () {
      expect(checkCategories('naked eye', cats, {'nakedeye'}).blocked, isFalse);
    });
  });

  group('FilterState.decide', () {
    FilterState state() => FilterState(
          pornstarSet: {'rileyreid'},
          categories: {
            'EXPLICIT': {'porn'},
            'NUDITY': {'naked'},
            'PERSON': {'girl'},
            'SEXUAL_INTENT': {'sexy'},
          },
          domainSet: {'pornhub.com'},
          whitelist: {'nakedeye'},
        );

    test('domain block wins', () {
      final r = state().decide(domain: 'pornhub.com');
      expect(r.blocked, isTrue);
      expect(r.rule, 'domain_block');
      expect(r.matchedTerm, 'pornhub.com');
    });

    test('query pornstar match', () {
      final r = state().decide(query: 'riley re id');
      expect(r.blocked, isTrue);
      expect(r.rule, 'pornstar_exact');
    });

    test('query category match', () {
      final r = state().decide(query: 'naked girl');
      expect(r.rule, 'category_nudity_person');
    });

    test('clean query allows', () {
      expect(state().decide(query: 'naked eye').blocked, isFalse);
    });

    test('nothing given allows', () {
      expect(state().decide().blocked, isFalse);
    });

    test('titleText runs categories only', () {
      expect(state().decide(titleText: 'naked girl photos').rule,
          'category_nudity_person');
      expect(state().decide(titleText: 'weekly report').blocked, isFalse);
    });

    test('query takes priority over titleText', () {
      expect(state().decide(query: 'weather', titleText: 'naked girl').blocked,
          isFalse);
    });
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/list_engine_test.dart`
Expected: FAIL — `package:screenguard/services/filter/list_engine.dart` doesn't exist (compilation error).

- [ ] **Step 3: Write the implementation**

Create `lib/services/filter/list_engine.dart`:

```dart
/// Pure content-filter matching core.
///
/// No I/O in the decision functions: [FilterState] is built by callers and
/// passed in. Everything here is synchronous and side-effect free so the
/// test suite stays fast and offline.

import 'dart:convert';
import 'dart:io';

import 'package:sqlite3/open.dart';
import 'package:sqlite3/sqlite3.dart';

import '../db.dart' show ensureSqliteLoaded;

class FilterResult {
  const FilterResult(this.blocked, this.rule, this.matchedTerm);
  const FilterResult.allow()
      : blocked = false,
        rule = '',
        matchedTerm = '';

  final bool blocked;
  final String rule;
  final String matchedTerm;
}

class FilterLoadException implements Exception {
  const FilterLoadException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Lowercase and strip everything that is not a-z or 0-9.
String normalize(String s) =>
    s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

/// Standard dynamic-programming Levenshtein edit distance.
int levenshtein(String a, String b) {
  if (a.length < b.length) {
    final t = a;
    a = b;
    b = t;
  }
  var previousRow = List<int>.generate(b.length + 1, (i) => i);
  for (var i = 0; i < a.length; i++) {
    final currentRow = <int>[i + 1];
    for (var j = 0; j < b.length; j++) {
      final insertions = previousRow[j + 1] + 1;
      final deletions = currentRow[j] + 1;
      final substitutions = previousRow[j] + (a[i] == b[j] ? 0 : 1);
      currentRow.add([insertions, deletions, substitutions]
          .reduce((x, y) => x < y ? x : y));
    }
    previousRow = currentRow;
  }
  return previousRow[b.length];
}

FilterResult checkPornstar(
    String query, Set<String> pornstarSet, Set<String> whitelist) {
  final norm = normalize(query);
  if (whitelist.contains(norm)) return const FilterResult.allow();
  if (pornstarSet.contains(norm)) {
    return FilterResult(true, 'pornstar_exact', norm);
  }
  for (final entry in pornstarSet) {
    if ((entry.length - norm.length).abs() > 2) continue;
    if (levenshtein(norm, entry) <= 1) {
      return FilterResult(true, 'pornstar_fuzzy', entry);
    }
  }
  return const FilterResult.allow();
}

String _joined(Iterable<String> a, Iterable<String> b) {
  final la = a.toList()..sort();
  final lb = b.toList()..sort();
  return [...la, ...lb].join('+');
}

FilterResult checkCategories(
    String query, Map<String, Set<String>> categories, Set<String> whitelist) {
  if (whitelist.contains(normalize(query))) return const FilterResult.allow();
  final tokens = query
      .toLowerCase()
      .allMatches(RegExp(r'[a-z0-9]+'))
      .map((m) => m.group(0)!)
      .toSet();
  final explicit = tokens.intersection(categories['EXPLICIT'] ?? const {});
  final nudity = tokens.intersection(categories['NUDITY'] ?? const {});
  final person = tokens.intersection(categories['PERSON'] ?? const {});
  final sexual = tokens.intersection(categories['SEXUAL_INTENT'] ?? const {});

  if (explicit.isNotEmpty) {
    return FilterResult(true, 'category_explicit', _joined(explicit, []));
  }
  if (nudity.isNotEmpty && person.isNotEmpty) {
    return FilterResult(true, 'category_nudity_person', _joined(person, nudity));
  }
  if (sexual.isNotEmpty && person.isNotEmpty) {
    return FilterResult(true, 'category_sexual_person', _joined(person, sexual));
  }
  if (nudity.isNotEmpty && sexual.isNotEmpty) {
    return FilterResult(true, 'category_nudity_sexual', _joined(nudity, sexual));
  }
  return const FilterResult.allow();
}

class FilterState {
  const FilterState({
    required this.pornstarSet,
    required this.categories,
    required this.domainSet,
    required this.whitelist,
  });

  final Set<String> pornstarSet;
  final Map<String, Set<String>> categories;
  final Set<String> domainSet;
  final Set<String> whitelist;

  /// Pure decision, in priority order:
  /// 1. domain in domainSet -> domain_block
  /// 2. query -> pornstar (exact + fuzzy) then categories
  /// 3. else titleText -> categories only (no pornstar fuzzy over free text)
  FilterResult decide({String? domain, String? query, String? titleText}) {
    if (domain != null && domainSet.contains(domain)) {
      return FilterResult(true, 'domain_block', domain);
    }
    if (query != null && query.isNotEmpty) {
      final p = checkPornstar(query, pornstarSet, whitelist);
      if (p.blocked) return p;
      final c = checkCategories(query, categories, whitelist);
      if (c.blocked) return c;
      return const FilterResult.allow();
    }
    if (titleText != null && titleText.isNotEmpty) {
      return checkCategories(titleText, categories, whitelist);
    }
    return const FilterResult.allow();
  }

  /// Load all list artifacts from [listsDir]. Throws [FilterLoadException]
  /// on missing/empty/malformed inputs. A missing whitelist.txt is tolerated
  /// (empty whitelist) — it is the least safety-critical artifact.
  static FilterState load({required String listsDir}) {
    ensureSqliteLoaded();
    final catsPath = File('$listsDir/categories.json');
    if (!catsPath.existsSync()) {
      throw FilterLoadException('missing list file: ${catsPath.path}');
    }
    final categoriesRaw =
        jsonDecode(catsPath.readAsStringSync()) as Map<String, dynamic>;
    const required = {'EXPLICIT', 'NUDITY', 'PERSON', 'SEXUAL_INTENT'};
    final missing = required.difference(categoriesRaw.keys.toSet());
    if (missing.isNotEmpty) {
      throw FilterLoadException('categories.json missing keys: $missing');
    }
    final categories = <String, Set<String>>{
      for (final e in categoriesRaw.entries)
        e.key: (e.value as List).map((d) => d as String).toSet(),
    };
    final wlPath = File('$listsDir/whitelist.txt');
    final whitelist = wlPath.existsSync()
        ? wlPath
            .readAsLinesSync()
            .map((l) => l.trim())
            .where((l) => l.isNotEmpty)
            .toSet()
        : <String>{};
    return FilterState(
      pornstarSet: _loadNameDb('$listsDir/pornstars.db', 'pornstars', 'name'),
      categories: categories,
      domainSet: _loadNameDb('$listsDir/domains.db', 'domains', 'domain'),
      whitelist: whitelist,
    );
  }

  static Set<String> _loadNameDb(String path, String table, String column) {
    final f = File(path);
    if (!f.existsSync()) {
      throw FilterLoadException('missing list file: $path');
    }
    final db = sqlite3.open(path, readOnly: true);
    try {
      final rows = db.select('SELECT $column FROM $table');
      final set = rows.map((r) => r[0] as String).toSet();
      if (set.isEmpty) {
        throw FilterLoadException('$table database contains no entries: $path');
      }
      return set;
    } on FilterLoadException {
      rethrow;
    } catch (_) {
      throw FilterLoadException('unable to read $table database: $path');
    } finally {
      db.dispose();
    }
  }
}
```

- [ ] **Step 4: Export the SQLite loader from db.dart**

In `lib/services/db.dart`, the loader `_ensureSqliteLoaded()` is private. Add a public wrapper directly below it (after the closing brace of `_ensureSqliteLoaded`, before `abstract class StorageWriteSink`):

```dart
/// Public wrapper so non-db services (the filter list loader) can install
/// the same dynamic-library fallback before opening SQLite.
void ensureSqliteLoaded() => _ensureSqliteLoaded();
```

- [ ] **Step 5: Run tests to verify they pass**

Run: `flutter test test/list_engine_test.dart`
Expected: all tests PASS.

- [ ] **Step 6: Run the analyzer**

Run: `flutter analyze`
Expected: no new issues.

- [ ] **Step 7: Commit**

```bash
git add lib/services/filter/list_engine.dart lib/services/db.dart test/list_engine_test.dart
git commit -m "feat(filter): pure matching core (normalize, levenshtein, pornstar, categories, decide)"
```

---

### Task 2: FilterState disk loading (list files)

**Files:**
- Test: `test/list_engine_load_test.dart`

**Interfaces:**
- Consumes: `FilterState.load({required String listsDir})`, `FilterLoadException` (Task 1).
- Produces: verified behavior of `FilterState.load` (relied on by `FilterService` in Task 6).

- [ ] **Step 1: Write the test (fixtures built in a temp dir)**

Create `test/list_engine_load_test.dart`:

```dart
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:screenguard/services/filter/list_engine.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  late Directory tmp;

  setUp(() => tmp = Directory.systemTemp.createTempSync('sg_lists'));

  tearDown(() {
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  void writeLists() {
    File('${tmp.path}/categories.json').writeAsStringSync(
        '{"EXPLICIT":["porn"],"NUDITY":["naked"],"PERSON":["girl"],"SEXUAL_INTENT":["sexy"]}');
    File('${tmp.path}/whitelist.txt').writeAsStringSync('nakedeye\n');

    final p = sqlite3.open('${tmp.path}/pornstars.db');
    p.execute(
        'CREATE TABLE pornstars (name TEXT NOT NULL PRIMARY KEY) WITHOUT ROWID');
    p.execute("INSERT INTO pornstars VALUES ('rileyreid')");
    p.dispose();

    final d = sqlite3.open('${tmp.path}/domains.db');
    d.execute(
        'CREATE TABLE domains (domain TEXT NOT NULL PRIMARY KEY) WITHOUT ROWID');
    d.execute("INSERT INTO domains VALUES ('bad.example')");
    d.dispose();
  }

  test('loads all four artifacts', () {
    writeLists();
    final s = FilterState.load(listsDir: tmp.path);
    expect(s.pornstarSet, {'rileyreid'});
    expect(s.domainSet, {'bad.example'});
    expect(s.whitelist, {'nakedeye'});
    expect(s.categories['EXPLICIT'], {'porn'});
  });

  test('missing categories.json raises', () {
    File('${tmp.path}/whitelist.txt').writeAsStringSync('');
    final p = sqlite3.open('${tmp.path}/pornstars.db');
    p.execute(
        'CREATE TABLE pornstars (name TEXT NOT NULL PRIMARY KEY) WITHOUT ROWID');
    p.execute("INSERT INTO pornstars VALUES ('x')");
    p.dispose();
    final d = sqlite3.open('${tmp.path}/domains.db');
    d.execute(
        'CREATE TABLE domains (domain TEXT NOT NULL PRIMARY KEY) WITHOUT ROWID');
    d.execute("INSERT INTO domains VALUES ('x.example')");
    d.dispose();
    expect(() => FilterState.load(listsDir: tmp.path),
        throwsA(isA<FilterLoadException>()));
  });

  test('categories.json missing a key raises', () {
    File('${tmp.path}/categories.json')
        .writeAsStringSync('{"EXPLICIT":["porn"]}');
    expect(() => FilterState.load(listsDir: tmp.path),
        throwsA(isA<FilterLoadException>()));
  });

  test('missing pornstars.db raises', () {
    File('${tmp.path}/categories.json').writeAsStringSync(
        '{"EXPLICIT":["porn"],"NUDITY":["naked"],"PERSON":["girl"],"SEXUAL_INTENT":["sexy"]}');
    final d = sqlite3.open('${tmp.path}/domains.db');
    d.execute(
        'CREATE TABLE domains (domain TEXT NOT NULL PRIMARY KEY) WITHOUT ROWID');
    d.execute("INSERT INTO domains VALUES ('x.example')");
    d.dispose();
    expect(() => FilterState.load(listsDir: tmp.path),
        throwsA(isA<FilterLoadException>()));
  });

  test('empty domains.db raises', () {
    File('${tmp.path}/categories.json').writeAsStringSync(
        '{"EXPLICIT":["porn"],"NUDITY":["naked"],"PERSON":["girl"],"SEXUAL_INTENT":["sexy"]}');
    final p = sqlite3.open('${tmp.path}/pornstars.db');
    p.execute(
        'CREATE TABLE pornstars (name TEXT NOT NULL PRIMARY KEY) WITHOUT ROWID');
    p.execute("INSERT INTO pornstars VALUES ('x')");
    p.dispose();
    final d = sqlite3.open('${tmp.path}/domains.db');
    d.execute(
        'CREATE TABLE domains (domain TEXT NOT NULL PRIMARY KEY) WITHOUT ROWID');
    d.dispose();
    expect(() => FilterState.load(listsDir: tmp.path),
        throwsA(isA<FilterLoadException>()));
  });

  test('missing whitelist.txt is tolerated as empty', () {
    writeLists();
    File('${tmp.path}/whitelist.txt').deleteSync();
    final s = FilterState.load(listsDir: tmp.path);
    expect(s.whitelist, isEmpty);
  });
}
```

- [ ] **Step 2: Run the test**

Run: `flutter test test/list_engine_load_test.dart`
Expected: PASS. (`FilterState.load` was implemented in Task 1; this task locks its behavior with real SQLite fixtures. If any case fails, fix `FilterState.load` in `lib/services/filter/list_engine.dart` until green.)

- [ ] **Step 3: Run the analyzer**

Run: `flutter analyze`
Expected: no new issues.

- [ ] **Step 4: Commit**

```bash
git add test/list_engine_load_test.dart
git commit -m "test(filter): lock FilterState.load behavior with real SQLite fixtures"
```

---

### Task 3: TitleParser

**Files:**
- Create: `lib/services/filter/title_parser.dart`
- Test: `test/title_parser_test.dart`

**Interfaces:**
- Consumes: nothing.
- Produces: `class ParsedTitle{String? domain; String? query; String titleText; const ParsedTitle({this.domain, this.query, required this.titleText})}`, `class TitleParser{const TitleParser(); ParsedTitle parse(String title)}`. Task 6 calls `const TitleParser().parse(title)`.

- [ ] **Step 1: Write the failing test**

Create `test/title_parser_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:screenguard/services/filter/title_parser.dart';

void main() {
  final p = const TitleParser();

  group('browser suffix stripping', () {
    test('firefox suffix', () {
      final r = p.parse('Example Domain — Mozilla Firefox');
      expect(r.titleText, 'Example Domain');
      expect(r.query, isNull);
    });

    test('chrome suffix', () {
      expect(p.parse('Example Domain - Google Chrome').titleText,
          'Example Domain');
    });

    test('librewolf suffix', () {
      expect(p.parse('Example Domain - LibreWolf').titleText, 'Example Domain');
    });
  });

  group('search query extraction', () {
    test('google search title yields query', () {
      final r = p.parse('riley re id - Google Search');
      expect(r.query, 'riley re id');
    });

    test('google search with browser suffix', () {
      final r = p.parse('naked girl - Google Search - Google Chrome');
      expect(r.query, 'naked girl');
    });

    test('startpage search title yields query', () {
      expect(p.parse('naked girl - Startpage').query, 'naked girl');
    });

    test('query is trimmed', () {
      expect(p.parse('  hot teen  - Google Search').query, 'hot teen');
    });
  });

  group('domain extraction', () {
    test('domain in title', () {
      expect(p.parse('Welcome — bad.example').domain, 'bad.example');
    });

    test('subdomain in title', () {
      expect(p.parse('Shop | sub.bad.example - Mozilla Firefox').domain,
          'sub.bad.example');
    });

    test('no domain', () {
      expect(p.parse('Weekly Report — Mozilla Firefox').domain, isNull);
    });

    test('file-extension lookalikes rejected', () {
      expect(p.parse('Download report-2024.pdf now').domain, isNull);
      expect(p.parse('See photo.png attached').domain, isNull);
    });

    test('version numbers rejected', () {
      expect(p.parse('Update 1.2.3 available').domain, isNull);
    });
  });

  group('titleText always present', () {
    test('plain title', () {
      expect(p.parse('hello world').titleText, 'hello world');
    });

    test('search title keeps full text', () {
      expect(p.parse('naked girl - Google Search').titleText,
          'naked girl - Google Search');
    });
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/title_parser_test.dart`
Expected: FAIL — file doesn't exist.

- [ ] **Step 3: Write the implementation**

Create `lib/services/filter/title_parser.dart`:

```dart
/// Turns a browser window title into filter decision inputs.
///
/// The daemon only sees window titles (no URL API on Wayland/X11), so this
/// is a heuristic: it extracts a domain when the title carries one, a search
/// query from search-engine title formats, and always returns the cleaned
/// title text for category-word matching.

class ParsedTitle {
  const ParsedTitle({this.domain, this.query, required this.titleText});

  final String? domain;
  final String? query;
  final String titleText;
}

class TitleParser {
  const TitleParser();

  static final List<RegExp> _suffixes = [
    RegExp(r'\s+[—–-]+\s+Mozilla Firefox$'),
    RegExp(r'\s+-\s+Google Chrome$'),
    RegExp(r'\s+-\s+Chromium$'),
    RegExp(r'\s+-\s+Brave$'),
    RegExp(r'\s+-\s+Vivaldi$'),
    RegExp(r'\s+-\s+Opera$'),
    RegExp(r'\s+-\s+LibreWolf$'),
    RegExp(r'\s+-\s+Waterfox$'),
  ];

  static final RegExp _googleSearch = RegExp(r'^(.*)\s+-\s+Google Search$');
  static final RegExp _startpageSearch = RegExp(r'^(.*)\s+-\s+Startpage$');

  static final RegExp _domain = RegExp(
      r'\b([a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?'
      r'\.[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?'
      r'(?:\.[a-z]{2,})+)\b',
      caseSensitive: false);

  /// Domain candidates ending in these are file names, not sites.
  static const Set<String> _fileTlds = {
    'pdf', 'png', 'jpg', 'jpeg', 'gif', 'svg', 'webp',
    'html', 'htm', 'css', 'js', 'txt', 'md',
    'zip', 'tar', 'gz', 'mp4', 'mp3', 'ogg',
    'doc', 'docx', 'xls', 'xlsx', 'ppt', 'pptx',
  };

  ParsedTitle parse(String title) {
    var text = title.trim();
    for (final s in _suffixes) {
      text = text.replaceFirst(s, '');
    }
    text = text.trim();

    String? query;
    final m =
        _googleSearch.firstMatch(text) ?? _startpageSearch.firstMatch(text);
    if (m != null) {
      final q = m.group(1)!.trim();
      if (q.isNotEmpty) query = q;
    }

    String? domain;
    final dm = _domain.firstMatch(text);
    if (dm != null) {
      final candidate = dm.group(1)!.toLowerCase();
      final tld = candidate.split('.').last;
      if (!_fileTlds.contains(tld)) domain = candidate;
    }

    return ParsedTitle(domain: domain, query: query, titleText: text);
  }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `flutter test test/title_parser_test.dart`
Expected: all PASS.

- [ ] **Step 5: Run the analyzer**

Run: `flutter analyze`
Expected: no new issues.

- [ ] **Step 6: Commit**

```bash
git add lib/services/filter/title_parser.dart test/title_parser_test.dart
git commit -m "feat(filter): TitleParser extracts domain/query/titleText from window titles"
```

---

### Task 4: Hash-chained filter_events (Dart side)

**Files:**
- Modify: `pubspec.yaml` (add `crypto`)
- Create: `lib/services/filter/filter_events.dart`
- Modify: `lib/services/db.dart` (table in `init()`, `recordFilterEvent`, `filterEvents`, `isFilterEnabled`/`setFilterEnabled`, prune, `StorageWriteSink` interface)
- Test: `test/filter_events_test.dart`

**Interfaces:**
- Consumes: `DatabaseService` (Task 1's `ensureSqliteLoaded` already exported).
- Produces:
  - `FilterEventHasher.genesisHash` (const String, 64 zeros), `String FilterEventHasher.compute({required String prevHash, required int id, required String at, required String kind, String? app, String? domain, String? rule, String? matchedTerm, String? title, String? detail})`
  - `int? verifyChain(List<Map<String, Object?>> rows)` — id of first broken row or null
  - `void DatabaseService.recordFilterEvent(String kind, {String? app, String? domain, String? rule, String? matchedTerm, String? title, String? detail})`
  - `List<Map<String, Object?>> DatabaseService.filterEvents()` (ordered by id)
  - `bool DatabaseService.isFilterEnabled()`, `void DatabaseService.setFilterEnabled(bool)`
  - `StorageWriteSink.recordFilterEvent(...)` (same signature)

- [ ] **Step 1: Add the crypto dependency**

In `pubspec.yaml`, under `dependencies:` (after the `sqlite3` line), add:

```yaml
  crypto: ^3.0.3
```

Run: `flutter pub get`
Expected: resolves cleanly.

- [ ] **Step 2: Write the failing test**

Create `test/filter_events_test.dart`:

```dart
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:screenguard/services/db.dart';
import 'package:screenguard/services/filter/filter_events.dart';

void main() {
  late Directory tmp;
  late DatabaseService db;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('sg_filter_events');
    db = DatabaseService();
    db.init(path: '${tmp.path}/usage.db');
  });

  tearDown(() {
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('first row chains from genesis', () {
    db.recordFilterEvent('block', app: 'firefox', rule: 'domain_block');
    final rows = db.filterEvents();
    expect(rows, hasLength(1));
    expect(rows.first['prev_hash'], FilterEventHasher.genesisHash);
    expect(rows.first['hash'], isNotEmpty);
  });

  test('second row chains from first', () {
    db.recordFilterEvent('block', app: 'firefox', rule: 'domain_block');
    db.recordFilterEvent('block', app: 'chromium', rule: 'pornstar_exact');
    final rows = db.filterEvents();
    expect(rows[1]['prev_hash'], rows[0]['hash']);
  });

  test('intact chain verifies', () {
    db.recordFilterEvent('block', app: 'firefox', rule: 'domain_block');
    db.recordFilterEvent('list_check');
    db.recordFilterEvent('decommission');
    expect(verifyChain(db.filterEvents()), isNull);
  });

  test('edited middle row is detected', () {
    db.recordFilterEvent('block', app: 'firefox', rule: 'domain_block');
    db.recordFilterEvent('block', app: 'chromium', rule: 'pornstar_exact');
    db.recordFilterEvent('block', app: 'firefox', rule: 'category_explicit');
    final rows = db.filterEvents();
    final middle = rows[1];
    middle['rule'] = 'domain_block'; // simulate tampering
    expect(verifyChain(rows), isNotNull);
  });

  test('deleted row is detected', () {
    db.recordFilterEvent('block', app: 'firefox', rule: 'domain_block');
    db.recordFilterEvent('block', app: 'chromium', rule: 'pornstar_exact');
    db.recordFilterEvent('block', app: 'firefox', rule: 'category_explicit');
    final rows = db.filterEvents()..removeAt(1);
    expect(verifyChain(rows), isNotNull);
  });

  test('filter_enabled setting defaults off', () {
    expect(db.isFilterEnabled(), isFalse);
    db.setFilterEnabled(true);
    expect(db.isFilterEnabled(), isTrue);
    db.setFilterEnabled(false);
    expect(db.isFilterEnabled(), isFalse);
  });
}
```

- [ ] **Step 3: Run test to verify it fails**

Run: `flutter test test/filter_events_test.dart`
Expected: FAIL — `filter_events.dart` missing, `recordFilterEvent` undefined.

- [ ] **Step 4: Write the chain implementation**

Create `lib/services/filter/filter_events.dart`:

```dart
/// Hash chain over the `filter_events` table.
///
/// Each row carries the previous row's hash; a verifier walking the table
/// fails on any gap, edit, or deletion. This is the tamper-evidence core of
/// the Content Filter: quiet tampering with history is detectable.

import 'dart:convert';

import 'package:crypto/crypto.dart';

class FilterEventHasher {
  FilterEventHasher._();

  static const String genesisHash =
      '0000000000000000000000000000000000000000000000000000000000000000';

  static String compute({
    required String prevHash,
    required int id,
    required String at,
    required String kind,
    String? app,
    String? domain,
    String? rule,
    String? matchedTerm,
    String? title,
    String? detail,
  }) {
    final payload = [
      prevHash,
      id.toString(),
      at,
      kind,
      app ?? '',
      domain ?? '',
      rule ?? '',
      matchedTerm ?? '',
      title ?? '',
      detail ?? '',
    ].join('|');
    return sha256.convert(utf8.encode(payload)).toString();
  }
}

/// Returns the id of the first broken row, or null when the chain is intact.
int? verifyChain(List<Map<String, Object?>> rows) {
  var prev = FilterEventHasher.genesisHash;
  for (final row in rows) {
    final id = row['id'] as int;
    final at = row['at'] as String;
    final kind = row['kind'] as String;
    final rowPrev = row['prev_hash'] as String;
    final hash = row['hash'] as String;
    if (rowPrev != prev) return id;
    final expected = FilterEventHasher.compute(
      prevHash: prev,
      id: id,
      at: at,
      kind: kind,
      app: row['app'] as String?,
      domain: row['domain'] as String?,
      rule: row['rule'] as String?,
      matchedTerm: row['matched_term'] as String?,
      title: row['title'] as String?,
      detail: row['detail'] as String?,
    );
    if (expected != hash) return id;
    prev = hash;
  }
  return null;
}
```

- [ ] **Step 5: Add the table + methods to DatabaseService**

In `lib/services/db.dart`:

(a) Add the import at the top (with the other imports):

```dart
import 'package:screenguard/services/filter/filter_events.dart';
```

(b) In `init()`, after the line `db.execute('CREATE INDEX IF NOT EXISTS idx_events_kind_at ON events(kind, at);');`, add:

```dart
    db.execute('''
      CREATE TABLE IF NOT EXISTS filter_events (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        at TEXT NOT NULL,
        kind TEXT NOT NULL,
        app TEXT,
        domain TEXT,
        rule TEXT,
        matched_term TEXT,
        title TEXT,
        detail TEXT,
        prev_hash TEXT NOT NULL,
        hash TEXT NOT NULL
      );
    ''');
    db.execute(
        'CREATE INDEX IF NOT EXISTS idx_filter_events_at ON filter_events(at);');
```

(c) At the end of `init()`, after the `_pruneEvents(keepDays: eventRetentionDays);` line, add:

```dart
    _pruneFilterEvents();
```

(d) In the `StorageWriteSink` abstract class, next to `recordEvent`, add:

```dart
  void recordFilterEvent(String kind,
      {String? app,
      String? domain,
      String? rule,
      String? matchedTerm,
      String? title,
      String? detail});
```

(e) After the `recordEvent` method, add:

```dart
  /// Append one hash-chained filter event. [kind] is one of:
  /// block | list_check | tamper | decommission.
  void recordFilterEvent(
    String kind, {
    String? app,
    String? domain,
    String? rule,
    String? matchedTerm,
    String? title,
    String? detail,
  }) {
    final sink = writeSink;
    if (sink != null) {
      sink.recordFilterEvent(kind,
          app: app,
          domain: domain,
          rule: rule,
          matchedTerm: matchedTerm,
          title: title,
          detail: detail);
      return;
    }
    try {
      final at = DateTime.now().toUtc().toIso8601String();
      final row = db
          .select('SELECT id, hash FROM filter_events ORDER BY id DESC LIMIT 1');
      final prevHash =
          row.isEmpty ? FilterEventHasher.genesisHash : row.first['hash'] as String;
      final id = db
              .select('SELECT COALESCE(MAX(id), 0) + 1 AS n FROM filter_events')
              .first['n'] as int;
      final hash = FilterEventHasher.compute(
        prevHash: prevHash,
        id: id,
        at: at,
        kind: kind,
        app: app,
        domain: domain,
        rule: rule,
        matchedTerm: matchedTerm,
        title: title,
        detail: detail,
      );
      db.execute(
        'INSERT INTO filter_events '
        '(at, kind, app, domain, rule, matched_term, title, detail, prev_hash, hash) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
        [at, kind, app, domain, rule, matchedTerm, title, detail, prevHash, hash],
      );
    } catch (_) {
      // Best-effort like recordEvent: a lost diagnostic row must never break
      // tracking. (A lost row breaks the chain, which is itself the signal.)
    }
  }

  /// All chained rows, oldest first.
  List<Map<String, Object?>> filterEvents() {
    return db
        .select('SELECT * FROM filter_events ORDER BY id ASC')
        .map((r) => Map<String, Object?>.from(r))
        .toList();
  }

  /// 90-day retention like `events`, except decommission rows are permanent.
  void _pruneFilterEvents() {
    final cutoff = DateTime.now()
        .toUtc()
        .subtract(const Duration(days: 90))
        .toIso8601String();
    db.execute(
        "DELETE FROM filter_events WHERE at < ? AND kind != 'decommission';",
        [cutoff]);
  }

  bool isFilterEnabled() {
    return getSetting('filter_enabled', defaultValue: '0') == '1';
  }

  void setFilterEnabled(bool enabled) {
    setSetting('filter_enabled', enabled ? '1' : '0');
  }
```

- [ ] **Step 6: Run tests to verify they pass**

Run: `flutter test test/filter_events_test.dart`
Expected: all PASS.

Note: `StoreWriteSink` (Task 5) now fails to compile until it implements the new interface method — that is expected and resolved in Task 5. If `flutter analyze` reports it before Task 5 lands, that is the only permitted new issue.

- [ ] **Step 7: Run the full suite**

Run: `flutter test`
Expected: all prior tests still pass.

- [ ] **Step 8: Commit**

```bash
git add pubspec.yaml pubspec.lock lib/services/filter/filter_events.dart lib/services/db.dart test/filter_events_test.dart
git commit -m "feat(filter): hash-chained filter_events table + integrity verifier"
```

---

### Task 5: C store twin + write sink

**Files:**
- Modify: `src/store.c` (`ensure_schema` + `storage_record_filter_event` + SHA-256 helper + routing)
- Modify: `lib/services/store_backend.dart` (`StoreWriteSink.recordFilterEvent`)
- Modify: `lib/api/dispatch.dart` (`storage.recordFilterEvent` case)
- Test: `test/store_filter_event_test.dart`

**Interfaces:**
- Consumes: `StorageWriteSink.recordFilterEvent` (Task 4), wire format `request <domain> <method> <json>` → `ok <json> | err <reason>`.
- Produces: C worker accepts `storage.recordFilterEvent` with args `{kind, app, domain, rule, matchedTerm, title, detail}` and writes a chained row hash-identical to the Dart side; `StoreWriteSink` forwards it over the socket.

- [ ] **Step 1: Add the table to the C schema**

In `src/store.c` `ensure_schema()`, inside the `exec_sql(...)` string, after the `events` table definition (after the `");"` closing events, before the `CREATE INDEX` lines), insert:

```c
        "CREATE TABLE IF NOT EXISTS filter_events ("
        "  id INTEGER PRIMARY KEY AUTOINCREMENT,"
        "  at TEXT NOT NULL,"
        "  kind TEXT NOT NULL,"
        "  app TEXT,"
        "  domain TEXT,"
        "  rule TEXT,"
        "  matched_term TEXT,"
        "  title TEXT,"
        "  detail TEXT,"
        "  prev_hash TEXT NOT NULL,"
        "  hash TEXT NOT NULL"
        ");"
        "CREATE INDEX IF NOT EXISTS idx_filter_events_at ON filter_events(at);"
```

- [ ] **Step 2: Add the SHA-256 helper**

`store.c` is stdlib-only (no OpenSSL on the target). Add this compact SHA-256 at the end of `src/store.c`, before `main`:

```c
/* ------------------------------------------------------------------ sha256
 * Compact SHA-256, no dependencies. Used only for the filter_events chain.
 * Output is 64 lowercase hex chars. MUST stay byte-identical to Dart's
 * FilterEventHasher.compute (same field order, '|' separator,
 * empty-string-for-null) or tamper evidence silently breaks.
 */
#include <stdint.h>

typedef struct {
    uint32_t h[8];
    uint64_t bitlen;
    unsigned char buf[64];
    size_t buflen;
} sha256_ctx;

static uint32_t rotr32(uint32_t x, int n) { return (x >> n) | (x << (32 - n)); }

static void sha256_transform(sha256_ctx *c, const unsigned char *p) {
    static const uint32_t K[64] = {
        0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5,0x3956c25b,0x59f111f1,
        0x923f82a4,0xab1c5ed5,0xd807aa98,0x12835b01,0x243185be,0x550c7dc3,
        0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174,0xe49b69c1,0xefbe4786,
        0x0fc19dc6,0x240ca1cc,0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da,
        0x983e5152,0xa831c66d,0xb00327c8,0xbf597fc7,0xc6e00bf3,0xd5a79147,
        0x06ca6351,0x14292967,0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13,
        0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85,0xa2bfe8a1,0xa81a664b,
        0xc24b8b70,0xc76c51a3,0xd192e819,0xd6990624,0xf40e3585,0x106aa070,
        0x19a4c116,0x1e376c08,0x2748774c,0x34b0bcb5,0x391c0cb3,0x4ed8aa4a,
        0x5b9cca4f,0x682e6ff3,0x748f82ee,0x78a5636f,0x84c87814,0x8cc70208,
        0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2};
    uint32_t w[64], v[8];
    int i;
    for (i = 0; i < 16; i++)
        w[i] = (uint32_t)p[i * 4] << 24 | (uint32_t)p[i * 4 + 1] << 16 |
               (uint32_t)p[i * 4 + 2] << 8 | (uint32_t)p[i * 4 + 3];
    for (; i < 64; i++) {
        uint32_t s0 = rotr32(w[i - 15], 7) ^ rotr32(w[i - 15], 18) ^ (w[i - 15] >> 3);
        uint32_t s1 = rotr32(w[i - 2], 17) ^ rotr32(w[i - 2], 19) ^ (w[i - 2] >> 10);
        w[i] = w[i - 16] + s0 + w[i - 7] + s1;
    }
    for (i = 0; i < 8; i++) v[i] = c->h[i];
    for (i = 0; i < 64; i++) {
        uint32_t S1 = rotr32(v[4], 6) ^ rotr32(v[4], 11) ^ rotr32(v[4], 25);
        uint32_t ch = (v[4] & v[5]) ^ (~v[4] & v[6]);
        uint32_t t1 = v[7] + S1 + ch + K[i] + w[i];
        uint32_t S0 = rotr32(v[0], 2) ^ rotr32(v[0], 13) ^ rotr32(v[0], 22);
        uint32_t maj = (v[0] & v[1]) ^ (v[0] & v[2]) ^ (v[1] & v[2]);
        uint32_t t2 = S0 + maj;
        v[7] = v[6]; v[6] = v[5]; v[5] = v[4]; v[4] = v[3] + t1;
        v[3] = v[2]; v[2] = v[1]; v[1] = v[0]; v[0] = t1 + t2;
    }
    for (i = 0; i < 8; i++) c->h[i] += v[i];
}

static void sha256_ctx_init(sha256_ctx *c) {
    c->h[0] = 0x6a09e667; c->h[1] = 0xbb67ae85; c->h[2] = 0x3c6ef372;
    c->h[3] = 0xa54ff53a; c->h[4] = 0x510e527f; c->h[5] = 0x9b05688c;
    c->h[6] = 0x1f83d9ab; c->h[7] = 0x5be0cd19;
    c->bitlen = 0;
    c->buflen = 0;
}

static void sha256_ctx_update(sha256_ctx *c, const unsigned char *p, size_t n) {
    c->bitlen += (uint64_t)n * 8;
    while (n > 0) {
        size_t take = 64 - c->buflen;
        if (take > n) take = n;
        memcpy(c->buf + c->buflen, p, take);
        c->buflen += take;
        p += take;
        n -= take;
        if (c->buflen == 64) {
            sha256_transform(c, c->buf);
            c->buflen = 0;
        }
    }
}

static void sha256_ctx_final(sha256_ctx *c, unsigned char out[32]) {
    uint64_t bits = c->bitlen;
    unsigned char pad = 0x80;
    sha256_ctx_update(c, &pad, 1);
    unsigned char z = 0;
    while (c->buflen != 56) sha256_ctx_update(c, &z, 1);
    unsigned char lenb[8];
    int i;
    for (i = 0; i < 8; i++) lenb[i] = (unsigned char)(bits >> (56 - i * 8));
    sha256_ctx_update(c, lenb, 8);
    for (i = 0; i < 8; i++) {
        out[i * 4] = (unsigned char)(c->h[i] >> 24);
        out[i * 4 + 1] = (unsigned char)(c->h[i] >> 16);
        out[i * 4 + 2] = (unsigned char)(c->h[i] >> 8);
        out[i * 4 + 3] = (unsigned char)(c->h[i]);
    }
}

static void sha256_hex(const unsigned char *in, size_t n, char out[65]) {
    sha256_ctx c;
    unsigned char d[32];
    static const char hexd[] = "0123456789abcdef";
    int i;
    sha256_ctx_init(&c);
    sha256_ctx_update(&c, in, n);
    sha256_ctx_final(&c, d);
    for (i = 0; i < 32; i++) {
        out[i * 2] = hexd[d[i] >> 4];
        out[i * 2 + 1] = hexd[d[i] & 15];
    }
    out[64] = 0;
}
```

Also ensure `#include <stdint.h>` and `#include <time.h>` are present with the other includes at the top (add if missing).

- [ ] **Step 3: Add the C write handler**

In `src/store.c`, after `storage_record_event` (after its closing brace), add:

```c
/* Hash-chained filter event. Payload format MUST match Dart's
 * FilterEventHasher.compute exactly (see sha256_hex note). */
static int storage_record_filter_event(int fd, const jobject *a) {
    char kind[MAX_STRING];
    if (json_get_str(a, "kind", kind, sizeof kind) != 0)
        return miss(fd, "kind");

    char app[MAX_STRING], domain[MAX_STRING], rule[MAX_STRING];
    char matched[MAX_STRING], title[MAX_STRING], detail[MAX_STRING];
    (void)json_get_str(a, "app", app, sizeof app);
    (void)json_get_str(a, "domain", domain, sizeof domain);
    (void)json_get_str(a, "rule", rule, sizeof rule);
    (void)json_get_str(a, "matchedTerm", matched, sizeof matched);
    (void)json_get_str(a, "title", title, sizeof title);
    (void)json_get_str(a, "detail", detail, sizeof detail);
    int has_app = json_get_str(a, "app", app, sizeof app) == 0;
    int has_domain = json_get_str(a, "domain", domain, sizeof domain) == 0;
    int has_rule = json_get_str(a, "rule", rule, sizeof rule) == 0;
    int has_matched = json_get_str(a, "matchedTerm", matched, sizeof matched) == 0;
    int has_title = json_get_str(a, "title", title, sizeof title) == 0;
    int has_detail = json_get_str(a, "detail", detail, sizeof detail) == 0;

    char at[40];
    time_t t = time(NULL);
    struct tm tmv;
    gmtime_r(&t, &tmv);
    strftime(at, sizeof at, "%Y-%m-%dT%H:%M:%SZ", &tmv);

    char prev[65];
    {
        sqlite3_stmt *st = NULL;
        if (db_prepare("SELECT hash FROM filter_events ORDER BY id DESC LIMIT 1",
                       &st) == 0 && sqlite3_step(st) == SQLITE_ROW)
            snprintf(prev, sizeof prev, "%s",
                     (const char *)sqlite3_column_text(st, 0));
        else
            snprintf(prev, sizeof prev,
                     "0000000000000000000000000000000000000000000000000000000000000000");
        if (st) sqlite3_finalize(st);
    }

    long long id = 0;
    {
        sqlite3_stmt *st = NULL;
        if (db_prepare("SELECT COALESCE(MAX(id), 0) + 1 FROM filter_events",
                       &st) == 0 && sqlite3_step(st) == SQLITE_ROW)
            id = sqlite3_column_int64(st, 0);
        if (st) sqlite3_finalize(st);
    }

    char hash[65];
    {
        char payload[4096];
        snprintf(payload, sizeof payload,
                 "%s|%lld|%s|%s|%s|%s|%s|%s|%s|%s",
                 prev, id, at, kind,
                 has_app ? app : "",
                 has_domain ? domain : "",
                 has_rule ? rule : "",
                 has_matched ? matched : "",
                 has_title ? title : "",
                 has_detail ? detail : "");
        sha256_hex((const unsigned char *)payload, strlen(payload), hash);
    }

    sqlite3_stmt *st = NULL;
    if (db_prepare("INSERT INTO filter_events "
                   "(at, kind, app, domain, rule, matched_term, title, detail, "
                   " prev_hash, hash) VALUES (?,?,?,?,?,?,?,?,?,?)", &st) == 0) {
        sqlite3_bind_text(st, 1, at, -1, SQLITE_TRANSIENT);
        sqlite3_bind_text(st, 2, kind, -1, SQLITE_TRANSIENT);
        bind_text_or_null(st, 3, a, "app");
        bind_text_or_null(st, 4, a, "domain");
        bind_text_or_null(st, 5, a, "rule");
        bind_text_or_null(st, 6, a, "matchedTerm");
        bind_text_or_null(st, 7, a, "title");
        bind_text_or_null(st, 8, a, "detail");
        sqlite3_bind_text(st, 9, prev, -1, SQLITE_TRANSIENT);
        sqlite3_bind_text(st, 10, hash, -1, SQLITE_TRANSIENT);
        if (sqlite3_step(st) == SQLITE_DONE) g_writes++;
        sqlite3_finalize(st);
    }
    reply(fd, "ok null");
    return 0;
}
```

**Contract note:** `json_get_str` returns 0 when the key is present. If the existing helper's contract differs (check its definition at the top of `src/store.c`), adapt the `has_*` detection so the payload uses `""` for absent fields — the Dart side hashes `app ?? ''` etc.

- [ ] **Step 4: Route the new method**

In `src/store.c` `serve_storage`, after the `recordEvent` branch, add:

```c
    } else if (!strcmp(method, "recordFilterEvent")) {
        storage_record_filter_event(fd, &args);
```

- [ ] **Step 5: Implement the Dart sink side**

In `lib/services/store_backend.dart`, add to `StoreWriteSink` (after `recordEvent`):

```dart
  @override
  void recordFilterEvent(
    String kind, {
    String? app,
    String? domain,
    String? rule,
    String? matchedTerm,
    String? title,
    String? detail,
  }) {
    try {
      _transport.call('storage', 'recordFilterEvent', {
        'kind': kind,
        'app': app,
        'domain': domain,
        'rule': rule,
        'matchedTerm': matchedTerm,
        'title': title,
        'detail': detail,
      });
      _noteSuccess();
    } on TransportException catch (e) {
      _noteFailure('recordFilterEvent($kind)', e);
    }
  }
```

In `lib/api/dispatch.dart` `_storage`, after the `recordEvent` case, add:

```dart
      case 'recordFilterEvent':
        db.recordFilterEvent(_rs(args, 'kind'),
            app: _ns(args['app']),
            domain: _ns(args['domain']),
            rule: _ns(args['rule']),
            matchedTerm: _ns(args['matchedTerm']),
            title: _ns(args['title']),
            detail: _ns(args['detail']));
        return null;
```

- [ ] **Step 6: Write the integration test (Dart ↔ C wire contract)**

Create `test/store_filter_event_test.dart`, following the compile-and-run pattern of `test/session_backend_test.dart`:

```dart
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:screenguard/api/transport.dart';
import 'package:screenguard/services/db.dart';
import 'package:screenguard/services/filter/filter_events.dart';
import 'package:screenguard/services/store_backend.dart';

String? _findCompiler() {
  for (final c in ['cc', 'gcc', 'clang']) {
    try {
      final r = Process.runSync(c, ['--version']);
      if (r.exitCode == 0) return c;
    } catch (_) {}
  }
  return null;
}

void main() {
  final compiler = _findCompiler();

  late Directory tmp;
  late String socketPath;
  late String binary;
  late String dbPath;
  late Process worker;

  group('digiwelld-store filter_events',
      skip: compiler == null ? 'no C compiler' : null, () {
    setUpAll(() async {
      tmp = Directory.systemTemp.createTempSync('sg_store_filter');
      socketPath = '${tmp.path}/store.sock';
      binary = '${tmp.path}/digiwelld-store';
      dbPath = '${tmp.path}/usage.db';
      final build = Process.runSync(compiler!, [
        '-O2', '-Wall', '-Wextra', '-std=c99',
        '-o', binary,
        '${Directory.current.path}/src/store.c',
      ]);
      expect(build.exitCode, 0,
          reason: 'cc failed:\n${build.stdout}\n${build.stderr}');
      worker =
          await Process.start(binary, ['--runtime', tmp.path, '--db', dbPath]);
      worker.stdout.drain<void>();
      worker.stderr.drain<void>();
      for (var i = 0; i < 50 && !File(socketPath).existsSync(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(File(socketPath).existsSync(), isTrue);
    });

    tearDownAll(() {
      worker.kill(ProcessSignal.sigterm);
      try {
        tmp.deleteSync(recursive: true);
      } catch (_) {}
    });

    test('schema has filter_events and rows chain across the wire', () async {
      final t = BrokerTransport(socketPath: socketPath);
      t.call('storage', 'init', const {});
      final sink = StoreWriteSink(t);
      sink.recordFilterEvent('block',
          app: 'firefox', domain: 'bad.example', rule: 'domain_block');
      sink.recordFilterEvent('block',
          app: 'chromium', rule: 'pornstar_exact', matchedTerm: 'rileyreid');
      sink.recordFilterEvent('decommission');

      final db = DatabaseService();
      db.init(path: dbPath);
      final rows = db.filterEvents();
      expect(rows, hasLength(3));
      expect(rows.first['prev_hash'], FilterEventHasher.genesisHash);
      expect(rows[1]['prev_hash'], rows[0]['hash']);
      expect(rows[2]['prev_hash'], rows[1]['hash']);
      // The Dart verifier must accept the C-written chain: hash parity.
      expect(verifyChain(rows), isNull);
    });
  });
}
```

- [ ] **Step 7: Run the test**

Run: `flutter test test/store_filter_event_test.dart`
Expected: PASS. (A skip with "no C compiler" is NOT a pass — install a C compiler and re-run.)

If the chain fails verification, the C payload format drifted from Dart's `FilterEventHasher.compute` — diff the field order/separator in `storage_record_filter_event` against `compute` and fix the C side.

- [ ] **Step 8: Run the analyzer + full suite**

Run: `flutter analyze && flutter test`
Expected: no new issues; all tests pass.

- [ ] **Step 9: Commit**

```bash
git add src/store.c lib/services/store_backend.dart lib/api/dispatch.dart test/store_filter_event_test.dart
git commit -m "feat(filter): C store worker writes hash-chained filter_events (lockstep)"
```

---

### Task 6: FilterService orchestrator

**Files:**
- Create: `lib/services/filter/filter_service.dart`
- Test: `test/filter_service_test.dart`

**Interfaces:**
- Consumes: `FilterState` (Task 1), `TitleParser`/`ParsedTitle` (Task 3), `DatabaseService.recordFilterEvent`/`isFilterEnabled` (Task 4), `AppResolver.getAliases`.
- Produces:
  - `class FilterService{FilterService({required DatabaseService db, required AppResolver resolver, String? listsDir}); void init(); bool get enabled; String? get loadError; FilterResult? evaluate(String app, String? title); void verifyIntegrity(); Map<String, Object?> status();}`
  - `evaluate` returns null when: filter disabled, lists failed to load, app is not a browser, title empty, or no match. Returns a `FilterResult` on a match (and records the `block` row itself).
  - `status()` returns `{'enabled': bool, 'loaded': bool, 'loadError': String?, 'pornstarCount': int, 'domainCount': int, 'builtAt': String?, 'checksumsOk': bool, 'chainOk': bool}`.
  - `init()` verifies the `filter_events` hash chain at startup; a broken chain records a `tamper` row and sets `chainOk: false`.

- [ ] **Step 1: Write the failing test**

Create `test/filter_service_test.dart`:

```dart
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:screenguard/services/app_resolver.dart';
import 'package:screenguard/services/db.dart';
import 'package:screenguard/services/filter/filter_service.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  late Directory tmp;
  late DatabaseService db;
  late FilterService svc;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('sg_filter_svc');
    final lists = Directory('${tmp.path}/lists')..createSync();
    File('${lists.path}/categories.json').writeAsStringSync(
        '{"EXPLICIT":["porn"],"NUDITY":["naked"],"PERSON":["girl"],"SEXUAL_INTENT":["sexy"]}');
    File('${lists.path}/whitelist.txt').writeAsStringSync('nakedeye\n');
    final p = sqlite3.open('${lists.path}/pornstars.db');
    p.execute(
        'CREATE TABLE pornstars (name TEXT NOT NULL PRIMARY KEY) WITHOUT ROWID');
    p.execute("INSERT INTO pornstars VALUES ('rileyreid')");
    p.execute('CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT)');
    p.execute("INSERT INTO meta VALUES ('built_at', '2026-12-06T00:00:00Z')");
    p.dispose();
    final d = sqlite3.open('${lists.path}/domains.db');
    d.execute(
        'CREATE TABLE domains (domain TEXT NOT NULL PRIMARY KEY) WITHOUT ROWID');
    d.execute("INSERT INTO domains VALUES ('bad.example')");
    d.execute('CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT)');
    d.execute("INSERT INTO meta VALUES ('built_at', '2026-12-06T00:00:00Z')");
    d.dispose();

    db = DatabaseService();
    db.init(path: '${tmp.path}/usage.db');
    svc = FilterService(
        db: db, resolver: AppResolver(), listsDir: lists.path);
    svc.init();
  });

  tearDown(() {
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('disabled by default: evaluate returns null', () {
    expect(svc.enabled, isFalse);
    expect(svc.evaluate('firefox', 'Welcome — bad.example'), isNull);
  });

  test('enabled: browser + blocked domain blocks and logs', () {
    db.setFilterEnabled(true);
    final r = svc.evaluate('firefox', 'Welcome — bad.example');
    expect(r, isNotNull);
    expect(r!.rule, 'domain_block');
    // One row: the block. (init's list_check row also exists.)
    final blocks = db.filterEvents().where((e) => e['kind'] == 'block');
    expect(blocks, hasLength(1));
    expect(blocks.first['rule'], 'domain_block');
  });

  test('enabled: search query blocks via pornstar', () {
    db.setFilterEnabled(true);
    final r = svc.evaluate('chromium', 'riley re id - Google Search');
    expect(r, isNotNull);
    expect(r!.rule, 'pornstar_exact');
  });

  test('non-browser app never blocks', () {
    db.setFilterEnabled(true);
    expect(svc.evaluate('code', 'bad.example page'), isNull);
  });

  test('browser alias resolves (org.mozilla.firefox)', () {
    db.setFilterEnabled(true);
    final r = svc.evaluate('org.mozilla.firefox', 'Welcome — bad.example');
    expect(r, isNotNull);
  });

  test('clean title allows and logs no block', () {
    db.setFilterEnabled(true);
    expect(svc.evaluate('firefox', 'Weekly Report — Mozilla Firefox'), isNull);
    expect(db.filterEvents().where((e) => e['kind'] == 'block'), isEmpty);
  });

  test('status reports counts and checksums', () {
    final s = svc.status();
    expect(s['loaded'], isTrue);
    expect(s['pornstarCount'], 1);
    expect(s['domainCount'], 1);
    expect(s['checksumsOk'], isTrue);
    expect(s['builtAt'], '2026-12-06T00:00:00Z');
  });

  test('tampered list file is detected by verifyIntegrity', () {
    db.setFilterEnabled(true);
    File('${tmp.path}/lists/whitelist.txt')
        .writeAsStringSync('nakedeye\ntampered\n');
    svc.verifyIntegrity();
    expect(db.filterEvents().any((e) => e['kind'] == 'tamper'), isTrue);
  });

  test('edited filter_events row breaks the chain on re-init', () {
    db.setFilterEnabled(true);
    svc.evaluate('firefox', 'Welcome — bad.example'); // a `block` row
    // Simulate offline tampering: rewrite a row's rule in place.
    final conn = sqlite3.open('${tmp.path}/usage.db');
    conn.execute("UPDATE filter_events SET rule = 'hacked' WHERE id = 2");
    conn.dispose();
    // A fresh service instance re-verifies the chain at startup.
    final fresh = FilterService(
        db: db, resolver: AppResolver(), listsDir: '${tmp.path}/lists');
    fresh.init();
    expect(fresh.status()['chainOk'], isFalse);
    expect(
        db.filterEvents().any((e) =>
            e['kind'] == 'tamper' &&
            (e['detail'] as String?).contains('chain verification')),
        isTrue);
  });

  test('missing lists dir: loadError set, evaluate null, loaded=false', () {
    final bad = FilterService(
        db: db,
        resolver: AppResolver(),
        listsDir: '${tmp.path}/does-not-exist');
    bad.init();
    expect(bad.loadError, isNotNull);
    expect(bad.evaluate('firefox', 'x'), isNull);
    expect(bad.status()['loaded'], isFalse);
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/filter_service_test.dart`
Expected: FAIL — file doesn't exist.

- [ ] **Step 3: Write the implementation**

Create `lib/services/filter/filter_service.dart`:

```dart
/// Orchestrates the Content Filter: list loading, integrity checksums,
/// browser gating, and the per-tick evaluate call from the Tracker.
///
/// The Tracker calls [evaluate] once per 3s tick with the active window's
/// app id and title. A non-null result means "block now"; the service has
/// already recorded the chained `block` row.

import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:sqlite3/sqlite3.dart';

import '../app_resolver.dart';
import '../db.dart';
import 'filter_events.dart';
import 'list_engine.dart';
import 'title_parser.dart';

class FilterService {
  FilterService({
    required this.db,
    required this.resolver,
    this.listsDir,
  });

  final DatabaseService db;
  final AppResolver resolver;
  final String? listsDir;

  final TitleParser _parser = const TitleParser();
  FilterState? _state;
  String? _loadError;
  final Map<String, String> _checksums = {};
  int _lastVerifyMs = 0;
  bool _chainOk = true;
  static const int _verifyIntervalMs = 2 * 60 * 60 * 1000; // 2h

  /// Browser app ids. Matched through the resolver's alias map, so
  /// `org.mozilla.firefox` and `firefox` both count.
  static const Set<String> _browserApps = {
    'firefox',
    'org.mozilla.firefox',
    'chromium',
    'org.chromium.chromium',
    'chromium-browser',
    'google-chrome',
    'com.google.chrome',
    'brave',
    'com.brave.browser',
    'vivaldi',
    'com.vivaldi.vivaldi',
    'opera',
    'com.opera.opera',
    'librewolf',
    'org.librewolf.browser',
    'waterfox',
    'midori',
    'epiphany',
    'org.gnome.epiphany',
  };

  bool get enabled => db.isFilterEnabled();

  String? get loadError => _loadError;

  /// Default lookup order: package install, user-local install, dev checkout.
  List<String> _candidateDirs() {
    if (listsDir != null) return [listsDir!];
    final home = Platform.environment['HOME'] ?? '';
    return [
      '/usr/share/screenguard/lists',
      '$home/.local/opt/screenguard/lists',
      'lists',
    ];
  }

  String? _resolveListsDir() {
    for (final d in _candidateDirs()) {
      if (File('$d/categories.json').existsSync()) return d;
    }
    return null;
  }

  static String _sha256File(String path) =>
      sha256.convert(File(path).readAsBytesSync()).toString();

  void init() {
    final dir = _resolveListsDir();
    if (dir == null) {
      _loadError = 'list directory not found';
      _verifyChain();
      return;
    }
    try {
      _state = FilterState.load(listsDir: dir);
      _loadError = null;
      _checksums['$dir/pornstars.db'] = _sha256File('$dir/pornstars.db');
      _checksums['$dir/domains.db'] = _sha256File('$dir/domains.db');
      _checksums['$dir/categories.json'] = _sha256File('$dir/categories.json');
      _checksums['$dir/whitelist.txt'] =
          File('$dir/whitelist.txt').existsSync()
              ? _sha256File('$dir/whitelist.txt')
              : '';
      _lastVerifyMs = DateTime.now().millisecondsSinceEpoch;
      db.recordFilterEvent('list_check',
          detail: 'loaded ${_state!.pornstarSet.length} names, '
              '${_state!.domainSet.length} domains');
    } on FilterLoadException catch (e) {
      _loadError = e.message;
      db.recordFilterEvent('tamper',
          detail: 'list load failed: ${e.message}');
    }
    _verifyChain();
  }

  /// Verify the `filter_events` hash chain at startup. Rows edited or
  /// deleted while the daemon was stopped break the chain; the first
  /// mismatch records a `tamper` row (which itself extends the chain from
  /// the last row) and is surfaced via `status()['chainOk']`.
  void _verifyChain() {
    _chainOk = true;
    try {
      final brokenId = verifyChain(db.filterEvents());
      if (brokenId != null) {
        _chainOk = false;
        db.recordFilterEvent('tamper',
            detail: 'chain verification failed at row $brokenId');
      }
    } catch (_) {
      _chainOk = false;
    }
  }

  bool _isBrowser(String app) {
    final key = app.toLowerCase();
    if (_browserApps.contains(key)) return true;
    for (final alias in resolver.getAliases(app)) {
      if (_browserApps.contains(alias.toLowerCase())) return true;
    }
    return false;
  }

  /// Per-tick entry point. Null = no action (disabled, no lists, not a
  /// browser, no match). Non-null = block; the `block` row is recorded here.
  FilterResult? evaluate(String app, String? title) {
    if (!enabled) return null;
    final state = _state;
    if (state == null) return null;
    if (title == null || title.isEmpty) return null;
    if (!_isBrowser(app)) return null;

    _maybeVerifyIntegrity();

    final parsed = _parser.parse(title);
    final result = state.decide(
      domain: parsed.domain,
      query: parsed.query,
      titleText: parsed.titleText,
    );
    if (!result.blocked) return null;

    db.recordFilterEvent('block',
        app: app,
        domain: parsed.domain,
        rule: result.rule,
        matchedTerm: result.matchedTerm,
        title: title);
    return result;
  }

  void _maybeVerifyIntegrity() {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastVerifyMs < _verifyIntervalMs) return;
    _lastVerifyMs = now;
    verifyIntegrity();
  }

  /// Re-checksum the list files; a mismatch records a `tamper` row.
  void verifyIntegrity() {
    final dir = _resolveListsDir();
    final state = _state;
    if (dir == null || state == null) return;
    for (final name in [
      'pornstars.db',
      'domains.db',
      'categories.json',
      'whitelist.txt'
    ]) {
      final path = '$dir/$name';
      final expected = _checksums[path];
      if (expected == null || expected.isEmpty) continue;
      final file = File(path);
      final actual = file.existsSync() ? _sha256File(path) : '<missing>';
      if (actual != expected) {
        db.recordFilterEvent('tamper', detail: 'checksum mismatch: $name');
        return; // one tamper row per verify pass is enough
      }
    }
  }

  Map<String, Object?> status() {
    final state = _state;
    return {
      'enabled': enabled,
      'loaded': state != null,
      'loadError': _loadError,
      'pornstarCount': state?.pornstarSet.length ?? 0,
      'domainCount': state?.domainSet.length ?? 0,
      'builtAt': state == null ? null : _metaBuiltAt(),
      'checksumsOk':
          state != null && _checksums.values.every((v) => v.isNotEmpty),
      'chainOk': _chainOk,
    };
  }

  /// Best-effort read of meta.built_at from the pornstar db.
  String? _metaBuiltAt() {
    final dir = _resolveListsDir();
    if (dir == null) return null;
    final f = File('$dir/pornstars.db');
    if (!f.existsSync()) return null;
    try {
      final db2 = sqlite3.open(f.path, readOnly: true);
      try {
        final row = db2.select("SELECT value FROM meta WHERE key = 'built_at'");
        return row.isEmpty ? null : row.first['value'] as String?;
      } finally {
        db2.dispose();
      }
    } catch (_) {
      return null;
    }
  }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `flutter test test/filter_service_test.dart`
Expected: all PASS.

- [ ] **Step 5: Run the analyzer + full suite**

Run: `flutter analyze && flutter test`
Expected: no new issues; all pass.

- [ ] **Step 6: Commit**

```bash
git add lib/services/filter/filter_service.dart test/filter_service_test.dart
git commit -m "feat(filter): FilterService orchestrator (load, integrity, browser gate, evaluate)"
```

---

### Task 7: Tracker integration (block action)

**Files:**
- Modify: `lib/services/tracker.dart` (constructor, `handle()`, `_checkContentFilter`, `_launchSiteBlockedScreen`)
- Test: `test/tracker_filter_test.dart`

**Interfaces:**
- Consumes: `FilterService.evaluate` (Task 6), existing `Tracker._minimizeOnly()`, `_sendNotification`.
- Produces: `Tracker({..., FilterService? filter})`; on a match the tracker minimizes the window, notifies (`eventKey: 'content_filter'`), and relaunches the overlay every 5s while the title keeps matching, via `screenguard --site-blocked=<label> --filter-rule=<rule> --pid=<pid>`. The `block` row is already recorded by `FilterService.evaluate`.

- [ ] **Step 1: Write the failing test**

Create `test/tracker_filter_test.dart`:

```dart
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:screenguard/services/app_resolver.dart';
import 'package:screenguard/services/backend/window_backend.dart';
import 'package:screenguard/services/db.dart';
import 'package:screenguard/services/filter/filter_service.dart';
import 'package:screenguard/services/tracker.dart';
import 'package:sqlite3/sqlite3.dart';

/// A backend that reports nothing and never minimizes: the test only cares
/// about what the tracker decides to log.
class _NoopBackend implements WindowBackend {
  @override
  WindowInfo getActiveWindow() =>
      WindowInfo(app: 'unknown', rawClass: 'unknown', title: null, pid: null);
  @override
  int getIdleMs() => 0;
  @override
  void minimizeActiveWindow() {}
  @override
  void closeActiveWindow() {}
  @override
  bool switchAwayFromActiveWindow() => false;
  @override
  void closeWindowByPid(int pid) {}
}

void main() {
  late Directory tmp;
  late DatabaseService db;
  late FilterService svc;
  late Tracker tracker;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('sg_tracker_filter');
    final lists = Directory('${tmp.path}/lists')..createSync();
    File('${lists.path}/categories.json').writeAsStringSync(
        '{"EXPLICIT":["porn"],"NUDITY":["naked"],"PERSON":["girl"],"SEXUAL_INTENT":["sexy"]}');
    File('${lists.path}/whitelist.txt').writeAsStringSync('nakedeye\n');
    final p = sqlite3.open('${lists.path}/pornstars.db');
    p.execute(
        'CREATE TABLE pornstars (name TEXT NOT NULL PRIMARY KEY) WITHOUT ROWID');
    p.execute("INSERT INTO pornstars VALUES ('rileyreid')");
    p.dispose();
    final d = sqlite3.open('${lists.path}/domains.db');
    d.execute(
        'CREATE TABLE domains (domain TEXT NOT NULL PRIMARY KEY) WITHOUT ROWID');
    d.execute("INSERT INTO domains VALUES ('bad.example')");
    d.dispose();

    db = DatabaseService();
    db.init(path: '${tmp.path}/usage.db');
    svc = FilterService(
        db: db, resolver: AppResolver(), listsDir: lists.path);
    svc.init();
    tracker = Tracker(
      db: db,
      resolver: AppResolver(),
      backend: _NoopBackend(),
      filter: svc,
    );
  });

  tearDown(() {
    tracker.stop();
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  List<Map<String, Object?>> blocks() =>
      db.filterEvents().where((e) => e['kind'] == 'block').toList();

  test('blocked browser title records a block event', () {
    db.setFilterEnabled(true);
    tracker.handle('firefox', 'Welcome — bad.example', 1234, false);
    expect(blocks(), hasLength(1));
    expect(blocks().first['rule'], 'domain_block');
    expect(blocks().first['app'], 'firefox');
  });

  test('clean browser title records nothing', () {
    db.setFilterEnabled(true);
    tracker.handle('firefox', 'Weekly Report — Mozilla Firefox', 1234, false);
    expect(blocks(), isEmpty);
  });

  test('disabled filter records nothing', () {
    tracker.handle('firefox', 'Welcome — bad.example', 1234, false);
    expect(blocks(), isEmpty);
  });

  test('non-browser app records nothing', () {
    db.setFilterEnabled(true);
    tracker.handle('code', 'bad.example — Visual Studio Code', 1234, false);
    expect(blocks(), isEmpty);
  });

  test('idle tick records no block', () {
    db.setFilterEnabled(true);
    tracker.handle('firefox', 'Welcome — bad.example', 1234, true);
    expect(blocks(), isEmpty);
  });
}
```

**Note:** if `WindowBackend`'s actual member signatures differ from `_NoopBackend` above (check `lib/services/backend/window_backend.dart`), adjust `_NoopBackend` to match the real interface exactly — the test's intent (a backend that reports nothing and never minimizes) stays the same.

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/tracker_filter_test.dart`
Expected: FAIL — `Tracker` has no `filter` parameter.

- [ ] **Step 3: Wire the filter into Tracker**

In `lib/services/tracker.dart`:

(a) Add the import at the top:

```dart
import 'package:screenguard/services/filter/filter_service.dart';
```

(b) Add a field next to `final AppResolver resolver;`:

```dart
  final FilterService? filter;
```

(c) In the constructor, add the parameter and keep the existing initializers:

```dart
  Tracker({
    required this.db,
    required this.resolver,
    WindowBackend? backend,
    this.pollInterval = const Duration(seconds: 3),
    this.idleThresholdMs = 5 * 60 * 1000,
    SessionJournal? journal,
    SessionMemoryBackend? sessionMemory,
    this.filter,
  })  : _backend = backend,
        _memory = sessionMemory ??
            LocalSessionMemoryBackend(
                journal ?? SessionJournal(directory: runtimeDirectory()));
```

(d) In `handle()`, after the `if (!isIdle && focus.available) { ... }` block (the one ending with `_checkDailyGoal();`), add a **separate** block so the filter does not depend on focus-state availability:

```dart
    if (!isIdle) {
      _checkContentFilter(app, title, pid: pid);
    }
```

(e) After `_checkAppLimit` (next to `_lastLimitScreenMs`), add:

```dart
  final Map<String, int> _lastFilterScreenMs = {};

  void _checkContentFilter(String app, String? title, {int? pid}) {
    final f = filter;
    if (f == null || title == null || title.isEmpty) return;
    final result = f.evaluate(app, title);
    if (result == null) return;

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    unawaited(_minimizeOnly());
    if (nowMs - (_lastFilterScreenMs[app] ?? 0) > 5000) {
      _lastFilterScreenMs[app] = nowMs;
      _sendNotification(
        'Site Blocked',
        'ScreenGuard blocked '
            '${result.matchedTerm.isEmpty ? title : result.matchedTerm}.',
        icon: 'dialog-warning',
        urgency: 'critical',
        eventKey: 'content_filter',
      );
      _launchSiteBlockedScreen(app, result, pid);
    }
  }

  void _launchSiteBlockedScreen(String app, FilterResult result, int? pid) {
    try {
      final home = Platform.environment['HOME'] ?? '';
      final candidates = [
        '$home/.local/opt/screenguard/screenguard',
        '/usr/local/bin/screenguard',
        '/usr/bin/screenguard',
        '/opt/screenguard/screenguard',
      ];
      final label = result.matchedTerm.isEmpty ? result.rule : result.matchedTerm;
      for (final c in candidates) {
        if (File(c).existsSync()) {
          Process.run(c, [
            '--site-blocked=$label',
            '--filter-rule=${result.rule}',
            '--pid=$pid',
          ]);
          return;
        }
      }
    } catch (_) {}
  }
```

(`FilterResult` comes from `lib/services/filter/list_engine.dart`, re-exported through the `filter_service.dart` import path — if the analyzer says it's not in scope, add `import 'package:screenguard/services/filter/list_engine.dart';`.)

- [ ] **Step 4: Run tests to verify they pass**

Run: `flutter test test/tracker_filter_test.dart`
Expected: all PASS.

- [ ] **Step 5: Run the analyzer + full suite**

Run: `flutter analyze && flutter test`
Expected: no new issues; all pass.

- [ ] **Step 6: Commit**

```bash
git add lib/services/tracker.dart test/tracker_filter_test.dart
git commit -m "feat(filter): tracker blocks matching browser titles (minimize + overlay + notify)"
```

---

### Task 8: SiteBlockedScreen + `--site-blocked=` routing

**Files:**
- Create: `lib/screens/site_blocked_screen.dart`
- Modify: `lib/main.dart` (arg parsing + routing)
- Modify: `linux/runner/my_application.cc` (`has_lockout_arg`)
- Test: `test/site_blocked_screen_test.dart`

**Interfaces:**
- Consumes: `LockoutWindow.toDashboard` (existing).
- Produces: `class SiteBlockedScreen extends StatelessWidget{const SiteBlockedScreen({super.key, required this.label, required this.rule})}`; CLI args `--site-blocked=<label>` and `--filter-rule=<rule>` open the kiosk overlay.

- [ ] **Step 1: Write the failing widget test**

Create `test/site_blocked_screen_test.dart`:

```dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:screenguard/api/screenguard_api.dart';
import 'package:screenguard/screens/site_blocked_screen.dart';

void main() {
  testWidgets('shows label and rule, offers dashboard, no escape hatches',
      (tester) async {
    final api = ScreenGuardApi.forGui();
    await tester.pumpWidget(
      Provider<ScreenGuardApi>.value(
        value: api,
        child: const MaterialApp(
          home: SiteBlockedScreen(label: 'bad.example', rule: 'domain_block'),
        ),
      ),
    );
    expect(find.text('Site Blocked'), findsOneWidget);
    expect(find.textContaining('bad.example'), findsOneWidget);
    expect(find.text('domain_block'), findsOneWidget);
    expect(find.text('Back to Dashboard'), findsOneWidget);
    // No escape hatches: no +15 min, no close app.
    expect(find.text('+15 Min'), findsNothing);
    expect(find.text('Close App'), findsNothing);
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/site_blocked_screen_test.dart`
Expected: FAIL — screen doesn't exist.

- [ ] **Step 3: Write the screen**

Create `lib/screens/site_blocked_screen.dart` (modeled on `times_up_screen.dart`):

```dart
import 'package:flutter/material.dart';
import 'package:screenguard/services/lockout_window.dart';

/// Kiosk overlay shown when the Content Filter blocks a site or search.
///
/// Deliberately has no "add time" escape hatch and no close-app action:
/// the only ways out are navigating away in the browser (the daemon stops
/// relaunching when the title stops matching) or the dashboard.
class SiteBlockedScreen extends StatelessWidget {
  final String label;
  final String rule;

  const SiteBlockedScreen({
    super.key,
    required this.label,
    required this.rule,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 540),
          child: Card(
            elevation: 2,
            margin: const EdgeInsets.all(24),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 72,
                    height: 72,
                    decoration: BoxDecoration(
                      color: Colors.red.withValues(alpha: 0.12),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.gps_off_rounded,
                      size: 40,
                      color: Colors.red,
                    ),
                  ),
                  const SizedBox(height: 20),
                  Text(
                    'Site Blocked',
                    style: Theme.of(context)
                        .textTheme
                        .headlineMedium
                        ?.copyWith(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'ScreenGuard blocked $label.',
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 16, color: Colors.grey),
                  ),
                  const SizedBox(height: 12),
                  Chip(
                    avatar: const Icon(Icons.rule_rounded, size: 16),
                    label: Text(rule),
                    backgroundColor:
                        Theme.of(context).dividerColor.withValues(alpha: 0.08),
                  ),
                  const SizedBox(height: 28),
                  SizedBox(
                    width: double.infinity,
                    child: TextButton.icon(
                      onPressed: LockoutWindow.toDashboard,
                      icon: const Icon(Icons.dashboard_rounded),
                      label: const Text('Back to Dashboard'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
```

- [ ] **Step 4: Route the args in main.dart**

In `lib/main.dart`:

(a) Add the import:

```dart
import 'package:screenguard/screens/site_blocked_screen.dart';
```

(b) In `main()`, declare next to `String? timesUpApp;`:

```dart
    String? siteBlockedLabel;
    String? filterRule;
```

and in the arg loop, after the `--focus-block=` branch, add:

```dart
      } else if (arg.startsWith('--site-blocked=')) {
        siteBlockedLabel = arg.substring(15).trim();
      } else if (arg.startsWith('--filter-rule=')) {
        filterRule = arg.substring(14).trim();
```

(c) Pass them to `MyApp`:

```dart
        child: MyApp(
          timesUpApp: timesUpApp,
          focusBlockApp: focusBlockApp,
          focusBlockPid: focusBlockPid,
          siteBlockedLabel: siteBlockedLabel,
          filterRule: filterRule,
          resolver: resolver,
        ),
```

(d) In `MyApp`, add the fields + constructor params:

```dart
  final String? siteBlockedLabel;
  final String? filterRule;
```

```dart
  const MyApp({
    super.key,
    this.timesUpApp,
    this.focusBlockApp,
    this.focusBlockPid,
    this.siteBlockedLabel,
    this.filterRule,
    required this.resolver,
  });
```

(e) In `build()`, after the `focusBlockApp` branch, add:

```dart
    } else if (siteBlockedLabel != null && siteBlockedLabel!.isNotEmpty) {
      homeWidget = SiteBlockedScreen(
        label: siteBlockedLabel!,
        rule: filterRule ?? 'filter',
      );
    }
```

- [ ] **Step 5: Teach the runner about the new lockout arg**

In `linux/runner/my_application.cc` `has_lockout_arg`, extend the condition:

```c
      if (g_str_has_prefix(args[i], "--times-up=") ||
          g_str_has_prefix(args[i], "--focus-block=") ||
          g_str_has_prefix(args[i], "--site-blocked=")) {
        return TRUE;
      }
```

- [ ] **Step 6: Run tests + analyzer**

Run: `flutter test test/site_blocked_screen_test.dart && flutter analyze`
Expected: PASS, no new issues.

- [ ] **Step 7: Commit**

```bash
git add lib/screens/site_blocked_screen.dart lib/main.dart linux/runner/my_application.cc test/site_blocked_screen_test.dart
git commit -m "feat(filter): SiteBlockedScreen kiosk overlay + --site-blocked= routing"
```

---

### Task 9: Settings tab + policy API + decommission

**Files:**
- Modify: `lib/api/dispatch.dart` (4 policy cases + `filter` field)
- Modify: `lib/api/policy_api.dart` (4 methods)
- Modify: `lib/api/screenguard_api.dart` (`forDaemon` takes `filter`)
- Modify: `lib/services/db.dart` (`decommissionFilter`)
- Modify: `lib/screens/settings_screen.dart` (Filter tab)
- Modify: `bin/daemon.dart` (construct `FilterService`, pass to `Tracker` + `forDaemon`)
- Test: `test/policy_filter_test.dart`

**Interfaces:**
- Consumes: `FilterService.status()` (Task 6), `DatabaseService` (Task 4).
- Produces:
  - `PolicyApi.isFilterEnabled() → bool`, `PolicyApi.setFilterEnabled(bool)`, `PolicyApi.getFilterStatus() → Map<String, dynamic>`, `PolicyApi.decommissionFilter()`
  - `DatabaseService.decommissionFilter()` — disables the filter and appends the permanent `decommission` chain row.
  - `ScreenGuardDispatch({required db, tracker, filter, allowStorage})`, `ScreenGuardApi.forDaemon({required db, required tracker, FilterService? filter})`.

- [ ] **Step 1: Write the failing test**

Create `test/policy_filter_test.dart`:

```dart
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:screenguard/api/dispatch.dart';
import 'package:screenguard/services/db.dart';

void main() {
  late Directory tmp;
  late DatabaseService db;
  late ScreenGuardDispatch dispatch;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('sg_policy_filter');
    db = DatabaseService();
    db.init(path: '${tmp.path}/usage.db');
    dispatch = ScreenGuardDispatch(db: db);
  });

  tearDown(() {
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('isFilterEnabled defaults false', () {
    expect(dispatch.call('policy', 'isFilterEnabled', const {}), isFalse);
  });

  test('setFilterEnabled round-trips', () {
    dispatch.call('policy', 'setFilterEnabled', {'enabled': true});
    expect(dispatch.call('policy', 'isFilterEnabled', const {}), isTrue);
  });

  test('getFilterStatus without a filter service reports not loaded', () {
    final s =
        dispatch.call('policy', 'getFilterStatus', const {}) as Map<String, dynamic>;
    expect(s['loaded'], isFalse);
  });

  test('decommissionFilter disables and records a permanent row', () {
    dispatch.call('policy', 'setFilterEnabled', {'enabled': true});
    dispatch.call('policy', 'decommissionFilter', const {});
    expect(db.isFilterEnabled(), isFalse);
    final rows = db.filterEvents();
    expect(rows.last['kind'], 'decommission');
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/policy_filter_test.dart`
Expected: FAIL — `unknown-method` for all four.

- [ ] **Step 3: Add the dispatch cases**

In `lib/api/dispatch.dart`:

(a) Add the import: `import 'package:screenguard/services/filter/filter_service.dart';`

(b) Extend the class:

```dart
  ScreenGuardDispatch({
    required this.db,
    this.tracker,
    this.filter,
    this.allowStorage = true,
  });

  final DatabaseService db;
  final Tracker? tracker;
  final FilterService? filter;
```

(c) In `_policy`, before the final `throw`, add:

```dart
      case 'isFilterEnabled':
        return db.isFilterEnabled();
      case 'setFilterEnabled':
        db.setFilterEnabled(_rb(args, 'enabled'));
        return null;
      case 'getFilterStatus':
        return filter?.status() ??
            {'enabled': db.isFilterEnabled(), 'loaded': false};
      case 'decommissionFilter':
        db.decommissionFilter();
        return null;
```

- [ ] **Step 4: Add decommissionFilter to DatabaseService**

In `lib/services/db.dart`, after `setFilterEnabled`:

```dart
  /// The legitimate removal path: disable the filter and append the
  /// permanent decommission row. Quiet-stopping the daemon does none of
  /// this — the gap in the chain is the tell.
  void decommissionFilter() {
    setFilterEnabled(false);
    recordFilterEvent('decommission', detail: 'filter decommissioned by user');
  }
```

- [ ] **Step 5: Add the PolicyApi methods**

In `lib/api/policy_api.dart`, at the end of the class:

```dart
  /// Mirrors `DatabaseService.isFilterEnabled`.
  bool isFilterEnabled() =>
      _t.call('policy', 'isFilterEnabled', const {}) as bool;

  /// Mirrors `DatabaseService.setFilterEnabled`.
  void setFilterEnabled(bool enabled) =>
      _t.call('policy', 'setFilterEnabled', {'enabled': enabled});

  /// Filter list status (counts, built_at, checksums). Daemon-only data;
  /// reports `loaded: false` when no broker/daemon is available.
  Map<String, dynamic> getFilterStatus() =>
      _t.call('policy', 'getFilterStatus', const {}) as Map<String, dynamic>;

  /// Decommission the filter on this machine (disables + permanent log row).
  void decommissionFilter() =>
      _t.call('policy', 'decommissionFilter', const {});
```

- [ ] **Step 6: Thread FilterService through the daemon**

In `lib/api/screenguard_api.dart`:

(a) Add the import: `import 'package:screenguard/services/filter/filter_service.dart';`

(b) Extend `forDaemon`:

```dart
  factory ScreenGuardApi.forDaemon({
    required DatabaseService db,
    required Tracker tracker,
    FilterService? filter,
  }) {
    final dispatch =
        ScreenGuardDispatch(db: db, tracker: tracker, filter: filter);
```

In `bin/daemon.dart`:

(a) Add the import: `import 'package:screenguard/services/filter/filter_service.dart';`

(b) After `resolver.init();`, add:

```dart
    final filterService = FilterService(db: db, resolver: resolver);
    filterService.init();
    stderr.writeln('[screenguard-daemon] content filter: '
        '${filterService.loadError ?? 'lists loaded'}');
```

(c) Pass it to both:

```dart
    final tracker = Tracker(
      db: db,
      resolver: resolver,
      sessionMemory: sessionMemory,
      filter: filterService,
    );

    final api = ScreenGuardApi.forDaemon(
        db: db, tracker: tracker, filter: filterService);
```

- [ ] **Step 7: Add the Filter settings tab**

In `lib/screens/settings_screen.dart`:

(a) In the `destinations` list (after the Data destination), add:

```dart
              const NavigationRailDestination(
                icon: Icon(Icons.gps_off_outlined),
                selectedIcon: Icon(Icons.gps_off),
                label: Text('Filter'),
              ),
```

(b) In the `IndexedStack` children (after `_buildDataTab()`), add `_buildFilterTab()`.

(c) Add the tab builders (follow the `_buildDataTab` card style; `context.read`/`provider` imports already exist in this file):

```dart
  // ────────────────────────────────────────────────────────────────────────────
  // TAB 6: Filter
  // ────────────────────────────────────────────────────────────────────────────

  Widget _buildFilterTab() {
    final api = context.read<ScreenGuardApi>();
    final enabled = api.policy.isFilterEnabled();
    final status = api.policy.getFilterStatus();
    final loaded = status['loaded'] as bool? ?? false;
    final checksumsOk = status['checksumsOk'] as bool? ?? false;
    final chainOk = status['chainOk'] as bool? ?? true;

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 850),
        child: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Row(
                  children: [
                    const Icon(Icons.gps_off_rounded),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Content Filter',
                              style: TextStyle(fontWeight: FontWeight.bold)),
                          const Text(
                              'Blocks known-bad domains and explicit search terms in browsers.'),
                        ],
                      ),
                    ),
                    Switch(
                      value: enabled,
                      onChanged: (v) {
                        api.policy.setFilterEnabled(v);
                        setState(() {});
                      },
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('List Status',
                        style: TextStyle(fontWeight: FontWeight.bold)),
                    const SizedBox(height: 8),
                    if (!loaded)
                      Text(
                          'Lists not loaded: ${status['loadError'] ?? 'daemon not running'}',
                          style: const TextStyle(color: Colors.orange))
                    else ...[
                      Text('Pornstar names: ${status['pornstarCount']}'),
                      Text('Blocked domains: ${status['domainCount']}'),
                      if (status['builtAt'] != null)
                        Text('Built: ${status['builtAt']}'),
                      Text(checksumsOk ? 'Integrity: OK' : 'Integrity: FAILED',
                          style: TextStyle(
                              color: checksumsOk ? Colors.green : Colors.red)),
                      Text(chainOk ? 'History chain: intact' : 'History chain: BROKEN',
                          style: TextStyle(
                              color: chainOk ? Colors.green : Colors.red)),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Card(
              color: Colors.red.shade50,
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Danger Zone',
                        style: TextStyle(fontWeight: FontWeight.bold)),
                    const SizedBox(height: 8),
                    const Text(
                        'Decommissioning disables the filter and writes a permanent record to the local history.'),
                    const SizedBox(height: 12),
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.red.shade700,
                          foregroundColor: Colors.white),
                      onPressed: () => _confirmDecommission(api),
                      child: const Text('Decommission Filter'),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmDecommission(ScreenGuardApi api) async {
    final controller = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Decommission Content Filter?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
                'This disables filtering on this machine and is recorded permanently in the local history.'),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              decoration: const InputDecoration(
                  hintText: 'Type DECOMMISSION to confirm'),
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
                backgroundColor: Colors.red.shade700,
                foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(
                ctx, controller.text.trim() == 'DECOMMISSION'),
            child: const Text('Decommission'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      api.policy.decommissionFilter();
      setState(() {});
    }
  }
```

- [ ] **Step 8: Run tests + analyzer + full suite**

Run: `flutter test && flutter analyze`
Expected: all pass, no new issues.

- [ ] **Step 9: Commit**

```bash
git add lib/api/dispatch.dart lib/api/policy_api.dart lib/api/screenguard_api.dart lib/services/db.dart lib/screens/settings_screen.dart bin/daemon.dart test/policy_filter_test.dart
git commit -m "feat(filter): settings tab, policy API, decommission flow, daemon wiring"
```

---

### Task 10: systemd watchdog keepalive

**Files:**
- Create: `src/sd_notify.c`
- Modify: `bin/daemon.dart` (30s keepalive timer)
- Modify: `linux/screenguard.service` (`WatchdogSec`)
- Modify: `packaging/nfpm.deb.yaml`, `packaging/nfpm.rpm.yaml` (ship the helper)
- Test: `test/sd_notify_test.dart`

**Interfaces:**
- Consumes: `NOTIFY_SOCKET` env (set by systemd when `WatchdogSec` is active).
- Produces: `screenguard-sd-notify` binary — sends `WATCHDOG=1` to `$NOTIFY_SOCKET` (unix datagram); exits 0 silently when `NOTIFY_SOCKET` is unset (dev runs without systemd).

- [ ] **Step 1: Write the failing test**

Create `test/sd_notify_test.dart`:

```dart
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String? _findCompiler() {
  for (final c in ['cc', 'gcc', 'clang']) {
    try {
      final r = Process.runSync(c, ['--version']);
      if (r.exitCode == 0) return c;
    } catch (_) {}
  }
  return null;
}

void main() {
  final compiler = _findCompiler();

  test('compiles and is a silent no-op without NOTIFY_SOCKET',
      skip: compiler == null ? 'no C compiler' : null, () async {
    final tmp = Directory.systemTemp.createTempSync('sg_sd_notify');
    final bin = '${tmp.path}/screenguard-sd-notify';
    final build = Process.runSync(compiler!, [
      '-O2', '-Wall', '-Wextra', '-std=c99',
      '-o', bin,
      '${Directory.current.path}/src/sd_notify.c',
    ]);
    expect(build.exitCode, 0,
        reason: 'cc failed:\n${build.stdout}\n${build.stderr}');

    final env = Map<String, String>.of(Platform.environment)
      ..remove('NOTIFY_SOCKET');
    final run = Process.runSync(bin, [], environment: env);
    expect(run.exitCode, 0);

    tmp.deleteSync(recursive: true);
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/sd_notify_test.dart`
Expected: FAIL — `src/sd_notify.c` missing.

- [ ] **Step 3: Write the helper**

Create `src/sd_notify.c`:

```c
/*
 * screenguard-sd-notify — send one WATCHDOG=1 ping to systemd.
 *
 * The Dart daemon has no datagram-socket API, so it shells out to this
 * helper every 30s. With WatchdogSec=90 in the unit file, a dead daemon
 * (killed, OOM, wedged) is restarted by systemd within ~90s even though
 * Restart=only-on-failure would not catch SIGKILL.
 *
 * Silent no-op (exit 0) when NOTIFY_SOCKET is unset: dev runs without
 * systemd must not break.
 *
 * Build:
 *   cc -O2 -Wall -Wextra -std=c99 -o screenguard-sd-notify src/sd_notify.c
 */
#define _POSIX_C_SOURCE 200809L
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>

int main(void) {
    const char *path = getenv("NOTIFY_SOCKET");
    if (path == NULL || path[0] == '\0') return 0;

    int fd = socket(AF_UNIX, SOCK_DGRAM | SOCK_CLOEXEC, 0);
    if (fd < 0) return 0; /* never fatal */

    struct sockaddr_un addr;
    memset(&addr, 0, sizeof addr);
    addr.sun_family = AF_UNIX;

    if (path[0] == '@') {
        /* Abstract namespace: replace the leading @ with NUL. */
        strncpy(addr.sun_path + 1, path + 1, sizeof addr.sun_path - 2);
        addr.sun_path[0] = '\0';
    } else {
        strncpy(addr.sun_path, path, sizeof addr.sun_path - 1);
    }

    ssize_t r = sendto(fd, "WATCHDOG=1", 10, 0,
                       (const struct sockaddr *)&addr, sizeof addr);
    (void)r;
    close(fd);
    return 0;
}
```

- [ ] **Step 4: Run the test**

Run: `flutter test test/sd_notify_test.dart`
Expected: PASS (skip is not a pass — needs a C compiler).

- [ ] **Step 5: Add the keepalive timer to the daemon**

In `bin/daemon.dart`, after the existing 5-min heartbeat `Timer.periodic` block, add:

```dart
    // systemd watchdog keepalive: ping every 30s so WatchdogSec=90 in the
    // unit file restarts a wedged/killed daemon. No-op outside systemd.
    Timer.periodic(const Duration(seconds: 30), (_) {
      final notifySocket = Platform.environment['NOTIFY_SOCKET'];
      if (notifySocket == null || notifySocket.isEmpty) return;
      try {
        final home = Platform.environment['HOME'] ?? '';
        for (final c in [
          '$home/.local/opt/screenguard/screenguard-sd-notify',
          '/usr/bin/screenguard-sd-notify',
        ]) {
          if (File(c).existsSync()) {
            Process.run(c, const []);
            return;
          }
        }
      } catch (_) {}
    });
```

- [ ] **Step 6: Enable the watchdog in the unit file**

In `linux/screenguard.service`, in the `[Service]` section (after `RestartSec=3`), add:

```ini
# The daemon pings every 30s (screenguard-sd-notify); a wedged or SIGKILLed
# daemon is restarted within 90s even though Restart= does not catch SIGKILL.
WatchdogSec=90
```

- [ ] **Step 7: Ship the helper in the packages**

In `packaging/nfpm.deb.yaml` `contents`, after the `screenguard-notify` entry, add:

```yaml
  - src: build/linux/x64/release/bundle/screenguard-sd-notify
    dst: /usr/bin/screenguard-sd-notify
```

In `packaging/nfpm.rpm.yaml`, add the equivalent entry (match the file's existing entry style for `screenguard-notify`).

Also, in the dev build docs path: the daemon build command in the README compiles helpers into `build/linux/x64/release/bundle/` — add to that list (see Task 12 for the README update):

```bash
cc -O2 -Wall -Wextra -std=c99 -o build/linux/x64/release/bundle/screenguard-sd-notify src/sd_notify.c
```

- [ ] **Step 8: Run the analyzer + full suite**

Run: `flutter analyze && flutter test`
Expected: no new issues; all pass.

- [ ] **Step 9: Commit**

```bash
git add src/sd_notify.c bin/daemon.dart linux/screenguard.service packaging/nfpm.deb.yaml packaging/nfpm.rpm.yaml test/sd_notify_test.dart
git commit -m "feat(filter): systemd watchdog keepalive (30s ping, WatchdogSec=90)"
```

---

### Task 11: List distribution (data repo + build fetch)

**Files:**
- Create: `lists/categories.json`, `lists/whitelist.txt`, `lists/domains.seed.txt` (copied from the canonical lists source)
- Modify: `.gitignore` (ignore `lists/*.db`)
- Create: `tools/fetch_lists.sh`
- Create: `tools/prepare_lists_repo.sh`
- Modify: `packaging/nfpm.deb.yaml`, `packaging/nfpm.rpm.yaml` (ship `lists/`)

**Interfaces:**
- Consumes: the canonical list artifacts (pornstars.db, domains.db, categories.json, whitelist.txt) from a source lists directory. The source path is passed explicitly via `SOURCE_LISTS_DIR` (no default — the owner points it at wherever the canonical lists live, so no upstream path is ever hardcoded into this repo).
- Produces:
  - In-repo: `lists/categories.json`, `lists/whitelist.txt`, `lists/domains.seed.txt` (committed); `lists/pornstars.db`, `lists/domains.db` (gitignored, fetched).
  - `tools/fetch_lists.sh [DATA_REPO_RAW_BASE_URL]` — downloads the two .db files + `CHECKSUMS`, verifies SHA-256, places them in `lists/`. Exit non-zero on any mismatch.
  - `tools/prepare_lists_repo.sh [OUT_DIR] SOURCE_LISTS_DIR` — assembles the `screenguard-lists` data-repo payload (two .db files + `CHECKSUMS`) from the canonical lists source. The owner creates the public GitHub repo and pushes this payload (one-time + on each list rebuild).
  - Package: `lists/` → `/usr/share/screenguard/lists/`.

- [ ] **Step 1: Copy the small curated files into the repo**

```bash
# Set SRC to the directory holding the canonical list artifacts
# (the four files that live next to the matching engine in the upstream project).
SRC=<ABSOLUTE_PATH_TO_LISTS_DIR>
cp "$SRC/categories.json" lists/categories.json
cp "$SRC/whitelist.txt" lists/whitelist.txt
cp "$SRC/domains.seed.txt" lists/domains.seed.txt
```

(If `lists/` does not exist, `mkdir -p lists` first. The engineer substitutes the real source path for `SRC`; it is deliberately not written into this repo.)

- [ ] **Step 2: Gitignore the big binaries**

Append to `.gitignore`:

```
# Content Filter list binaries: fetched at build time from the
# screenguard-lists data repo (tools/fetch_lists.sh). Never committed.
lists/*.db
```

- [ ] **Step 3: Write the build-time fetch script**

Create `tools/fetch_lists.sh` (executable):

```bash
#!/usr/bin/env bash
# Download the Content Filter list binaries from the screenguard-lists data
# repo, verify their SHA-256 checksums, and place them in lists/.
#
# Usage: tools/fetch_lists.sh [RAW_BASE_URL]
#   RAW_BASE_URL defaults to the public screenguard-lists repo raw base.
# Exits non-zero on any download or checksum failure.
set -euo pipefail

BASE="${1:-https://raw.githubusercontent.com/YOUR_GITHUB_HANDLE/screenguard-lists/main}"
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/lists"
mkdir -p "$DIR"

fetch() { # $1 = file name
  curl -fsSL "${BASE}/$1" -o "${DIR}/$1"
}

fetch CHECKSUMS
fetch pornstars.db
fetch domains.db

# Verify: CHECKSUMS lines are "<sha256>  <filename>".
cd "$DIR"
while read -r sum name; do
  [ -z "${sum:-}" ] && continue
  case "$name" in pornstars.db|domains.db) ;; *) continue ;; esac
  actual="$(sha256sum "$name" | cut -d' ' -f1)"
  if [ "$actual" != "$sum" ]; then
    echo "CHECKSUM MISMATCH: $name" >&2
    exit 1
  fi
  echo "ok: $name"
done < CHECKSUMS
```

Run: `chmod +x tools/fetch_lists.sh`

**Owner action (one-time, needs GitHub auth — the engineer cannot do this step):** create the public `screenguard-lists` repo, replace `YOUR_GITHUB_HANDLE` in the script with the real handle, and push the payload (Step 4).

- [ ] **Step 4: Write the data-repo prep script**

Create `tools/prepare_lists_repo.sh` (executable):

```bash
#!/usr/bin/env bash
# Assemble the screenguard-lists data-repo payload from the canonical lists
# source. The owner creates the public repo and pushes OUT_DIR's contents.
#
# Usage: tools/prepare_lists_repo.sh [OUT_DIR] SOURCE_LISTS_DIR
#   SOURCE_LISTS_DIR is required: the directory holding pornstars.db and
#   domains.db. No default — no upstream path is hardcoded into this repo.
set -euo pipefail

OUT="${1:-/tmp/screenguard-lists}"
SRC="${2:?usage: prepare_lists_repo.sh [OUT_DIR] SOURCE_LISTS_DIR}"

mkdir -p "$OUT"
cp "$SRC/pornstars.db" "$OUT/pornstars.db"
cp "$SRC/domains.db" "$OUT/domains.db"
( cd "$OUT" && sha256sum pornstars.db domains.db > CHECKSUMS )
echo "Payload ready in $OUT:"
ls -l "$OUT"
echo
echo "Push to the public screenguard-lists repo:"
echo "  git init && git add . && git commit -m 'lists: <date>' && git push"
```

Run: `chmod +x tools/prepare_lists_repo.sh`

- [ ] **Step 5: Test the scripts' verification logic offline**

Run:

```bash
# Build a fake payload locally and point the fetch script at it via file://
TMP=$(mktemp -d)
mkdir -p "$TMP/lists-repo"
echo "fake" > "$TMP/lists-repo/pornstars.db"
echo "fake" > "$TMP/lists-repo/domains.db"
( cd "$TMP/lists-repo" && sha256sum pornstars.db domains.db > CHECKSUMS )
# file:// base works with curl:
tools/fetch_lists.sh "file://$TMP/lists-repo"
# Expect: "ok: pornstars.db" and "ok: domains.db"
# Now corrupt a file and confirm failure:
echo "corrupt" >> "$TMP/lists-repo/pornstars.db"
if tools/fetch_lists.sh "file://$TMP/lists-repo" 2>/dev/null; then
  echo "FAIL: corruption not detected" && exit 1
fi
echo "PASS: corruption detected"
rm -rf "$TMP"
```

Expected: the fetch succeeds on the clean payload, fails (non-zero) on the corrupted one.

**Note:** `file://` URLs work with `curl -fsSL`; the production path is the GitHub raw HTTPS URL. The corrupted files left in `lists/` by the failed run are gitignored and will be replaced by the next successful fetch.

- [ ] **Step 6: Ship lists/ in the packages**

In `packaging/nfpm.deb.yaml` `contents`, add:

```yaml
  - src: lists/
    dst: /usr/share/screenguard/lists
```

In `packaging/nfpm.rpm.yaml`, add the equivalent (match the file's existing style).

- [ ] **Step 7: Run the full suite**

Run: `flutter test && flutter analyze`
Expected: all pass (the committed small list files make `FilterService`'s dev-path lookup work in a dev checkout after a fetch).

- [ ] **Step 8: Commit**

```bash
git add lists/categories.json lists/whitelist.txt lists/domains.seed.txt .gitignore tools/fetch_lists.sh tools/prepare_lists_repo.sh packaging/nfpm.deb.yaml packaging/nfpm.rpm.yaml
git commit -m "feat(filter): list distribution (curated files in-repo, db fetch + checksum verify)"
```

---

### Task 12: README + docs (portfolio-grade)

**Files:**
- Modify: `README.md` (new Key Features section + build-from-source helper step)

**Interfaces:**
- Consumes: everything built in Tasks 1–11.
- Produces: a public, self-contained feature description (no reference to any private project).

- [ ] **Step 1: Add the feature section to the README**

In `README.md`, after the "### 4. Focus Mode" section (before "### 5. Settings & Controls"), insert:

```markdown
### 5. Content Filter (Explicit-Content Blocking)

* **Local, per-machine filtering** — blocks visits to known-bad domains and explicit search terms directly on your machine. No DNS server, no forward proxy, no always-on box: each install is self-contained.
* **Two bundled blocklists** — a pornstar-name list (exact + fuzzy match, so "riley re id" / "rilei reid" / "riley-reid" all match) and a known-bad-domain list, plus tunable category word-sets and a whitelist.
* **Kiosk block screen** — when a match is detected in a browser window, the window is minimized and a full-screen "Site Blocked" overlay is shown (no "add time" escape hatch). Navigate away and it stops returning.
* **Tamper-evident history** — every block, integrity check, and decommission is written to a hash-chained log. Deleting or rewriting history breaks the chain; list files are checksum-verified at startup and every 2 hours.
* **Deliberate decommission** — the Settings → Filter danger zone disables the filter only through a typed-confirmation flow that writes a permanent record to the local history.
* **Disabled by default** — turn it on in Settings → Filter.

> Detection works from browser window titles (the only signal available on
> Wayland/X11 without a browser extension): search queries are read from
> search-engine title formats, domains when the title carries one, and
> category words from page titles. A browser companion extension (real tab
> URLs) is planned as a fidelity upgrade.
```

Renumber the following sections ("### 5. Settings & Controls" → "### 6. Settings & Controls", "### 6. 100% Private" → "### 7. 100% Private & Local Storage").

In the "Settings & Controls" section, add a bullet:

```markdown
* **Filter**: Content Filter enable toggle, list status (counts, integrity), and the decommission danger zone.
```

- [ ] **Step 2: Add the build helper step**

In "Building from Source (Developers)", after step 3 (compile the daemon), add:

```markdown
# 4. (Optional) Compile the small C helpers
cc -O2 -Wall -Wextra -std=c99 -o build/linux/x64/release/bundle/screenguard-sd-notify src/sd_notify.c

# 5. (Optional) Fetch the Content Filter list binaries (public data repo)
tools/fetch_lists.sh
```

(Renumber the existing step 4 "Create .deb and .rpm packages" to step 6.)

- [ ] **Step 3: Verify the README renders and no private references leaked**

Run (substitute the actual upstream project name for `UPSTREAM_NAME` — it is deliberately not written into this repo):

```bash
UPSTREAM_NAME=<UPSTREAM_PROJECT_NAME>
grep -ri "$UPSTREAM_NAME" README.md || echo "clean"
```

Expected: `clean`. (The spec and this plan are internal working docs under `docs/superpowers/`; the public-facing surface is `README.md`.)

- [ ] **Step 4: Run the full suite one last time**

Run: `flutter analyze && flutter test`
Expected: no new issues; all pass.

- [ ] **Step 5: Commit**

```bash
git add README.md
git commit -m "docs: Content Filter feature section in README"
```

---

## Post-plan: manual verification checklist (not a task)

After all tasks land, verify on a real machine:

1. `systemctl --user restart screenguard` — daemon starts, stderr shows `content filter: lists loaded`.
2. Settings → Filter: toggle ON; List Status shows counts + `Integrity: OK`.
3. Open Firefox, search `rilei re id` on Google → window minimizes, "Site Blocked" overlay appears, `filter_events` gains a `block` row (rule `pornstar_fuzzy`).
4. Navigate to a clean page → overlay stops returning within ~5s.
5. `kill -9` the daemon → systemd brings it back within ~90s (check `journalctl --user -u screenguard`).
6. Tamper test (history chain): stop the daemon, edit a row out-of-band (`sqlite3 ~/.local/share/screenguard/usage.db "UPDATE filter_events SET rule='hacked' WHERE id=2;"`), restart the daemon. `FilterService.init()` re-verifies the chain at startup, so `filter_events` gains a `tamper` row (`chain verification failed: ...`) and Settings → Filter shows `History chain: BROKEN`.
7. Tamper test (list files): stop the daemon, edit `~/.local/share/screenguard/lists/whitelist.txt`, restart. The 2-hour `verifyIntegrity` (and the next `evaluate`) records a `tamper` row (`checksum mismatch: whitelist.txt`) and Settings → Filter shows `Integrity: FAILED`.
8. Decommission via Settings → Filter → type `DECOMMISSION` → filter disabled, permanent `decommission` row present.
