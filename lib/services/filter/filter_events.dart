/// Hash chain over the `filter_events` table.
///
/// Each row carries the previous row's hash; a verifier walking the table
/// fails on any gap, edit, or deletion. This is the tamper-evidence core of
/// the Content Filter: quiet tampering with history is detectable.
library;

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
