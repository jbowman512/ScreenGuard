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
  Future<WindowInfo> getActiveWindow() async =>
      const WindowInfo(app: 'unknown', rawClass: 'unknown');
  @override
  Future<int> getIdleMs() async => 0;
  @override
  Future<bool> minimizeActiveWindow() async => false;
  @override
  Future<bool> closeActiveWindow() async => false;
  @override
  Future<bool> switchAwayFromActiveWindow() async => false;
}

void main() {
  late Directory tmp;
  late DatabaseService db;
  late FilterService svc;
  late Tracker tracker;

  setUp(() {
    ensureSqliteLoaded();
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
