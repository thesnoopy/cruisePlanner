part of 'local_persistence.dart';

typedef _Json = Map<String, dynamic>;

const _cruiseStorage = 1;
const _documentStorage = 1;
const _cruiseSchema = 5;
const _historySchema = 6;
const _documentSchema = 1;
const _recoveryVersion = 1;
const _pretty = JsonEncoder.withIndent('  ');

void _check(bool condition) {
  if (!condition) throw const FormatException('Inconsistent local state');
}

String _hash(List<int> bytes) => sha256.convert(bytes).toString();
String _digest(Object? data) => _hash(utf8.encode(jsonEncode(data)));
bool _same(Object? a, Object? b) => jsonEncode(a) == jsonEncode(b);

String _id(Object? value) {
  if (value is! String || value.trim().isEmpty) {
    throw const FormatException('Invalid identity');
  }
  return value;
}

void _sha(Object? value) =>
    _check(RegExp(r'^[0-9a-f]{64}$').hasMatch(_id(value)));

int _number(Object? value, {int minimum = 0}) {
  if (value is! int || value < minimum) {
    throw const FormatException('Invalid counter');
  }
  return value;
}

_Json _object(Object? value, [String? keys]) {
  if (value is! _Json) throw const FormatException('Invalid object');
  if (keys != null) {
    final names = keys.split(' ');
    _check(value.length == names.length && names.every(value.containsKey));
  }
  return value;
}

List<dynamic> _list(Object? value) {
  if (value is! List) throw const FormatException('Invalid list');
  return value;
}

Set<String> _ids(Object? value) {
  final items = _list(value);
  final ids = items.map(_id).toSet();
  _check(ids.length == items.length);
  return ids;
}

dynamic _freeze(dynamic value) {
  if (value is List) return List<dynamic>.unmodifiable(value.map(_freeze));
  if (value is _Json) {
    return Map<String, dynamic>.unmodifiable(
      value.map((key, item) => MapEntry(key, _freeze(item))),
    );
  }
  return value;
}

// Schema 5 adds local revision and link history around Package A aggregate
// rows. Never feed an unknown envelope version to the v4 migration reader.
List<Cruise> _cruises(Object? value) {
  final data = decodeCruisePersistenceData({
    'schemaVersion': currentCruiseSchemaVersion,
    'cruises': _list(value),
  });
  _check(_same(value, cruiseStoragePayload(data.cruises)['cruises']));
  return data.cruises;
}

List<DocumentRecord> _documents(Object? value) {
  final records = DocumentRecord.decodeCollection(_list(value)).values.toList();
  _check(_same(value, DocumentRecord.storagePayload(records)['records']));
  return records;
}

/// Both maps are deeply immutable. Domain readers always return detached rows,
/// even for legacy models with mutable nested lists or payment sets.
class LocalSnapshot {
  LocalSnapshot._(_Json cruises, _Json documents)
      : cruiseState = _freeze(cruises) as _Json,
        _documentState = _freeze(documents) as _Json,
        publicationPending = false;

  LocalSnapshot._pending(LocalSnapshot selected, {required bool switched})
      : cruiseState = selected.cruiseState,
        _documentState = switched ? null : selected.documentState,
        publicationPending = true;

  final Map<String, dynamic> cruiseState;
  final Map<String, dynamic>? _documentState;

  /// Read-only recovery view. After a pointer switch the new document
  /// state and its receipts remain unavailable until publication verifies.
  final bool publicationPending;
  bool get documentsAvailable => _documentState != null;
  Map<String, dynamic> get documentState => _documentState ??
      (throw StateError('Document publication awaits original verification'));
  int get revision => cruiseState['revision'] as int;
  String get commitId => cruiseState['commitId'] as String;
  List<Cruise> get cruises => _cruises(cruiseState['cruises']);
  List<DocumentRecord> get records => _documents(documentState['records']);
}

/// Created only inside the writer from the full verified snapshot. Recovery
/// rows are JSON values with closed schemas checked on both write and read.
class LocalDraft {
  LocalDraft._(this.cruises, this.records, this._migration);

  static List<_Json> _copy(Object? rows) =>
      _list(jsonDecode(jsonEncode(rows))).cast<_Json>();

  factory LocalDraft._from(LocalSnapshot source) {
    final c = source.cruiseState;
    final d = source.documentState;
    return LocalDraft._(
      source.cruises.toList(),
      source.records.toList(),
      _object(c['migration']),
    )
      ..links = _copy(c['links'])
      ..editHistory = _copy(c['editHistory'] ?? [])
      ..cruiseRemotes = _copy(c['remotes'])
      ..documentRemotes = _copy(d['remotes'])
      ..decisions = _copy(d['decisions'])
      ..receipts = _copy(d['receipts'])
      ..cruisePending = _copy(c['pending'])
      ..documentPending = _copy(d['pending']);
  }

