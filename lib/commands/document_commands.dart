part of 'local_commands.dart';

enum Retention { protected, reviewDue }

List<_Row> _heads(Iterable<_Row> decisions, String id) {
  final rows = decisions.where((r) => r['document'] == id);
  final superseded = {for (final row in rows) ...(row['predecessors'] as List)};
  return rows.where((r) => !superseded.contains(r['id'])).toList();
}

/// There is deliberately no removal outcome, even after expiry.
Retention retention(LocalSnapshot snapshot, String id, {DateTime? trustedUtc}) {
  final state = snapshot.documentState;
  final heads = _heads((state['decisions'] as List).cast<_Row>(), id);
  if (trustedUtc == null || !trustedUtc.isUtc || heads.length != 1 ||
      heads.single['action'] != 'delete' || heads.single['retainUntilUtc'] == null ||
      !_find(state['records'], id)['deleted'] ||
      (state['owners'] as List).any((r) => r['document'] == id &&
          (r['unresolved'] || !r['historical']))) {
    return Retention.protected;
  }
  return trustedUtc.isBefore(DateTime.parse(heads.single['retainUntilUtc']))
      ? Retention.protected : Retention.reviewDue;
}

extension DocumentCommands on LocalCommands {
  Future<LocalSnapshot> attach(Target owner, String document,
      LocalSnapshot original) =>
      _run(owner, (edit) => edit.link(document, original));

  Future<LocalSnapshot> detach(Target owner, String document, LocalSnapshot original) =>
      _run(owner, (edit) {
        final row = edit.owner;
        if (!(row['documentIds'] as List).contains(document)) {
          final prior = edit.draft.links.where((r) => r['owner'] == owner.id &&
              r['document'] == document);
          if (prior.isNotEmpty && prior.last['action'] == 'unlink') return;
          throw StateError('Unknown link');
        }
        edit.requireLinkVersion(original, document);
        edit.active(document);
        row['documentIds'] = DocumentIds.remove(
            List<String>.from(row['documentIds']), document);
        edit.save(row);
        edit.unlink(owner.id, document);
        edit.finalUse(document);
      });

  Future<LocalSnapshot> restore(Target owner, String document,
      {required String deletion}) => _run(owner, (edit) {
    final heads = _heads(edit.draft.decisions, document);
    final record = edit.record(document);
    if (!record.deleted && heads.length == 1 &&
        heads.single['action'] == 'restore' &&
        (heads.single['predecessors'] as List).contains(deletion) &&
        (edit.owner['documentIds'] as List).contains(document)) {
      return;
    }
    if (!record.deleted || heads.length != 1 || heads.single['id'] != deletion ||
        heads.single['action'] != 'delete' ||
        edit.draft.ownerReferences.any((r) => r['document'] == document &&
            !r['historical'])) {
      throw StateError('Stale or ambiguous restoration');
    }
    edit.setDeleted(record, false);
    edit.decide(document, 'restore');
    edit.link(document, edit.base, restoring: true);
  });

  Future<(LocalSnapshot, List<StagedOriginal>)> _stage(
      Target owner, List<PreparedDocument> inputs, {String? item}) async {
    final snapshot = await _store.read();
    if (snapshot.publicationPending) throw StateError('Pending publication');
    if (item != null && (snapshot.documentState['receipts'] as List)
        .any((r) => r['item'] == item)) {
      return (snapshot, const <StagedOriginal>[]);
    }
    if (!owner._from(snapshot).containsKey('documentIds')) {
      throw ArgumentError('Invalid owner');
    }
    final hashes = {for (final r in snapshot.records) r.contentHash.toLowerCase()};
    final candidates = [
      for (final input in inputs)
        if (hashes.add(input.record.contentHash))
          await _store.stageOriginal(input.record, Stream.value(input.bytes)),
    ];
    return (snapshot, candidates);
  }

  Future<LocalSnapshot> importAndAttach(Target owner, PreparedDocument input) async {
    final (original, candidates) = await _stage(owner, [input]);
    return _run(owner, (edit) => edit.importDocument(input, original),
        candidates: candidates);
  }

