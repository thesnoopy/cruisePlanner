import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../../models/documents/document_import_resolution.dart';
import '../../models/documents/document_kind.dart';
import '../../models/documents/document_record.dart';
import '../../store/document_store.dart';
import 'document_file_store.dart';

/// Detached input for the isolated command boundary. No store is opened.
final class PreparedDocument {
  PreparedDocument._(this.record, this.bytes);
  final DocumentRecord record;
  final List<int> bytes;
}

class DocumentImportService {
  static String checkedUrl(String input) {
    final uri = Uri.tryParse(input.trim());
    if (uri == null || uri.host.isEmpty ||
        !(uri.isScheme('http') || uri.isScheme('https'))) {
      throw const FormatException('Expected an HTTP URL with a host');
    }
    return uri.toString();
  }

  static PreparedDocument prepareLink(String url, {String? title}) {
    final source = checkedUrl(url);
    return prepareBytes(Uint8List.fromList(utf8.encode('$source\n')),
        fileName: 'link.txt', title: title ?? Uri.parse(source).host,
        sourceUrl: source);
  }

  static Future<PreparedDocument> prepareFile(File file, {String? title}) async =>
      prepareBytes(await file.readAsBytes(),
          fileName: _extractOriginalFileName(file.path), title: title);

  static PreparedDocument prepareBytes(Uint8List bytes, {
    required String fileName, String? title, String? sourceUrl,
    String? effectiveUrl, String? mimeType,
  }) {
    final source = sourceUrl == null ? null : checkedUrl(sourceUrl);
    final effective = effectiveUrl == null ? source : checkedUrl(effectiveUrl);
    final name = fileName.trim();
    final extension = _extractFileExtension(name);
    final mime = mimeType?.trim() ?? _inferMimeType(extension);
    final kind = _inferDocumentKind(mime, extension);
    final pdf = kind == DocumentKind.pdf;
    if ((effective != null && source == null) ||
        (source != null && !pdf && (extension != 'txt' ||
            utf8.decode(bytes) != '$source\n'))) {
      throw const FormatException('Invalid URL document');
    }
    final id = const Uuid().v4();
    final files = DocumentFileStore();
    final now = DateTime.now().toUtc();
    final record = DocumentRecord(
      id: id, kind: kind, originalFileName: name, mimeType: mime,
      title: _resolveTitle(explicitTitle: title, originalFileName: name),
      fileExtension: extension, localRelativePath: files.buildRelativePath(id, extension),
      byteSize: bytes.length, contentHash: files.calculateBytesContentHash(bytes),
      createdAt: now, updatedAt: now, deleted: false,
      origin: source == null ? DocumentOrigin.localFile : DocumentOrigin.urlImport,
      sourceUrl: source, sourceHost: effective == null ? null : Uri.parse(effective).host,
      sourceDescription: pdf ? null : source,
      snapshotStatus: source == null ? null : pdf
          ? DocumentSnapshotStatus.available : DocumentSnapshotStatus.linkOnly,
      capturedAtUtc: source != null && pdf ? now : null,
    );
    DocumentRecord.storagePayload([record]);
    return PreparedDocument._(record, List<int>.unmodifiable(bytes));
  }

  DocumentImportService({
    DocumentStore? documentStore,
    DocumentFileStore? fileStore,
    Uuid? uuid,
  })  : _documentStore = documentStore ?? DocumentStore(),
        _fileStore = fileStore ?? DocumentFileStore(),
        _uuid = uuid ?? const Uuid();

  final DocumentStore _documentStore;
  final DocumentFileStore _fileStore;
  final Uuid _uuid;

  Future<DocumentRecord> importFile({
    required File sourceFile,
    String? title,
  }) {
    return _importDocument(
      sourceFile: sourceFile,
      title: title,
    );
  }

  Future<DocumentRecord> importDocument({
    required File sourceFile,
    String? title,
  }) {
    return _importDocument(
      sourceFile: sourceFile,
      title: title,
    );
  }

