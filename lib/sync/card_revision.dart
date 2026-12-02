import 'dart:convert';

import 'package:uuid/uuid.dart';

typedef Json = Map<String, dynamic>;
typedef FieldVersions = Map<String, List<String>>;

const samples = {
  'sample-walk',
  'sample-ideas',
  'sample-meeting',
  'sample-morning',
};
final _uuidPattern = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
);
bool isCardId(String value) =>
    samples.contains(value) || _uuidPattern.hasMatch(value);
bool isDriveId(Object? value) =>
    value is String && RegExp(r'^[A-Za-z0-9_-]{1,256}$').hasMatch(value);

class SyncFormatException implements Exception {
  const SyncFormatException();
}

class CardRevision {
  CardRevision(this.id, this.card, this.device, this.values, this.parents);
  final String id, card, device;
  final Json values;
  final FieldVersions parents;
  bool get deleted => values['deleted'] == true;

  factory CardRevision.local(
    String card,
    String device,
    Json values,
    FieldVersions heads,
  ) {
    return CardRevision(const Uuid().v4(), card, device, values, {
      for (final field in values.keys) field: heads[field] ?? [],
    });
  }

  Json toJson() => {
    'version': values.containsKey('archived') ? 2 : 1,
    'id': id,
    'card': card,
    'device': device,
    'values': values,
    'parents': parents,
  };

  factory CardRevision.parse(String source) {
    final json = jsonDecode(source) as Json;
    final version = json['version'];
    if (version != 1 && version != 2) throw const SyncFormatException();
    final id = json['id'] as String,
        card = json['card'] as String,
        device = json['device'] as String;
    final values = json['values'] as Json;
    final parents = json['parents'] as Json;
    if (!_uuidPattern.hasMatch(id) ||
        !_uuidPattern.hasMatch(device) ||
        !isCardId(card) ||
        values.isEmpty ||
        (version == 2) != values.containsKey('archived') ||
        values.length != parents.length) {
      throw const FormatException('Invalid revision');
    }
    for (final field in values.keys) {
      final v = values[field];
      final valid = switch (field) {
        'title' || 'transcript' => v is String,
        'saved' || 'archived' => v is bool,
        'deleted' => v == true && values.length == 1,
        'record' =>
          !samples.contains(card) &&
              v is Json &&
              v['seconds'] is int &&
              v['seconds'] >= 0 &&
              v['createdAt'] is String &&
              DateTime.tryParse(v['createdAt']) != null,
        'audio' =>
          !samples.contains(card) &&
              v is Json &&
              isDriveId(v['file']) &&
              const {'wav', 'caf'}.contains(v['ext']) &&
              v['size'] is int &&
              v['size'] > 0 &&
              v['sha256'] is String &&
              RegExp(r'^[a-f0-9]{64}$').hasMatch(v['sha256']),
        _ => false,
      };
      if (!valid ||
          parents[field] is! List ||
          !(parents[field] as List).every(
            (p) => p is String && p != id && _uuidPattern.hasMatch(p),
          )) {
        throw const FormatException('Invalid card field');
      }
    }
    return CardRevision(id, card, device, values, {
      for (final k in values.keys) k: List<String>.from(parents[k]),
    });
  }
}

/// Per-field causal heads. Read order and device timestamps never choose a winner.
class CardHistory {
  CardHistory(Iterable<CardRevision> input) {
    final revisions = {for (final op in input) op.id: op};
    deleted = revisions.values.any((op) => op.deleted);
    if (deleted) return;
    final remaining = Map.of(revisions);
    final applied = <String>{};
    final overridden = <String, Set<String>>{};
    while (remaining.isNotEmpty) {
      final ready = remaining.values
          .where(
            (op) =>
                op.parents.values.expand((ids) => ids).every(applied.contains),
          )
          .toList();
      if (ready.isEmpty) {
        incomplete = true;
        break;
      }
      for (final op in ready) {
        for (final field in op.values.keys) {
          (heads[field] ??= {})[op.id] = op.values[field];
          (overridden[field] ??= {}).addAll(op.parents[field]!);
        }
        applied.add(op.id);
        remaining.remove(op.id);
      }
    }
    for (final field in heads.keys) {
      heads[field]!.removeWhere((id, _) => overridden[field]!.contains(id));
    }
  }
  late final bool deleted;
  bool incomplete = false;
  final Map<String, Map<String, dynamic>> heads = {};
  FieldVersions get versions => {
    for (final f in heads.keys) f: heads[f]!.keys.toList()..sort(),
  };
  List<dynamic> choices(String field) {
    final values = heads[field];
    if (values == null) return [];
    return {for (final id in values.keys.toList()..sort()) values[id]}.toList();
  }

  dynamic value(String field) =>
      (field == 'saved' || field == 'archived') && choices(field).contains(true)
      ? true
      : choices(field).firstOrNull;
}
