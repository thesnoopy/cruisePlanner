part of 'local_persistence.dart';

const _current = 'cruises_json_v3';
const _fallback = 'cruises_json_v1';
const _baseline = 'cruises_sync_baseline_v3';
const _oldBaseline = 'cruises_sync_baseline_v1';
const _metadata = 'document_store_v1';
const _keys = [_current, _fallback, _baseline, _oldBaseline, _metadata];

/// Evidence must come from outside these five preferences. A missing key
/// cannot prove either a fresh installation or an unused legacy domain.
enum InstallationEvidence { unknown, verifiedFresh, verifiedLegacy }

typedef LegacyReader = Future<LegacySnapshot> Function();

class LegacySnapshot {
  LegacySnapshot(Map<String, Object?> values, {
    required this.installation,
    this.cruisesNeverUsed = false,
    this.documentsNeverUsed = false,
  }) : _values = Map.unmodifiable({
    for (final key in _keys)
      if (values.containsKey(key)) key: _freeze(values[key]),
  });

  final InstallationEvidence installation;
  final bool cruisesNeverUsed;
  final bool documentsNeverUsed;
  final Map<String, Object?> _values;

  /// The cutover owner must exclude all legacy writers for the entire call
  /// to migrate, including recovery. Reload the cache on each source check.
  static Future<LegacySnapshot> capture(SharedPreferences preferences, {
    required InstallationEvidence installation,
    bool cruisesNeverUsed = false,
    bool documentsNeverUsed = false,
  }) async {
    await preferences.reload();
    return LegacySnapshot({
      for (final key in _keys)
        if (preferences.containsKey(key)) key: preferences.get(key),
    }, installation: installation, cruisesNeverUsed: cruisesNeverUsed,
        documentsNeverUsed: documentsNeverUsed);
  }

  _Json get _fingerprints => {
    for (final key in _keys)
      key: _values.containsKey(key) ? _digest(_values[key]) : null,
  };

  String? _select(String primary, String secondary) =>
      _values.containsKey(primary) ? primary :
      _values.containsKey(secondary) ? secondary : null;

  dynamic _read(String key) {
    final raw = _values[key];
    final text = _id(raw);
    final dynamic decoded;
    try {
      decoded = jsonDecode(text);
    } on FormatException {
      throw const FormatException('Malformed legacy preference');
    }
    // jsonDecode keeps only the last occurrence of a repeated property.
    // Each colon outside a JSON string must still have a decoded member.
    int members(Object? node) {
      if (node is _Json) return node.length + members(node.values);
      if (node is Iterable) {
        return node.fold<int>(0, (total, child) => total + members(child));
      }
      return 0;
    }
    final tokens = RegExp(r'"(?:[^"\\]|\\.)*"|:').allMatches(text);
    _check(tokens.where((token) => token[0] == ':').length == members(decoded));
    return decoded;
  }

  List<Cruise> _decode(String key) {
    final Object? data = _read(key);
    final Object? payload;
    if (key == _fallback && data is _Json &&
        !data.containsKey('cruises') && !data.containsKey('schemaVersion')) {
      // Only CruiseRepository used these two older v1 shapes.
      _check(data.isNotEmpty);
      if (data.containsKey('id')) {
        payload = <_Json>[data];
      } else {
        for (final entry in data.entries) {
          _check(_object(entry.value)['id'] == entry.key);
        }
        payload = data.values.toList();
      }
    } else if (data is List && key == _baseline) {
      payload = <String, dynamic>{'schemaVersion': 3, 'cruises': data};
    } else {
      payload = data;
    }
    if (payload is _Json) {
      _check(payload.keys.every((key) => key == 'schemaVersion' || key == 'cruises'));
    }
    final result = decodeCruisePersistenceData(payload).cruises;
    // Do not silently normalize ambiguous document associations.
    final raw = _list(payload is List ? payload : _object(payload)['cruises']);
    for (final cruise in raw) {
      for (final owner in <dynamic>[
        cruise, ...?cruise['route'], ...?cruise['travel'], ...?cruise['excursions'],
      ]) {
        final ids = _ids(owner['documentIds'] ?? []);
        _check(ids.every((id) => id.trim() == id));
      }
    }
    return result;
  }

