part of 'local_persistence.dart';

/// Paths are derived from opaque tokens and checked metadata.
class StagedOriginal {
  const StagedOriginal._(this.token, this.documentId, this.hash, this.size);

  final String token;
  final String documentId;
  final String hash;
  final int size;

  _Json _toJson() => {
    'token': token, 'document': documentId, 'hash': hash, 'size': size,
  };
}

void _validateInventory(_Json state) {
  final expected = <String, dynamic>{
    for (final row in _list(state['records']))
      _id(row['localRelativePath']): row,
  };
  final paths = <String>{};
  for (final item in _list(state['inventory'])) {
    final row = _object(item, 'path size hash status');
    final path = _id(row['path']);
    final segments = path.split('/');
    _check(paths.add(path) && segments.length >= 2 &&
        segments.first == DocumentOriginalPath.folder &&
        !path.contains('\\') && !path.contains('\x00') &&
        segments.every((part) => part.isNotEmpty && part != '.' && part != '..'));
    _sha(row['hash']);
    _number(row['size']);
    final record = expected.remove(path);
    if (record == null) {
      _check(row['status'] == 'unclaimed');
    } else {
      _check(row['hash'] == _id(record['contentHash']).toLowerCase() &&
          row['size'] == record['byteSize'] &&
          const ['verified', 'missing'].contains(row['status']));
    }
  }
  _check(expected.isEmpty);
}

class _Originals {
  _Originals(this.files, this.root);

  final LocalFiles files;
  final String root;
  String get _staging => p.join(p.dirname(root), 'cruise-original-staging');

  String _folder(DocumentOriginalPath original) {
    final folder = p.join(root, original.id);
    _check(p.equals(p.dirname(folder), root) && p.basename(folder) == original.id);
    return folder;
  }

  String _stagePath(String token) {
    _uuid(token);
    return p.join(_staging, '$token.part');
  }

  Future<void> _verifyBytes(String path, DocumentRecord record) async {
    final actual = await files.fingerprint(path);
    if (actual.hash != record.contentHash.toLowerCase() ||
        actual.size != record.byteSize) {
      throw const FileSystemException('Original failed integrity verification');
    }
  }

  Future<StagedOriginal> stage(DocumentRecord record, Stream<List<int>> data) async {
    DocumentRecord.storagePayload([record]);
    final token = const Uuid().v4();
    if (!await files.present(_staging, _directory)) {
      await files.createDirectory(_staging);
    }
    final path = _stagePath(token);
    await files.writeNew(path, data);
    final actual = await files.fingerprint(path);
    _check(actual.hash == record.contentHash.toLowerCase() &&
        actual.size == record.byteSize);
    return StagedOriginal._(token, record.id, actual.hash, actual.size);
  }

  /// Include unclaimed files in the recovery evidence. Reject links and
  /// inaccessible directories instead of treating them as missing content.
  Future<List<_Json>> inventory(List<DocumentRecord> records,
      {List<StagedOriginal> staged = const []}) async {
    final rows = <String, _Json>{};
    Future<void> scan(String directory, String prefix) async {
      final entries = await files.children(directory);
      for (final entry in entries.entries) {
        final name = entry.key;
        final relative = '$prefix/$name';
        final path = p.join(directory, name);
        if (entry.value == _directory) {
          await scan(path, relative);
        } else {
          _check(entry.value == _file);
          final actual = await files.fingerprint(path);
          rows[relative] = {
            'path': relative, 'size': actual.size,
            'hash': actual.hash, 'status': 'unclaimed',
          };
        }
      }
    }

    final exists = await files.present(root, _directory);
    if (exists) await scan(root, DocumentOriginalPath.folder);
    final pending = {for (final item in staged) item.documentId: item};
    _check(pending.length == staged.length);
    for (final record in records) {
      final original = record.checkedOriginalPath();
      final path = original.relativePath;
      final item = pending.remove(record.id);
      if (item != null) {
        _check(item.hash == record.contentHash.toLowerCase() &&
            item.size == record.byteSize);
      }
      final row = rows[path];
      if (row != null) {
        _check(row['size'] == record.byteSize &&
            row['hash'] == record.contentHash.toLowerCase());
        row['status'] = 'verified';
      } else {
        final folder = _folder(original);
        if (exists && await files.present(folder, _directory)) {
          _check(!await files.present(p.join(folder, original.fileName), _file));
        }
        if (item != null) await _verifyBytes(_stagePath(item.token), record);
        rows[path] = {
          'path': path, 'size': record.byteSize,
          'hash': record.contentHash.toLowerCase(),
          'status': item == null ? 'missing' : 'verified',
        };
      }
    }
    _check(pending.isEmpty);
    return [for (final key in rows.keys.toList()..sort()) rows[key]!];
  }

  /// Preflight never mutates files. Publication can reuse an independently
  /// verified destination even when a prior rename consumed the stage.
  Future<void> checkPublication(LocalSnapshot next, List<dynamic> stages,
      Set<String> newPdfs, {required bool publish}) async {
    if (stages.isEmpty && newPdfs.isEmpty) return;
    final records = {for (final record in next.records) record.id: record};
    final sources = <String, String>{};
    for (final entry in stages) {
      final row = _object(entry, 'token document hash size');
      final record = records[_id(row['document'])];
      _check(record != null && !sources.containsKey(record.id) &&
          record.contentHash.toLowerCase() == row['hash'] &&
          record.byteSize == _number(row['size']));
      sources[record!.id] = _stagePath(_id(row['token']));
    }
    for (final id in <String>{...sources.keys, ...newPdfs}) {
      final record = records[id]!;
      final original = record.checkedOriginalPath();
      final folder = _folder(original);
      final destination = p.join(folder, original.fileName);
      if (await files.present(root, _directory) &&
          await files.present(folder, _directory) &&
          await files.present(destination, _file)) {
        await _verifyBytes(destination, record);
        continue;
      }
      final source = sources[id];
      if (source == null) {
        throw const FileSystemException('Required original is missing');
      }
      await _verifyBytes(source, record);
      if (!publish) continue;
      for (final path in [root, folder]) {
        if (!await files.present(path, _directory)) {
          await files.createDirectory(path);
        }
      }
      _check(!await files.present(destination, _file));
      await files.renameFile(source, destination);
      await _verifyBytes(destination, record);
    }
  }
}
