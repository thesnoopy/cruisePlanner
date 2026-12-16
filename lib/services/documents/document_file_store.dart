import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../models/documents/document_original_path.dart';

class DocumentFileStore {
  Future<Directory> getRootDirectory() async {
    final applicationDirectory = await getApplicationDocumentsDirectory();
    return Directory(
      p.join(applicationDirectory.path, DocumentOriginalPath.folder),
    );
  }

  Future<Directory> createDocumentDirectory(String documentId) async {
    final directory = await resolveAbsoluteDocumentDirectory(documentId);
    await directory.create(recursive: true);
    return directory;
  }

  String buildRelativePath(String documentId, String fileExtension) =>
      DocumentOriginalPath(documentId, fileExtension).relativePath;

  Future<File> resolveAbsoluteFile(String relativePath) async {
    final normalizedRelativePath = relativePath.trim();
    if (normalizedRelativePath.isEmpty) {
      throw ArgumentError.value(
        relativePath,
        'relativePath',
        'Must not be empty.',
      );
    }

    final applicationDirectory = await getApplicationDocumentsDirectory();
    return File(
      p.join(
        applicationDirectory.path,
        normalizedRelativePath.replaceAll('/', p.separator),
      ),
    );
  }

  Future<File> copyFileIntoStorage({
    required File sourceFile,
    required String documentId,
    required String fileExtension,
  }) async {
    final relativePath = buildRelativePath(documentId, fileExtension);
    await createDocumentDirectory(documentId);
    final destinationFile = await resolveAbsoluteFile(relativePath);

    await destinationFile.parent.create(recursive: true);
    return sourceFile.copy(destinationFile.path);
  }

  Future<File> writeBytesIntoStorage({
    required Uint8List bytes,
    required String documentId,
    required String fileExtension,
  }) async {
    final relativePath = buildRelativePath(documentId, fileExtension);
    await createDocumentDirectory(documentId);
    final destinationFile = await resolveAbsoluteFile(relativePath);

    await destinationFile.parent.create(recursive: true);
    await destinationFile.writeAsBytes(bytes, flush: true);
    return destinationFile;
  }

  Future<String> calculateContentHash(File file) async {
    final bytes = await file.readAsBytes();
    return calculateBytesContentHash(bytes);
  }

  String calculateBytesContentHash(Uint8List bytes) {
    return sha256.convert(bytes).toString();
  }

  Future<bool> fileExists(String relativePath) async {
    final file = await resolveAbsoluteFile(relativePath);
    return file.exists();
  }

  Future<bool> deleteFile(String relativePath) async {
    final file = await resolveAbsoluteFile(relativePath);
    if (!await file.exists()) {
      return false;
    }

    await file.delete();
    await _deleteDocumentDirectoryIfEmpty(relativePath);
    return true;
  }

  Future<void> _deleteDocumentDirectoryIfEmpty(String relativePath) async {
    final normalizedRelativePath = relativePath.trim();
    if (normalizedRelativePath.isEmpty) {
      return;
    }

    final normalizedPath = p.normalize(
      normalizedRelativePath.replaceAll('\\', '/'),
    );
    final segments = p.split(normalizedPath);
    if (segments.length != 3 ||
        segments.first != DocumentOriginalPath.folder ||
        segments[2].isEmpty) {
      return;
    }

    final documentDirectory = await resolveAbsoluteDocumentDirectory(segments[1]);
    if (!await documentDirectory.exists()) {
      return;
    }

    final remainingEntries = await documentDirectory.list(followLinks: false).take(1).toList();
    if (remainingEntries.isNotEmpty) {
      return;
    }

    await documentDirectory.delete();
  }

  Future<Directory> resolveAbsoluteDocumentDirectory(String documentId) async {
    final normalizedDocumentId = DocumentOriginalPath.checkedId(documentId);
    final rootDirectory = await getRootDirectory();
    return Directory(
      p.join(rootDirectory.path, normalizedDocumentId),
    );
  }
}