  LocalDraft _convert() {
    final local = _select(_current, _fallback);
    final baseline = _select(_baseline, _oldBaseline);
    final hasRecords = _values.containsKey(_metadata);
    if (installation == InstallationEvidence.verifiedFresh) {
      _check(_values.isEmpty);
    } else {
      _check(installation == InstallationEvidence.verifiedLegacy &&
          (local != null || hasRecords) &&
          (local != null || (cruisesNeverUsed && baseline == null)) &&
          (hasRecords || documentsNeverUsed));
    }
    final cruises = local == null ? <Cruise>[] : _decode(local);
    final prior = baseline == null ? null : _decode(baseline);
    final records = <DocumentRecord>[];
    if (hasRecords) {
      final data = _object(_read(_metadata), 'records');
      records.addAll(DocumentRecord.decodeCollection(
        _list(data['records']),
        validateRecord: (raw, record) => _check(raw['id'] == record.id),
      ).values);
    }
    final draft = LocalDraft._(cruises, records, {
      'installation': installation.name,
      'sources': _fingerprints,
      'legacyBaseline': prior == null ? null : cruiseStoragePayload(prior)['cruises'],
    });

    // A legacy baseline may already have advanced past the saved local
    // snapshot. Keep both versions, even for apparently equal resources.
    final current = {for (final row in cruises) row.id: row.toMap()};
    final previous = {for (final row in prior ?? <Cruise>[]) row.id: row.toMap()};
    for (final id in <String>{...current.keys, ...previous.keys}) {
      final reason = !previous.containsKey(id) ? 'noBaseline'
          : !current.containsKey(id) ? 'baselineOnly'
          : _same(current[id], previous[id]) ? 'verifyBaseline' : 'divergent';
      draft.cruisePending.add(_review('cruise', id, reason));
    }
    if (hasRecords) {
      draft.documentPending.add(_review('metadata', _metadata, 'reconcile'));
    }
    for (final record in records.where((row) => row.deleted)) {
      final id = record.id;
      draft.decisions.add({
        'id': 'legacy-delete:$id', 'document': id,
        'origin': 'legacy', 'action': 'delete', 'predecessors': [],
        'confirmedUtc': null, 'retainUntilUtc': null,
      });
    }
    return draft;
  }
}

_Json _review(String kind, String resource, String reason) => {
  'id': 'legacy:$kind:$resource', 'remote': null, 'epoch': null,
  'resource': resource, 'revision': 1, 'operation': reason, 'attempt': 0,
  'nextUtc': null, 'failure': null, 'uncertain': false, 'expectedHash': null,
};

void _validateMigration(_Json migration) {
  _object(migration, 'installation sources legacyBaseline');
  final sources = _object(migration['sources'], _keys.join(' '));
  for (final value in sources.values) {
    if (value != null) _sha(value);
  }
  final fresh = sources.values.every((value) => value == null);
  _check(migration['installation'] == (fresh
      ? InstallationEvidence.verifiedFresh.name
      : InstallationEvidence.verifiedLegacy.name));
  final hasBaseline = sources[_baseline] != null || sources[_oldBaseline] != null;
  _check(hasBaseline == (migration['legacyBaseline'] != null));
  if (hasBaseline) _cruises(migration['legacyBaseline']);
}

Future<LocalSnapshot> _migrated(
    LegacyReader read, _Originals originals, String id) async {
  final source = await read();
  final draft = source._convert();
  final inventory = await originals.inventory(draft.records);
  if (source.installation == InstallationEvidence.verifiedFresh) {
    _check(inventory.isEmpty);
  }
  final records = DocumentRecord.storagePayload(draft.records)['records'];
  final cruises = cruiseStoragePayload(draft.cruises)['cruises'];
  final owners = _owners(cruises, records);
  final unresolved = <String>{
    for (final owner in owners)
      if (owner['unresolved'] == true) _id(owner['document']),
  };
  final active = <String>{
    for (final owner in owners)
      if (owner['historical'] == false) _id(owner['document']),
  };
  final missing = <String>{};
  for (final row in inventory) {
    final path = _id(row['path']);
    if (row['status'] == 'unclaimed') {
      draft.documentPending.add(_review('file', path, 'unclaimed'));
    }
    if (row['status'] == 'missing') missing.add(path);
  }
  for (final record in draft.records) {
    final reason = missing.contains(record.localRelativePath) ? 'missing'
        : unresolved.contains(record.id) ? 'conflictingLink'
        : record.deleted ? 'unconfirmedDeletion'
        : !active.contains(record.id) ? 'unlinked' : 'reconcile';
    draft.documentPending.add(_review('document', record.id, reason));
    unresolved.remove(record.id);
  }
  for (final key in unresolved) {
    draft.documentPending.add(_review('document', key, 'missingMetadata'));
  }
  return _build(null, draft, id, inventory);
}
