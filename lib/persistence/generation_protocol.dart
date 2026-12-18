part of 'local_persistence.dart';

final _generationName = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
);

String _uuid(Object? value) {
  final id = _id(value);
  _check(_generationName.hasMatch(id));
  return id;
}

_Json _descriptor(Object? value) {
  final row = _object(value, 'id revision cruises.json documents.json');
  _uuid(row['id']);
  _number(row['revision'], minimum: 1);
  for (final name in _domains) {
    _sha(row[name]);
  }
  return row;
}

_Json _pointer(Object? value) {
  final pointer = _object(value, 'current previous obsolete');
  final head = _descriptor(pointer['current']);
  final revision = _number(head['revision']);
  final seen = {_uuid(head['id'])};
  final revisions = {revision};
  final previous = pointer['previous'];
  _check((revision == 1) == (previous == null));
  if (previous != null) {
    _check(_descriptor(previous)['revision'] == revision - 1 &&
        seen.add(_uuid(previous['id'])));
  }
  for (final item in _list(pointer['obsolete'])) {
    final row = _descriptor(item);
    final old = _number(row['revision']);
    _check(old < revision - 1 && revisions.add(old) && seen.add(_uuid(row['id'])));
  }
  return pointer;
}

class _Committed {
  const _Committed(this.pointer, this.snapshot, this.newPdfs);
  final _Json pointer;
  final LocalSnapshot snapshot;
  final Set<String> newPdfs;

  _Committed pending({required bool switched}) {
    _log('Original unavailable. Keeping the intent and selected revision.');
    return _Committed(pointer,
        LocalSnapshot._pending(snapshot, switched: switched), newPdfs);
  }
}

List<int> _encode(_Json value) => utf8.encode(_pretty.convert(value));

_Json _decode(List<int> bytes) {
  final text = utf8.decode(bytes);
  final result = _object(jsonDecode(text));
  // Local writers always emit this exact representation. Reject duplicate
  // properties and values silently normalized by the JSON reader.
  _check(_pretty.convert(result) == text);
  return result;
}

_Json _effects(LocalSnapshot next) {
  final c = next.cruiseState;
  final d = next.documentState;
  return {
    'revisions': c['revisions'],
    'documentRevision': d['documentRevision'],
    'links': _index(c['links']).keys.toList(),
    'decisions': _index(d['decisions']).keys.toList(),
    'assignments': _index(d['receipts']).keys.toList(),
    'cruisePending': _index(c['pending']).keys.toList(),
    'documentPending': _index(d['pending']).keys.toList(),
  };
}

extension _Protocol on LocalPersistence {
  Future<_Json?> _technical(String name) async {
    final path = p.join(_state, '$name.json');
    if (!await _files.present(path, _file)) return null;
    final envelope = _object(_decode(await _files.read(path)), 'version data hash');
    _check(_number(envelope['version']) == _recoveryVersion &&
        envelope['hash'] == _digest(envelope['data']));
    return _object(envelope['data']);
  }

  Future<void> _writeVerified(String path, List<int> bytes) async {
    final expected = _hash(bytes);
    await _files.writeNew(path, Stream.value(bytes));
    _check(_hash(await _files.read(path)) == expected);
  }

  Future<void> _replace(String name, _Json data,
      {Future<void> Function()? beforeRename}) async {
    final token = const Uuid().v4();
    final path = p.join(_state, '$name.json');
    final temporary = p.join(_state, '$token.tmp');
    await _writeVerified(temporary, _encode({
      'version': _recoveryVersion, 'data': data, 'hash': _digest(data),
    }));
    await _files.present(path, _file);
    if (beforeRename != null) await beforeRename();
    await _files.renameFile(temporary, path);
    _check(_same(await _technical(name), data));
  }

  Future<LocalSnapshot> _load(_Json descriptor, {bool pending = false}) async {
    final id = _uuid(descriptor['id']);
    final revision = _number(descriptor['revision'], minimum: 1);
    final folder = p.join(_state, pending ? 'pending-$id' : id);
    _check(await _files.present(folder, _directory));
    final domains = <_Json>[];
    for (final name in _domains) {
      final bytes = await _files.read(p.join(folder, name));
      _check(_hash(bytes) == descriptor[name]);
      domains.add(_decode(bytes));
    }
    _validateState(domains.first, domains.last, id, revision);
    return LocalSnapshot._(domains.first, domains.last);
  }

  Future<_Committed> _confirmed(_Json pointer, _Json? previous) async {
    _check(_same(previous, pointer['previous']));
    final current = await _load(_descriptor(pointer['current']));
    final prior = previous == null ? null : await _load(_descriptor(previous));
    final newPdfs = prior == null
        ? _newPdfOriginals(null, current.documentState)
        : _preserve(prior, current.cruiseState, current.documentState);
    return _Committed(pointer, current, newPdfs);
  }

