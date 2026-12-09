// Pure content-filter matching core.
//
// No I/O in the decision functions: FilterState is built by callers and
// passed in. Everything here is synchronous and side-effect free so the
// test suite stays fast and offline.

import 'dart:convert';
import 'dart:io';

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
  final tokens = RegExp(r'[a-z0-9]+')
      .allMatches(query.toLowerCase())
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
    late final Map<String, Set<String>> categories;
    try {
      final categoriesRaw =
          jsonDecode(catsPath.readAsStringSync()) as Map<String, dynamic>;
      const required = {'EXPLICIT', 'NUDITY', 'PERSON', 'SEXUAL_INTENT'};
      final missing = required.difference(categoriesRaw.keys.toSet());
      if (missing.isNotEmpty) {
        throw FilterLoadException('categories.json missing keys: $missing');
      }
      categories = <String, Set<String>>{
        for (final e in categoriesRaw.entries)
          e.key: (e.value as List).map((d) => d as String).toSet(),
      };
    } on FilterLoadException {
      rethrow;
    } catch (e) {
      throw FilterLoadException('malformed categories.json: $e');
    }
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
    final db = sqlite3.open(path, mode: OpenMode.readOnly);
    try {
      final rows = db.select('SELECT $column FROM $table');
      final set = rows.map((r) => r.columnAt(0) as String).toSet();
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