  /// All requested parts enter the same generation. Replaying a committed
  /// assignment never reattaches a subsequently removed document.
  Future<LocalSnapshot> assign(Target owner, String item, Assignment request,
      List<PreparedDocument> inputs) async {
    final parts = List.of(inputs);
    if (item.trim().isEmpty || parts.length != request.parts.length) {
      throw ArgumentError('Incomplete assignment');
    }
    for (final (index, part) in request.parts.indexed) {
      final record = parts[index].record;
      final status = record.snapshotStatus;
      if ((part == 'url') != (status == DocumentSnapshotStatus.linkOnly) ||
          (part == 'pdf') != (status == DocumentSnapshotStatus.available) ||
          record.sourceUrl != parts.first.record.sourceUrl) {
        throw ArgumentError('Unexpected assignment part');
      }
    }
    final (original, candidates) = await _stage(owner, parts, item: item);
    return _run(owner, (edit) {
      final existing = edit.draft.receipts.where((r) => r['item'] == item);
      if (existing.isNotEmpty) {
        _checkReceipts(existing, owner, item, request);
        return;
      }
      for (final (index, part) in request.parts.indexed) {
        final record = edit.importDocument(parts[index], original);
        edit.draft.receipts.add({
          'id': _receiptId(owner, item, request, part), 'item': item,
          'owner': owner.id, 'document': record.id,
          'urlCommitted': part == 'url', 'pdfCommitted': record.kind.name == 'pdf',
        });
        edit.publish(record);
      }
    }, candidates: candidates);
  }

  Future<bool> assigned(Target owner, String item, Assignment request) async {
    final snapshot = await _store.read();
    if (snapshot.publicationPending) throw StateError('Pending publication');
    final receipts = (snapshot.documentState['receipts'] as List)
        .cast<_Row>().where((r) => r['item'] == item);
    if (receipts.isEmpty) return false;
    _checkReceipts(receipts, owner, item, request);
    return true;
  }
}

enum Assignment {
  file(['file']), link(['url']), snapshot(['pdf']), combined(['url', 'pdf']);
  const Assignment(this.parts);
  final List<String> parts;
}

String _receiptId(Target owner, String item, Assignment request, String part) =>
    jsonEncode([item, owner.cruise, owner.entity.name, owner.id, request.name, part]);

void _checkReceipts(Iterable<_Row> receipts, Target owner, String item,
    Assignment request) {
  if (receipts.length != request.parts.length ||
      !request.parts.every((part) => receipts.any((r) =>
          r['id'] == _receiptId(owner, item, request, part) &&
          r['owner'] == owner.id && r['document'] != null &&
          (part != 'pdf' || r['pdfCommitted'] == true) &&
          (part != 'url' || r['urlCommitted'] == true)))) {
    throw StateError('Conflicting assignment receipt');
  }
}

extension _Documents on _Edit {
  void requireLinkVersion(LocalSnapshot original, String id) {
    final before = target._from(original);
    String? last(LocalSnapshot snapshot) {
      final links = (snapshot.cruiseState['links'] as List)
          .where((r) => r['owner'] == target.id && r['document'] == id);
      return links.isEmpty ? null : links.last['id'] as String;
    }
    if (last(original) != last(base) ||
        (before['documentIds'] as List).contains(id) !=
            (owner['documentIds'] as List).contains(id)) {
      throw StateError('Concurrent document link edit');
    }
  }

  _Row get owner {
    final row = target._resolve(root);
    if (!row.containsKey('documentIds')) throw ArgumentError('Invalid owner');
    return row;
  }

  DocumentRecord record(String id) =>
      draft.records.singleWhere((r) => r.id == id);

  DocumentRecord active(String id) {
    final current = record(id);
    final heads = _heads(draft.decisions, id);
    if (current.deleted || heads.length > 1 ||
        heads.any((r) => r['action'] == 'review' || r['action'] == 'delete')) {
      throw StateError('Document unavailable or under review');
    }
    return current;
  }

  void publish(DocumentRecord record) {
    work(record.id, 'publishOriginal', hash: record.contentHash.toLowerCase());
  }