  // Capture the synchronous proposal before the first filesystem await.
  LocalDraft _detach() => LocalDraft._(
    _cruises(cruiseStoragePayload(cruises)['cruises']),
    records.toList(),
    _migration,
  )
    ..links = _copy(links)
    ..editHistory = _copy(editHistory)
    ..cruiseRemotes = _copy(cruiseRemotes)
    ..documentRemotes = _copy(documentRemotes)
    ..decisions = _copy(decisions)
    ..receipts = _copy(receipts)
    ..cruisePending = _copy(cruisePending)
    ..documentPending = _copy(documentPending);

  final List<Cruise> cruises;
  List<Map<String, dynamic>> get ownerReferences => _owners(
      [for (final c in cruises) c.toMap()],
      [for (final r in records) r.toJson()]);
  final _requiredOriginals = <String>{};

  void verifyOnReplay(String id) => _requiredOriginals.add(id);

  List<Map<String, dynamic>> editHistory = [];
  final List<DocumentRecord> records;
  final _Json _migration;
  List<Map<String, dynamic>> links = [];
  List<Map<String, dynamic>> decisions = [];
  List<Map<String, dynamic>> receipts = [];
  List<Map<String, dynamic>> cruiseRemotes = [];
  List<Map<String, dynamic>> documentRemotes = [];
  List<Map<String, dynamic>> cruisePending = [];
  List<Map<String, dynamic>> documentPending = [];
}

List<_Json> _owners(List<dynamic> cruises, List<dynamic> records) {
  final byId = {for (final row in records) row['id']: row};
  final result = <_Json>[];
  for (final cruise in cruises) {
    void visit(_Json owner, String type) {
      final historical =
          cruise['deletedAtUtc'] != null || owner['deletedAtUtc'] != null;
      for (final id in _ids(owner['documentIds'])) {
        final record = byId[id];
        result.add({
          'cruise': cruise['id'],
          'owner': owner['id'],
          'type': type,
          'document': id,
          'historical': historical,
          'unresolved': record == null || (!historical && record['deleted']),
        });
      }
    }

    visit(cruise as _Json, 'cruise');
    for (final item in cruise['excursions']) {
      visit(item, 'excursion');
    }
    for (final item in cruise['travel']) {
      visit(item, 'travel');
    }
    for (final item in cruise['route']) {
      visit(item, item['type'] == 'port' ? 'portCall' : 'seaDay');
    }
  }
  return result;
}

Map<String, dynamic> _index(Object? rows) {
  final index = <String, dynamic>{};
  for (final item in _list(rows)) {
    final id = _id(_object(item)['id']);
    _check(!index.containsKey(id));
    index[id] = item;
  }
  return index;
}

void _time(Object? value) {
  if (value == null) return;
  final time = tryParsePersistedDateTime(_id(value));
  _check(time != null && time.isUtc);
}

void _validateWork(_Json state, {required bool documents}) {
  final revision = _number(state['revision'], minimum: 1);
  final remotes = <String>{};
  for (final entry in _list(state['remotes'])) {
    final row = _object(entry, documents
        ? 'remote epoch revision validator baseline'
        : 'remote epoch cruise revision validator baseline');
    final remote = _id(row['remote']);
    final key = documents ? null : _id(row['cruise']);
    _check(remotes.add(jsonEncode([remote, _number(row['epoch']), key])));
    _check(_number(row['revision']) <= revision);
    if (row['validator'] != null) _id(row['validator']);
    if (documents) {
      _documents(row['baseline']);
    } else {
      final baseline = _cruises(row['baseline']);
      _check(baseline.length == 1 && baseline.single.id == key);
    }
  }
  for (final item in _index(state['pending']).values) {
    final row = _object(item, 'id remote epoch resource revision operation '
        'attempt nextUtc failure uncertain expectedHash');
    _id(row['resource']);
    _id(row['operation']);
    if (row['remote'] == null) {
      _check(row['epoch'] == null);
    } else {
      _id(row['remote']);
      _number(row['epoch']);
    }
    _check(_number(row['revision'], minimum: 1) <= revision);
    _number(row['attempt']);
    _time(row['nextUtc']);
    if (row['failure'] != null) _id(row['failure']);
    _check(row['uncertain'] is bool);
    if (row['expectedHash'] != null) _sha(row['expectedHash']);
  }
}