  Future<DocumentRecord> createStoredDocument({
    required Uint8List bytes,
    required String originalFileName,
    required String mimeType,
    String? title,
    DocumentKind? kind,
    DocumentOrigin origin = DocumentOrigin.localFile,
    String? sourceUrl,
    DocumentSnapshotStatus? snapshotStatus,
    DateTime? capturedAtUtc,
    String? sourceDescription,
    String? sourceHost,
  }) async {
    final resolution = await createStoredDocumentIfNeeded(
      bytes: bytes,
      originalFileName: originalFileName,
      mimeType: mimeType,
      title: title,
      kind: kind,
      origin: origin,
      sourceUrl: sourceUrl,
      snapshotStatus: snapshotStatus,
      capturedAtUtc: capturedAtUtc,
      sourceDescription: sourceDescription,
      sourceHost: sourceHost,
    );
    return resolution.document;
  }

  Future<DocumentImportResolution> createStoredDocumentIfNeeded({
    required Uint8List bytes,
    required String originalFileName,
    required String mimeType,
    String? title,
    DocumentKind? kind,
    DocumentOrigin origin = DocumentOrigin.localFile,
    String? sourceUrl,
    DocumentSnapshotStatus? snapshotStatus,
    DateTime? capturedAtUtc,
    String? sourceDescription,
    String? sourceHost,
  }) async {
    final normalizedFileName = originalFileName.trim();
    if (normalizedFileName.isEmpty) {
      throw ArgumentError.value(
        originalFileName,
        'originalFileName',
        'Must not be empty.',
      );
    }

    final normalizedMimeType = mimeType.trim();
    if (normalizedMimeType.isEmpty) {
      throw ArgumentError.value(mimeType, 'mimeType', 'Must not be empty.');
    }

    final contentHash = _fileStore.calculateBytesContentHash(bytes);
    final existingDocument = await _documentStore.findDocumentByContentHash(
      contentHash,
    );
    if (existingDocument != null) {
      return DocumentImportResolution(
        document: existingDocument,
        kind: DocumentImportResolutionKind.existing,
      );
    }

    final documentId = _uuid.v4();
    final fileExtension = _extractFileExtension(normalizedFileName);
    final storedFile = await _fileStore.writeBytesIntoStorage(
      bytes: bytes,
      documentId: documentId,
      fileExtension: fileExtension,
    );

    final relativePath = _fileStore.buildRelativePath(documentId, fileExtension);
    final byteSize = await storedFile.length();
    final resolvedTitle = _resolveTitle(
      explicitTitle: title,
      originalFileName: normalizedFileName,
    );
    final now = DateTime.now().toUtc();

    final record = DocumentRecord(
      id: documentId,
      kind: kind ?? _inferDocumentKind(normalizedMimeType, fileExtension),
      title: resolvedTitle,
      originalFileName: normalizedFileName,
      mimeType: normalizedMimeType,
      fileExtension: fileExtension,
      localRelativePath: relativePath,
      byteSize: byteSize,
      contentHash: contentHash,
      createdAt: now,
      updatedAt: now,
      deleted: false,
      origin: origin,
      sourceUrl: sourceUrl?.trim(),
      snapshotStatus: snapshotStatus,
      capturedAtUtc: capturedAtUtc?.toUtc(),
      sourceDescription: sourceDescription?.trim(),
      sourceHost: sourceHost?.trim(),
    );

    await _documentStore.saveDocument(record);
    return DocumentImportResolution(
      document: record,
      kind: DocumentImportResolutionKind.imported,
    );
  }

  Future<DocumentImportResolution> importFileIfNeeded({
    required File sourceFile,
    String? title,
  }) {
    return _importDocumentIfNeeded(
      sourceFile: sourceFile,
      title: title,
    );
  }

  Future<DocumentRecord> _importDocument({
    required File sourceFile,
    String? title,
  }) async {
    final resolution = await _importDocumentIfNeeded(
      sourceFile: sourceFile,
      title: title,
    );
    return resolution.document;
  }

