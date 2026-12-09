/// Hash chain over the `filter_events` table.
///
/// Each row carries the previous row's hash; a verifier walking the table
/// detects edits and non-head deletions or reorderings of retained rows.
/// Anchoring at the oldest retained row, head-truncation and a full wipe
/// are not detectable (prune-safety); quiet tampering with history is.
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
///
/// Anchors at the oldest retained row: the first row's hash is checked
/// against its own stored `prev_hash`, which may point to a pruned row, so a
/// chain that has been pruned at the head still verifies.
int? verifyChain(List<Map<String, Object?>> rows) {
  for (var i = 0; i < rows.length; i++) {
    final row = rows[i];
    final id = row['id'] as int;
    final at = row['at'] as String;
    final kind = row['kind'] as String;
    final hash = row['hash'] as String;
    final prevHash =
        i == 0 ? row['prev_hash'] as String : rows[i - 1]['hash'] as String;
    if (i > 0 && row['prev_hash'] != prevHash) return id;
    final expected = FilterEventHasher.compute(
      prevHash: prevHash,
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
  }
  return null;
}
