import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:screenguard/services/db.dart' show ensureSqliteLoaded;
import 'package:screenguard/services/filter/list_engine.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('sg_lists');
    ensureSqliteLoaded();
  });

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

  test('invalid json in categories.json raises FilterLoadException', () {
    // Dbs exist so the only possible failure is the categories parse.
    writeLists();
    File('${tmp.path}/categories.json').writeAsStringSync('not valid json');
    expect(() => FilterState.load(listsDir: tmp.path),
        throwsA(isA<FilterLoadException>()));
  });

  test('non-list category value raises FilterLoadException', () {
    writeLists();
    File('${tmp.path}/categories.json').writeAsStringSync(
        '{"EXPLICIT":"not-a-list","NUDITY":["naked"],'
        '"PERSON":["girl"],"SEXUAL_INTENT":["sexy"]}');
    expect(() => FilterState.load(listsDir: tmp.path),
        throwsA(isA<FilterLoadException>()));
  });

  test('non-string category entry raises FilterLoadException', () {
    writeLists();
    File('${tmp.path}/categories.json').writeAsStringSync(
        '{"EXPLICIT":[123],"NUDITY":["naked"],'
        '"PERSON":["girl"],"SEXUAL_INTENT":["sexy"]}');
    expect(() => FilterState.load(listsDir: tmp.path),
        throwsA(isA<FilterLoadException>()));
  });
}
