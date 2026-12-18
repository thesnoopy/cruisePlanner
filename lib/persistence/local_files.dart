import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

/// The roots are trusted platform directories. Never infer absence from
/// File.exists(), which can also return false for an inaccessible file.
class LocalFiles {
  const LocalFiles();

  Future<Map<String, FileSystemEntityType>> children(String directory) async {
    if (await FileSystemEntity.type(directory, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw const FileSystemException('Invalid storage directory');
    }
    final entries = <String, FileSystemEntityType>{};
    await for (final entity in Directory(directory).list(followLinks: false)) {
      final type = await FileSystemEntity.type(entity.path, followLinks: false);
      if (type == FileSystemEntityType.notFound) {
        throw const FileSystemException('Directory changed during read');
      }
      entries[p.basename(entity.path)] = type;
    }
    return entries;
  }

  Future<bool> present(String path, FileSystemEntityType expected) async {
    final actual = (await children(p.dirname(path)))[p.basename(path)];
    if (actual == expected) return true;
    if (actual != null ||
        await FileSystemEntity.type(path, followLinks: false) !=
            FileSystemEntityType.notFound) {
      throw const FileSystemException('Unexpected file type or path alias');
    }
    return false;
  }

  Future<void> createDirectory(String path) async {
    await Directory(path).create();
  }

  Future<List<int>> read(String path) async {
    if (!await present(path, FileSystemEntityType.file)) {
      throw const FileSystemException('Missing state file');
    }
    return File(path).readAsBytes();
  }

  Future<void> writeNew(String path, Stream<List<int>> bytes) async {
    final file = await File(path).create(exclusive: true);
    final handle = await file.open(mode: FileMode.writeOnly);
    try {
      await for (final chunk in bytes) {
        await handle.writeFrom(chunk);
      }
      await handle.flush();
    } finally {
      await handle.close();
    }
  }

  Future<({int size, String hash})> fingerprint(String path) async {
    if (!await present(path, FileSystemEntityType.file)) {
      throw const FileSystemException('Missing original');
    }
    var length = 0;
    final stream = File(path).openRead().map((chunk) {
      length += chunk.length;
      return chunk;
    });
    final digest = await sha256.bind(stream).single;
    return (size: length, hash: digest.toString());
  }

  Future<void> renameFile(String source, String destination) async {
    await File(source).rename(destination);
  }

  Future<void> renameDirectory(String source, String destination) async {
    await Directory(source).rename(destination);
  }

  Future<void> removeFile(String path) => File(path).delete();
  Future<void> removeEmptyDirectory(String path) => Directory(path).delete();
}