  // Detect rollback of the entire technical set while a newer published
  // directory survived. Pending and retiring directories are never heads.
  Future<void> _checkLineage(_Json pointer, {String? switching}) async {
    final known = {
      pointer['current']['id'],
      pointer['previous']?['id'],
      for (final item in _list(pointer['obsolete'])) item['id'],
      switching,
    };
    for (final name in (await _files.children(_state)).keys) {
      if (_generationName.hasMatch(name)) _check(known.contains(name));
    }
  }

  Future<_Json> _nextPointer(_Committed? base, _Json descriptor) async {
    final obsolete = <_Json>[];
    if (base != null) {
      final old = base.pointer;
      for (final item in _list(old['obsolete'])) {
        final row = _descriptor(item);
        final id = _uuid(row['id']);
        if (await _files.present(p.join(_state, id), _directory) ||
            await _files.present(p.join(_state, 'retiring-$id'), _directory)) {
          obsolete.add(row);
        }
      }
      if (old['previous'] != null) obsolete.add(_descriptor(old['previous']));
    }
    return _pointer({
      'current': descriptor,
      'previous': base?.pointer['current'],
      'obsolete': obsolete,
    });
  }

  Future<void> _verifySource(LocalSnapshot next, LegacyReader? source) async {
    if (next.revision != 1) return;
    if (source == null) throw StateError('Frozen migration input required');
    final candidate = await _migrated(source, _originals, next.commitId);
    _check(_same(next.cruiseState, candidate.cruiseState) &&
        _same(next.documentState, candidate.documentState));
  }

  Future<LocalSnapshot> _write(_Committed? base, LocalSnapshot next,
      List<StagedOriginal> staged, {LegacyReader? source}) async {
    if (!await _files.present(_state, _directory)) {
      _check(base == null);
      await _files.createDirectory(_state);
    }
    final id = next.commitId;
    final data = {
      'cruises.json': _encode(next.cruiseState),
      'documents.json': _encode(next.documentState),
    };
    final target = await _nextPointer(base, {
      'id': id, 'revision': next.revision,
      for (final entry in data.entries) entry.key: _hash(entry.value),
    });
    final intent = <String, dynamic>{
      'phase': 'preparing',
      'baseHash': base == null ? null : _digest(base.pointer),
      'target': target,
      'effects': _effects(next),
      'stages': [for (final item in staged) item._toJson()],
    };
    final folder = p.join(_state, 'pending-$id');
    _check(!await _files.present(folder, _directory) &&
        !await _files.present(p.join(_state, id), _directory));
    await _replace('intent', intent);
    _log('Preparing local generation.');
    await _files.createDirectory(folder);
    for (final entry in data.entries) {
      await _writeVerified(p.join(folder, entry.key), entry.value);
    }
    final reopened = await _load(_descriptor(target['current']), pending: true);
    await _verifySource(reopened, source);
    final newPdfs = _newPdfOriginals(base?.snapshot.documentState, reopened.documentState);

    // The operation becomes irrevocable only after the ready rename.
    // Recheck the bytes after writing both domains and the temporary intent.
    await _replace('intent', {...intent, 'phase': 'ready'},
        beforeRename: () => _originals.checkPublication(
            reopened, _list(intent['stages']), newPdfs, publish: false));
    final result = await _recover(source: source);
    _check(result?.snapshot.commitId == id);
    return result!.snapshot;
  }