void _validateHistory(_Json c, _Json d) {
  final documents = _index(d['records']);
  final owners = <String, String>{};
  for (final cruise in _list(c['cruises'])) {
    for (final item in [
      cruise, ...cruise['travel'], ...cruise['excursions'], ...cruise['route'],
    ]) {
      owners[_id(item['id'])] = _id(cruise['id']);
    }
  }
  for (final item in _index(c['links']).values) {
    final row = _object(item, 'id cruise owner document action');
    _check(owners[_id(row['owner'])] == _id(row['cruise']));
    _id(row['document']);
    _check(const ['link', 'unlink'].contains(row['action']));
  }
  final decisions = <String, String>{};
  final deleted = <String>{};
  for (final item in _index(d['decisions']).values) {
    final row = _object(item, 'id document origin action predecessors '
        'confirmedUtc retainUntilUtc');
    final id = _id(row['document']);
    _check(documents.containsKey(id));
    _id(row['origin']);
    _check(const ['delete', 'restore', 'review', 'relink'].contains(row['action']));
    if (row['action'] == 'delete') deleted.add(id);
    _check(_ids(row['predecessors']).every((key) => decisions[key] == id));
    decisions[_id(row['id'])] = id;
    _time(row['confirmedUtc']);
    _time(row['retainUntilUtc']);
    if (row['retainUntilUtc'] != null) {
      final start = DateTime.parse(_id(row['confirmedUtc']));
      final end = DateTime.parse(_id(row['retainUntilUtc']));
      _check(end.difference(start).inDays >= 365);
    }
  }
  for (final record in documents.values) {
    _check(record['deleted'] == false || deleted.contains(record['id']));
  }
  for (final item in _index(d['receipts']).values) {
    final row = _object(item, 'id item owner document urlCommitted pdfCommitted');
    _id(row['item']);
    _check(owners.containsKey(_id(row['owner'])));
    _check(row['urlCommitted'] is bool && row['pdfCommitted'] is bool);
    if (row['document'] != null || row['pdfCommitted'] == true) {
      _check(documents.containsKey(_id(row['document'])));
    }
  }
}

// Publication verifies new PDF receipts and every new original obligation.
// Historical receipts remain valid evidence after later file loss.
Set<String> _newPdfOriginals(_Json? previous, _Json current) {
  final historical = _index(previous?['receipts'] ?? const []);
  final ids = <String>{
    for (final row in _list(current['receipts']))
      if (row['pdfCommitted'] == true && !historical.containsKey(row['id']))
        _id(row['document']),
  };
  final pdfIds = {...ids};
  final records = _index(current['records']);
  final priorWork = _index(previous?['pending'] ?? []);
  for (final row in _list(current['pending'])) {
    if (row['operation'] == 'publishOriginal' &&
        !priorWork.containsKey(row['id'])) {
      final id = _id(row['resource']);
      final record = _object(records[id]);
      _check(row['expectedHash'] == _id(record['contentHash']).toLowerCase() &&
          row['revision'] == current['revision'] && record['deleted'] == false);
      ids.add(id);
    }
  }
  if (ids.isEmpty) return ids;
  final verified = <String>{
    for (final row in _list(current['inventory']))
      if (row['status'] == 'verified') _id(row['path']),
  };
  for (final id in ids) {
    final record = _object(records[id]);
    _check((!pdfIds.contains(id) || record['kind'] == 'pdf') &&
        verified.contains(record['localRelativePath']));
  }
  return ids;
}

void _validateState(_Json c, _Json d, String id, int revision) {
  const common = 'storageVersion schemaVersion commitId revision';
  final extended = c['schemaVersion'] == _historySchema;
  const keys = '$common cruises revisions links remotes pending migration';
  _object(c, extended ? '$keys editHistory' : keys);
  _object(d, '$common records documentRevision owners inventory decisions '
      'receipts remotes pending');
  for (final row in [c, d]) {
    _check(row['commitId'] == id && _number(row['revision']) == revision);
  }
  _check(_number(c['storageVersion']) == _cruiseStorage &&
      (_number(c['schemaVersion']) == _cruiseSchema || extended) &&
      _number(d['storageVersion']) == _documentStorage &&
      _number(d['schemaVersion']) == _documentSchema);
  _cruises(c['cruises']);
  _documents(d['records']);
  final revisions = _object(c['revisions']);
  final cruises = _index(c['cruises']);
  if (extended) {
    for (final item in _index(c['editHistory']).values) {
      final row = _object(item);
      final cruise = _object(cruises[_id(row['cruise'])]);
      final excursion = _object(_index(cruise['excursions'])[_id(row['excursion'])]);
      _time(_id(row['atUtc']));
      const fields = 'id cruise excursion atUtc';
      if (row.containsKey('stop')) {
        _object(row, '$fields stop');
        _check(!_index(excursion['stops']).containsKey(_id(row['stop'])));
      } else {
        _object(row, '$fields price currency paymentPlan correctedPart');
        _check(row['price'] == null || row['price'] is num);
        _check(row['currency'] == null || row['currency'] is String);
        final plan = ExcursionPaymentPlan.fromMap(_object(row['paymentPlan']));
        _check(_same(plan.toMap(), row['paymentPlan']));
        final index = _number(row['correctedPart']);
        _check(index < plan.parts.length);
        final part = plan.parts[index];
        _check(part.isPaid || part.paidOn != null);
      }
    }
  }
  _check(revisions.length == cruises.length);
  for (final key in cruises.keys) {
    _check(_number(revisions[key], minimum: 1) <= revision);
  }
  _check(_number(d['documentRevision'], minimum: 1) <= revision);
  _check(_same(d['owners'], _owners(c['cruises'], d['records'])));
  _validateInventory(d);
  _validateMigration(_object(c['migration']));
  _validateWork(c, documents: false);
  _validateWork(d, documents: true);
  _validateHistory(c, d);
  if (revision == 1) _newPdfOriginals(null, d);
}

