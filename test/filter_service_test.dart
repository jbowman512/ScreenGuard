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
    ensureSqliteLoaded();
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

  test('consecutive blocked ticks record one row; clean title resets', () {
    db.setFilterEnabled(true);
    for (var i = 0; i < 5; i++) {
      expect(svc.evaluate('firefox', 'Welcome — bad.example'), isNotNull);
    }
    var blocks = db.filterEvents().where((e) => e['kind'] == 'block');
    expect(blocks, hasLength(1));
    // A clean title resets the dedup key.
    expect(svc.evaluate('firefox', 'Weekly Report — Mozilla Firefox'), isNull);
    // Re-blocking records again.
    expect(svc.evaluate('firefox', 'Welcome — bad.example'), isNotNull);
    blocks = db.filterEvents().where((e) => e['kind'] == 'block');
    expect(blocks, hasLength(2));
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
            ((e['detail'] as String?)?.contains('chain verification') ??
                false)),
        isTrue);
  });

  test('init with malformed lists dir does not throw; filter disabled', () {
    final badDir = Directory('${tmp.path}/badlists')..createSync();
    File('${badDir.path}/categories.json').writeAsStringSync('not valid json');
    final bad = FilterService(
        db: db, resolver: AppResolver(), listsDir: badDir.path);
    expect(() => bad.init(), returnsNormally);
    expect(bad.loadError, isNotNull);
    expect(bad.status()['loaded'], isFalse);
    expect(bad.evaluate('firefox', 'x'), isNull);
  });

  test('verifyIntegrity mismatch flips status checksumsOk to false', () {
    expect(svc.status()['checksumsOk'], isTrue);
    File('${tmp.path}/lists/whitelist.txt')
        .writeAsStringSync('nakedeye\ntampered\n');
    svc.verifyIntegrity();
    expect(svc.status()['checksumsOk'], isFalse);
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

  test('populated /usr/local/opt/screenguard/lists loads without explicit listsDir',
      () {
    // The --system install prefix. Requires write access to /usr/local;
    // skip (not fail) where that is not possible.
    const dir = '/usr/local/opt/screenguard/lists';
    final d = Directory(dir);
    if (d.existsSync()) {
      markTestSkipped('$dir already exists (real install); not clobbering');
      return;
    }
    try {
      d.createSync(recursive: true);
    } catch (_) {
      markTestSkipped('$dir is not creatable in this environment');
      return;
    }
    try {
      File('$dir/categories.json').writeAsStringSync(
          '{"EXPLICIT":["porn"],"NUDITY":["naked"],"PERSON":["girl"],"SEXUAL_INTENT":["sexy"]}');
      File('$dir/whitelist.txt').writeAsStringSync('nakedeye\n');
      final p = sqlite3.open('$dir/pornstars.db');
      p.execute(
          'CREATE TABLE pornstars (name TEXT NOT NULL PRIMARY KEY) WITHOUT ROWID');
      p.execute("INSERT INTO pornstars VALUES ('rileyreid')");
      p.execute('CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT)');
      p.execute("INSERT INTO meta VALUES ('built_at', '2026-12-06T00:00:00Z')");
      p.dispose();
      final dom = sqlite3.open('$dir/domains.db');
      dom.execute(
          'CREATE TABLE domains (domain TEXT NOT NULL PRIMARY KEY) WITHOUT ROWID');
      dom.execute("INSERT INTO domains VALUES ('bad.example')");
      dom.execute('CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT)');
      dom.execute("INSERT INTO meta VALUES ('built_at', '2026-12-06T00:00:00Z')");
      dom.dispose();

      final bare = FilterService(db: db, resolver: AppResolver());
      bare.init();
      expect(bare.loadError, isNull);
      expect(bare.status()['loaded'], isTrue);
      expect(bare.status()['domainCount'], 1);
    } finally {
      try {
        d.deleteSync(recursive: true);
      } catch (_) {}
    }
  });
}
