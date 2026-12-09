/// Orchestrates the Content Filter: list loading, integrity checksums,
/// browser gating, and the per-tick evaluate call from the Tracker.
///
/// The Tracker calls [evaluate] once per 3s tick with the active window's
/// app id and title. A non-null result means "block now"; the service has
/// already recorded the chained `block` row.
library;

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
  String? _lastBlockKey;
  final Map<String, String> _checksums = {};
  int _lastVerifyMs = 0;
  bool _chainOk = true;
  bool _integrityOk = true;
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
      '/usr/local/opt/screenguard/lists',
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
    if (!result.blocked) {
      _lastBlockKey = null;
      return null;
    }

    final key = '$app|${result.rule}|${result.matchedTerm}';
    if (_lastBlockKey != key) {
      db.recordFilterEvent('block',
          app: app,
          domain: parsed.domain,
          rule: result.rule,
          matchedTerm: result.matchedTerm,
          title: title);
      _lastBlockKey = key;
    }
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
        _integrityOk = false;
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
      'checksumsOk': state != null &&
          _integrityOk &&
          _checksums.values.every((v) => v.isNotEmpty),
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
      final db2 = sqlite3.open(f.path, mode: OpenMode.readOnly);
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