// A complete snapshot is the recovery unit. Filtered lists must never erase
// hidden children or permanent history when proposing a new generation.
Set<String> _preserve(LocalSnapshot base, _Json c, _Json d) {
  final old = base.cruiseState;
  final docs = base.documentState;
  final next = _index(c['cruises']);
  for (final before in _list(old['cruises'])) {
    final after = _object(next[before['id']]);
    _check(before['deletedAtUtc'] == null || after['deletedAtUtc'] != null);
    for (final key in ['excursions', 'route', 'travel', 'locations']) {
      final ids = _index(after[key]);
      for (final child in _list(before[key])) {
        final current = _object(ids[child['id']]);
        _check(child['deletedAtUtc'] == null || current['deletedAtUtc'] != null);
      }
    }
  }
  final records = _index(d['records']);
  for (final before in _list(docs['records'])) {
    final after = _object(records[before['id']]);
    for (final field in ['localRelativePath', 'contentHash', 'byteSize']) {
      _check(before[field] == after[field]);
    }
  }
  void keep(Object? previous, Object? current) {
    final rows = _index(current);
    for (final row in _list(previous)) {
      _check(_same(rows[row['id']], row));
    }
  }

  keep(old['links'], c['links']);
  final history = _list(old['editHistory'] ?? []);
  _check(_same(history, _list(c['editHistory'] ?? []).take(history.length).toList()));
  keep(docs['decisions'], d['decisions']);
  keep(docs['receipts'], d['receipts']);
  // No acknowledgment authority exists until the coordinator is integrated.
  keep(old['pending'], c['pending']);
  keep(docs['pending'], d['pending']);
  _check(_same(old['migration'], c['migration']));
  return _newPdfOriginals(docs, d);
}

LocalSnapshot _build(LocalSnapshot? base, LocalDraft draft, String id,
    List<_Json> inventory) {
  final revision = (base?.revision ?? 0) + 1;
  final previous = base?.cruiseState;
  final docs = base?.documentState;
  final before = _index(previous?['cruises'] ?? []);
  final rows = _list(cruiseStoragePayload(draft.cruises)['cruises']);
  final records = _list(DocumentRecord.storagePayload(draft.records)['records']);
  final c = <String, dynamic>{
    'storageVersion': _cruiseStorage,
    'schemaVersion': draft.editHistory.isEmpty ? _cruiseSchema : _historySchema,
    if (draft.editHistory.isNotEmpty) 'editHistory': draft.editHistory,
    'commitId': id,
    'revision': revision,
    'cruises': rows,
    'revisions': {
      for (final row in rows)
        row['id'] as String: _same(before[row['id']], row)
            ? previous!['revisions'][row['id']]
            : revision,
    },
    'links': draft.links,
    'remotes': draft.cruiseRemotes,
    'pending': draft.cruisePending,
    'migration': draft._migration,
  };
  final d = <String, dynamic>{
    'storageVersion': _documentStorage,
    'schemaVersion': _documentSchema,
    'commitId': id,
    'revision': revision,
    'records': records,
    'documentRevision': docs != null && _same(docs['records'], records) &&
            _same(docs['decisions'], draft.decisions)
        ? docs['documentRevision']
        : revision,
    'owners': _owners(rows, records),
    'inventory': inventory,
    'decisions': draft.decisions,
    'receipts': draft.receipts,
    'remotes': draft.documentRemotes,
    'pending': draft.documentPending,
  };
  _validateState(c, d, id, revision);
  if (base != null) _preserve(base, c, d);
  return LocalSnapshot._(c, d);
}
