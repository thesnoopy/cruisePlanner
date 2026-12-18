import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../models/cruise.dart';
import '../models/excursions/excursion_payment_plan.dart';
import '../models/documents/document_original_path.dart';
import '../models/documents/document_record.dart';
import '../models/sync_metadata.dart';
import '../services/documents/document_file_store.dart';
import '../sync/cruise_persistence_migration.dart';
import 'local_files.dart';

part 'generation_protocol.dart';
part 'legacy_migration.dart';
part 'local_state.dart';
part 'original_inventory.dart';

const _file = FileSystemEntityType.file;
const _directory = FileSystemEntityType.directory;
const _domains = ['cruises.json', 'documents.json'];

void _log(String event) =>
    developer.log(event, name: 'cruiseplanner.persistence');

/// One composition-root writer in the application isolate. No other isolate,
/// native process or legacy writer may mutate these roots during cutover.
class LocalPersistence {
  LocalPersistence({
    required Directory support,
    required Directory originalRoot,
    LocalFiles files = const LocalFiles(),
  }) : _files = files,
       _state = p.normalize(p.join(support.absolute.path, 'state')),
       _originals = _Originals(files, p.normalize(originalRoot.absolute.path)) {
    final originals = _originals.root;
    _check(p.basename(originals) == DocumentOriginalPath.folder &&
        !p.equals(originals, _state) && !p.isWithin(originals, _state) &&
        !p.isWithin(_state, originals));
  }

  /// Inactive until the platform and cutover gates are satisfied.
  static Future<LocalPersistence> platform(DocumentFileStore originals) async =>
      LocalPersistence(
        support: await getApplicationSupportDirectory(),
        originalRoot: await originals.getRootDirectory(),
      );

  final LocalFiles _files;
  final String _state;
  final _Originals _originals;

  // Share the lane and pins across accidental duplicate handles too. A
  // rejected operation must not poison the next recovery attempt.
  static Future<void> _tail = Future<void>.value();
  static final _pins = <String, int>{};

  Future<T> _serialized<T>(Future<T> Function() task) {
    final result = _tail.then<T>((_) => task());
    _tail = result.then<void>((_) {}, onError: (Object _) {
      _log('Operation failed. Recheck local state before proceeding.');
    });
    return result;
  }

  Future<StagedOriginal> stageOriginal(
      DocumentRecord record, Stream<List<int>> data) =>
      _originals.stage(record, data);

  /// Returns a detached, immutable view. No disk lease is needed after load.
  Future<LocalSnapshot> read() =>
      _serialized(() async => (await _required(readOnly: true)).snapshot);

  /// Allow a long-running reader to retain the physical generation without
  /// holding the writer over the reader's work.
  Future<T> withReader<T>(Future<T> Function(LocalSnapshot) use) async {
    final snapshot = await _serialized(() async {
      final current = (await _required(readOnly: true)).snapshot;
      _pins.update(current.commitId, (count) => count + 1, ifAbsent: () => 1);
      return current;
    });
    try {
      return await use(snapshot);
    } finally {
      final id = snapshot.commitId;
      if (_pins[id] == 1) {
        _pins.remove(id);
      } else {
        _pins[id] = _pins[id]! - 1;
      }
    }
  }

  /// The reader is never invoked when a committed generation already exists.
  Future<LocalSnapshot> migrate(LegacyReader source) => _serialized(() async {
    final current = await _recover(source: source);
    if (current != null) return current.snapshot;
    final next = await _migrated(source, _originals, const Uuid().v4());
    return _write(null, next, const [], source: source);
  });

  /// Synchronous proposal against the reloaded full state. The callback
  /// cannot retain a reference to the eventual publication.
  Future<LocalSnapshot> commit({
    required int expectedRevision,
    required void Function(LocalDraft) change,
    List<StagedOriginal> staged = const [],
  }) {
    final originals = List<StagedOriginal>.unmodifiable(staged);
    return _commit((snapshot, proposed) {
      if (snapshot.revision != expectedRevision) {
        throw StateError('Stale local revision');
      }
      change(proposed);
      return true;
    }, originals);
  }

  /// Resolve targeted commands inside the same lane as recovery and CAS.
  /// Returning false discards the proposal without advancing the revision.
  Future<LocalSnapshot> applyCurrent(
    bool Function(LocalSnapshot, LocalDraft) propose, {
    List<StagedOriginal> candidates = const [],
  }) => _commit(propose, const [], List.unmodifiable(candidates));

  Future<LocalSnapshot> _commit(
    bool Function(LocalSnapshot, LocalDraft) propose,
    List<StagedOriginal> staged, [
    List<StagedOriginal> candidates = const [],
  ]) => _serialized(() async {
      final base = await _required();
      final proposed = LocalDraft._from(base.snapshot);
      if (!propose(base.snapshot, proposed)) {
        await _originals.checkPublication(base.snapshot, const [],
            proposed._requiredOriginals, publish: false);
        return base.snapshot;
      }
      final draft = proposed._detach();
      // Another import may have committed the hash during staging. Never
      // publish its losing candidate or use it to mask a missing original.
      final originals = [
        ...staged,
        for (final item in candidates)
          if (draft.records.any((r) => r.id == item.documentId) &&
              !base.snapshot.records.any((r) => r.id == item.documentId)) item,
      ];
      final inventory = await _originals.inventory(draft.records, staged: originals);
      final next = _build(base.snapshot, draft, const Uuid().v4(), inventory);
      return _write(base, next, originals);
    });

  Future<_Committed> _required({bool readOnly = false}) async {
    final current = await _recover(readOnly: readOnly);
    if (current == null) throw StateError('No confirmed local generation');
    return current;
  }

  Future<int> reclaim() => _serialized(() async {
    final confirmed = await _required();
    final intent = await _technical('intent');
    if (intent?['phase'] != 'confirmed') return 0;
    // Bound operations may need their exact pre-transfer bytes for recovery.
    // Unbound migration reviews carry their source evidence in each pair.
    final snapshot = confirmed.snapshot;
    final requiredRevisions = <int>{
      for (final state in [snapshot.cruiseState, snapshot.documentState])
        for (final work in _list(state['pending']))
          if (work['remote'] != null || work['expectedHash'] != null)
            _number(work['revision']),
    };
    var removed = 0;
    for (final item in _list(confirmed.pointer['obsolete'])) {
      final descriptor = _descriptor(item);
      final id = _uuid(descriptor['id']);
      if (_pins.containsKey(id) || requiredRevisions.contains(descriptor['revision'])) {
        continue;
      }
      if (await _retire(descriptor)) removed++;
    }
    if (removed > 0) _log('Reclaimed $removed obsolete generations.');
    return removed;
  });
}