  Future<_Committed?> _recover({LegacyReader? source, bool readOnly = false}) async {
    if (!await _files.present(_state, _directory)) return null;
    final pointer = await _technical('current');
    final previous = await _technical('previous');
    final intent = await _technical('intent');
    if (pointer != null) _pointer(pointer);
    if (previous != null) _descriptor(previous);
    if (intent == null) {
      // Only a failed first temporary write can precede the first intent.
      final entries = await _files.children(_state);
      _check(entries.entries.every((entry) => entry.value == _file &&
          entry.key.endsWith('.tmp') &&
          _generationName.hasMatch(p.basenameWithoutExtension(entry.key))));
      return null;
    }
    if (intent['phase'] == 'confirmed') {
      _object(intent, 'phase pointerHash');
      _check(pointer != null && intent['pointerHash'] == _digest(pointer));
      await _checkLineage(pointer!);
      return _confirmed(pointer, previous);
    }
    _object(intent, 'phase baseHash target effects stages');
    final target = _pointer(intent['target']);
    final descriptor = _descriptor(target['current']);
    final id = _uuid(descriptor['id']);
    final ready = intent['phase'] == 'ready';
    _check(ready || intent['phase'] == 'preparing');
    final published = _same(pointer, target);
    if (pointer != null) {
      await _checkLineage(pointer, switching: ready ? id : null);
    }
    if (published) {
      _check(ready);
      return _finishPublication(target, previous, intent, readOnly: readOnly);
    }

    _check(_same(pointer?['current'], target['previous']) &&
        intent['baseHash'] == (pointer == null ? null : _digest(pointer)));
    if (pointer == null) {
      _check(previous == null);
      final entries = await _files.children(_state);
      _check(entries.keys.every((key) => key == 'intent.json' ||
          key.startsWith('pending-') || key.endsWith('.tmp') ||
          (ready && key == id)));
    }
    if (!ready) {
      // Never publish an incomplete proposal. Preserve the private pending
      // directory and staged originals as evidence. Retry from the old head.
      _check(!await _files.present(p.join(_state, id), _directory));
      _log('Unpublished preparation retained. Using the confirmed base.');
      return pointer == null ? null : await _confirmed(pointer, previous);
    }

    _log('Completing verified local transaction.');
    final oldPrevious = pointer?['previous'];
    _check(_same(previous, oldPrevious) || _same(previous, target['previous']));
    final base = pointer == null
        ? null : await _confirmed(pointer, oldPrevious as _Json?);
    final staging = p.join(_state, 'pending-$id');
    final finalPath = p.join(_state, id);
    final pending = await _files.present(staging, _directory);
    _check(pending != await _files.present(finalPath, _directory));
    final next = await _load(descriptor, pending: pending);
    _check(_same(_effects(next), intent['effects']));
    final newPdfs = base == null
        ? _newPdfOriginals(null, next.documentState)
        : _preserve(base.snapshot, next.cruiseState, next.documentState);
    await _verifySource(next, source);
    try {
      await _originals.checkPublication(next, _list(intent['stages']), newPdfs,
          publish: true);
    } on FileSystemException {
      // Only a fully validated, still-selected base is safe to read.
      if (!readOnly || base == null) rethrow;
      return base.pending(switched: false);
    }
    _check(_same(await _originals.inventory(next.records),
        next.documentState['inventory']));
    if (pending) await _files.renameDirectory(staging, finalPath);
    await _load(descriptor);
    if (base != null && !_same(previous, target['previous'])) {
      await _replace('previous', _descriptor(target['previous']));
    }
    _check(_same(await _technical('current'), pointer) &&
        _same(await _technical('previous'), target['previous']));
    await _replace('current', target,
        beforeRename: () => _originals.checkPublication(
            next, _list(intent['stages']), newPdfs, publish: true));
    return _finishPublication(target, await _technical('previous'), intent,
        readOnly: readOnly);
  }

  Future<_Committed> _finishPublication(
      _Json target, _Json? previous, _Json intent, {required bool readOnly}) async {
    final result = await _confirmed(target, previous);
    _check(_same(_effects(result.snapshot), intent['effects']));
    try {
      await _originals.checkPublication(result.snapshot, _list(intent['stages']),
          result.newPdfs, publish: true);
    } on FileSystemException {
      // The pointer has switched. Never expose the predecessor or acknowledge
      // an unverified PDF. Leave the ready intent intact for the next retry.
      if (!readOnly) rethrow;
      return result.pending(switched: true);
    }
    await _seal(target);
    return result;
  }

  Future<void> _seal(_Json pointer) async {
    await _replace('intent', {'phase': 'confirmed', 'pointerHash': _digest(pointer)});
    _log('Confirmed both local domains and their pending work.');
  }

  Future<bool> _retire(_Json descriptor) async {
    final id = _uuid(descriptor['id']);
    final path = p.join(_state, id);
    final retiring = p.join(_state, 'retiring-$id');
    final live = await _files.present(path, _directory);
    final interrupted = await _files.present(retiring, _directory);
    if (live == interrupted) return false;
    final directory = live ? path : retiring;
    final entries = await _files.children(directory);
    if (live && entries.length != _domains.length) return false;
    for (final entry in entries.entries) {
      if (!_domains.contains(entry.key) || entry.value != _file) return false;
      final bytes = await _files.read(p.join(directory, entry.key));
      if (_hash(bytes) != descriptor[entry.key]) return false;
    }
    if (live) await _files.renameDirectory(path, retiring);
    for (final name in entries.keys) {
      final file = p.join(retiring, name);
      _check(_hash(await _files.read(file)) == descriptor[name]);
      await _files.removeFile(file);
    }
    await _files.removeEmptyDirectory(retiring);
    return true;
  }
}