  DocumentRecord importDocument(PreparedDocument input, LocalSnapshot original) {
    final proposed = input.record;
    final matches = draft.records.where((r) =>
        r.contentHash.toLowerCase() == proposed.contentHash);
    final candidates = matches.where((r) => !r.deleted);
    if (candidates.isEmpty && matches.isNotEmpty) {
      throw StateError('Explicit restoration required');
    }
    final selected = candidates.isEmpty ? proposed : candidates.single;
    if (selected.byteSize != proposed.byteSize || selected.kind != proposed.kind ||
        selected.origin != proposed.origin ||
        selected.snapshotStatus != proposed.snapshotStatus ||
        selected.sourceUrl != proposed.sourceUrl ||
        selected.sourceHost != proposed.sourceHost) {
      throw StateError('Incompatible original metadata');
    }
    if (identical(selected, proposed)) {
      draft.records.add(proposed);
      work(proposed.id, 'publishMetadata');
    }
    link(selected.id, original);
    return selected;
  }

  void link(String id, LocalSnapshot original, {bool restoring = false}) {
    final row = owner;
    final current = active(id);
    final ids = List<String>.from(row['documentIds']);
    if (ids.contains(id)) {
      draft.verifyOnReplay(id);
      return;
    }
    // Deduplication can select an ID that did not exist before staging.
    // Compare its link history even when both snapshots lack the link.
    requireLinkVersion(original, id);
    final next = DocumentIds.appendUnique(ids, id);
    if (!next.contains(id)) throw StateError('Invalid document identity');
    row['documentIds'] = next;
    save(row);
    logLink(target.id, id, 'link');
    if (!restoring) decide(id, 'relink');
    publish(current);
  }

  void logLink(String ownerId, String id, String action) {
    draft.links.add({
      'id': const Uuid().v4(), 'cruise': target.cruise,
      'owner': ownerId, 'document': id, 'action': action,
    });
    work(id, 'reconcileLinks');
  }

  void unlink(String ownerId, String id) => logLink(ownerId, id, 'unlink');

  void ownerDeleted() {
    final affected = <String>{};
    for (final row in base.documentState['owners']) {
      if (row['cruise'] != target.cruise || row['historical'] ||
          (target.entity != Entity.cruise && row['owner'] != target.id)) {
        continue;
      }
      unlink(row['owner'], row['document']);
      affected.add(row['document']);
    }
    for (final id in affected) {
      finalUse(id);
    }
  }

  void finalUse(String id) {
    final refs = draft.ownerReferences.where((r) => r['document'] == id);
    final heads = _heads(draft.decisions, id);
    if (refs.any((r) => r['unresolved']) || heads.length > 1 ||
        heads.any((r) => r['action'] == 'review' || r['action'] == 'delete') ||
        !draft.records.any((r) => r.id == id && !r.deleted)) {
      work(id, 'reviewReferences');
      return;
    }
    if (refs.any((r) => !r['historical'])) return;
    setDeleted(record(id), true);
    decide(id, 'delete');
  }

  void setDeleted(DocumentRecord current, bool deleted) {
    final prior = current.updatedAt.toUtc();
    draft.records[draft.records.indexOf(current)] = current.copyWith(
      deleted: deleted,
      updatedAt: now.isAfter(prior) ? now : prior.add(const Duration(microseconds: 1)),
    );
  }

  void decide(String id, String action) {
    final heads = _heads(draft.decisions, id);
    final confirmed = action == 'delete' && commands.confirmLocalDeletion &&
        draft.documentRemotes.isEmpty && draft.cruiseRemotes.isEmpty &&
        ![...draft.cruisePending, ...draft.documentPending]
            .any((r) => r['remote'] != null || r['uncertain'] == true);
    final until = confirmed ? now.add(const Duration(days: 365)) : null;
    draft.decisions.add({
      'id': const Uuid().v4(), 'document': id, 'origin': commands.origin,
      'action': action, 'predecessors': [for (final head in heads) head['id']],
      'confirmedUtc': confirmed ? now.toIso8601String() : null,
      'retainUntilUtc': until?.toIso8601String(),
    });
    work(id, 'publishMetadata');
    if (action == 'delete') work(id, 'retentionReview', due: until);
  }
}