  Future<DocumentImportResolution> _importDocumentIfNeeded({
    required File sourceFile,
    String? title,
  }) async {
    final sourcePath = sourceFile.path.trim();
    if (sourcePath.isEmpty) {
      throw ArgumentError.value(sourceFile.path, 'sourceFile', 'Invalid path.');
    }

    if (!await sourceFile.exists()) {
      throw FileSystemException('Source file does not exist.', sourceFile.path);
    }

    final existingDocument = await _findExistingDocument(sourceFile);
    if (existingDocument != null) {
      return DocumentImportResolution(
        document: existingDocument,
        kind: DocumentImportResolutionKind.existing,
      );
    }

    final documentId = _uuid.v4();

    final originalFileName = _extractOriginalFileName(sourceFile.path);
    final fileExtension = _extractFileExtension(originalFileName);
    final storedFile = await _fileStore.copyFileIntoStorage(
      sourceFile: sourceFile,
      documentId: documentId,
      fileExtension: fileExtension,
    );

    final relativePath = _fileStore.buildRelativePath(documentId, fileExtension);
    final contentHash = await _fileStore.calculateContentHash(storedFile);
    final byteSize = await storedFile.length();
    final mimeType = _inferMimeType(fileExtension);
    final kind = _inferDocumentKind(mimeType, fileExtension);
    final resolvedTitle = _resolveTitle(
      explicitTitle: title,
      originalFileName: originalFileName,
    );
    final now = DateTime.now().toUtc();

    final record = DocumentRecord(
      id: documentId,
      kind: kind,
      title: resolvedTitle,
      originalFileName: originalFileName,
      mimeType: mimeType,
      fileExtension: fileExtension,
      localRelativePath: relativePath,
      byteSize: byteSize,
      contentHash: contentHash,
      createdAt: now,
      updatedAt: now,
      deleted: false,
    );

    await _documentStore.saveDocument(record);
    return DocumentImportResolution(
      document: record,
      kind: DocumentImportResolutionKind.imported,
    );
  }

  Future<DocumentRecord?> _findExistingDocument(File sourceFile) async {
    final contentHash = await _fileStore.calculateContentHash(sourceFile);
    return _documentStore.findDocumentByContentHash(contentHash);
  }

  static String _extractOriginalFileName(String filePath) {
    final fileName = p.basename(filePath).trim();
    return fileName.isEmpty ? 'document.bin' : fileName;
  }

  static String _extractFileExtension(String fileName) {
    final extension = p.extension(fileName).trim().toLowerCase();
    if (extension.isEmpty) {
      return 'bin';
    }

    final normalized = extension.startsWith('.')
        ? extension.substring(1)
        : extension;

    return normalized.isEmpty ? 'bin' : normalized;
  }

  static String _resolveTitle({
    required String? explicitTitle,
    required String originalFileName,
  }) {
    final normalizedTitle = explicitTitle?.trim();
    if (normalizedTitle != null && normalizedTitle.isNotEmpty) {
      return normalizedTitle;
    }

    final baseName = p.basenameWithoutExtension(originalFileName).trim();
    if (baseName.isNotEmpty) {
      return baseName;
    }

    return originalFileName;
  }

  static String _inferMimeType(String fileExtension) {
    switch (fileExtension.toLowerCase()) {
      case 'pdf':
        return 'application/pdf';
      case 'jpg':
      case 'jpeg':
        return 'image/jpeg';
      case 'png':
        return 'image/png';
      case 'gif':
        return 'image/gif';
      case 'webp':
        return 'image/webp';
      case 'txt':
        return 'text/plain';
      case 'csv':
        return 'text/csv';
      case 'json':
        return 'application/json';
      case 'htm':
      case 'html':
        return 'text/html';
      default:
        return 'application/octet-stream';
    }
  }

  static DocumentKind _inferDocumentKind(String mimeType, String fileExtension) {
    if (mimeType == 'application/pdf' || fileExtension == 'pdf') {
      final pdfKind = _findKind('pdf');
      if (pdfKind != null) {
        return pdfKind;
      }
    }

    if (mimeType.startsWith('image/')) {
      final imageKind = _findKind('image');
      if (imageKind != null) {
        return imageKind;
      }
    }

    if (mimeType.startsWith('text/')) {
      final textKind = _findKind('text');
      if (textKind != null) {
        return textKind;
      }
    }

    return _findKind('document') ??
        _findKind('file') ??
        _findKind('other') ??
        _findKind('unknown') ??
        DocumentKind.values.first;
  }

  static DocumentKind? _findKind(String value) {
    final normalized = value.trim().toLowerCase();

    for (final kind in DocumentKind.values) {
      if (kind.name.toLowerCase() == normalized) {
        return kind;
      }

      if (kind.jsonValue.toLowerCase() == normalized) {
        return kind;
      }
    }

    return null;
  }
}
