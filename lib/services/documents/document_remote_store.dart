import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:webdav_client/webdav_client.dart' as webdav;

import '../../models/documents/document_record.dart';
import '../../settings/webdav_settings.dart';
import '../../sync/webdav_client_factory.dart';

class DocumentRemoteStore {
  static const String _documentsFolderName = 'documents';
  static const String _metadataFolderName = 'metadata';
  static const String _filesFolderName = 'files';
  static const String _metadataFileName = 'documents.json';
  static const String _originalFileBaseName = 'original';

  const DocumentRemoteStore(this._settings);

  final WebDavSettings _settings;

  Future<void> ensureRemoteDirectoriesExist() async {
    final client = _createClient();

    await _ensureDirectory(client, remoteDocumentsRootPath);
    await _ensureDirectory(client, remoteMetadataDirectoryPath);
    await _ensureDirectory(client, remoteFilesDirectoryPath);
  }

  /// Only a confirmed HTTP 404 returns null. An empty list is present metadata.
  Future<List<DocumentRecord>?> readDocuments() async {
    final client = _createClient();
    final List<int> bytes;
    try {
      bytes = await client.read(remoteMetadataFilePath);
    } catch (error) {
      final status = _httpStatus(error);
      if (status == 404) return null;
      throw HttpException(
        status == null
            ? 'Cannot read remote document metadata.'
            : 'Cannot read remote document metadata (HTTP $status).',
      );
    }

    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(bytes));
    } on FormatException {
      // UTF-8 and JSON errors can include the original metadata.
      throw const FormatException('Malformed remote document metadata.');
    }
    // Both the original bare list and the current envelope are supported.
    final rows = decoded is Map<String, dynamic> ? decoded['records'] : decoded;
    if (rows is! List) {
      throw const FormatException('Missing or invalid remote document list.');
    }
    final byId = DocumentRecord.decodeCollection(
      rows,
      validateRecord: _validateRemoteRecord,
    );
    final records = byId.values.toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return List<DocumentRecord>.unmodifiable(records);
  }

  void _validateRemoteRecord(Map<String, dynamic> row, DocumentRecord record) {
    // Reject lossy model fallbacks while allowing records predating URL import.
    if (row['kind'] != record.kind.jsonValue ||
        (row.containsKey('origin') &&
            row['origin'] != record.origin.jsonValue) ||
        row['snapshotStatus'] != record.snapshotStatus?.jsonValue ||
        (row['capturedAtUtc'] != null && record.capturedAtUtc == null)) {
      throw const FormatException('Invalid remote document properties.');
    }
    for (final key in const ['sourceUrl', 'sourceDescription', 'sourceHost']) {
      if (row[key] != null && row[key] is! String) {
        throw const FormatException('Invalid remote document source.');
      }
    }
    for (final key in const ['createdAt', 'updatedAt', 'capturedAtUtc']) {
      final value = row[key];
      if (value is String && !_validTimestampParts(value)) {
        throw const FormatException('Invalid remote document timestamp.');
      }
    }
    try {
      _validateDocumentId(record.id);
    } on ArgumentError {
      throw const FormatException('Invalid remote document ID.');
    }
    final segments = record.localRelativePath.split('/');
    if (record.id.contains('\x00') ||
        record.fileExtension.contains('\x00') ||
        _normalizeFileExtension(record.fileExtension).isEmpty ||
        record.localRelativePath.contains('\x00') ||
        segments.any((s) => s.isEmpty || s == '.' || s == '..')) {
      throw const FormatException('Invalid remote document path.');
    }
  }

  // DateTime.tryParse accepts overflow (e.g. February 31). Check the original
  // components before time zone conversion, including compact ISO dates.
  static final _timestampParts = RegExp(
    r'^([+-]?\d{4,6})-?(\d\d)-?(\d\d)'
    r'(?:[ T](\d\d)(?::?(\d\d)(?::?(\d\d)(?:[.,]\d+)?)?)?'
    r'(?: ?(?:[zZ]|[+-](\d\d)(?::?(\d\d))?))?)?$',
  );

  bool _validTimestampParts(String value) {
    final parts = _timestampParts.firstMatch(value);
    if (parts == null) return false;
    int part(int index) => int.parse(parts[index] ?? '0');
    final date = DateTime.utc(part(1), part(2), part(3));
    return date.year == part(1) &&
        date.month == part(2) &&
        date.day == part(3) &&
        part(4) < 24 &&
        part(5) < 60 &&
        part(6) < 60 &&
        part(7) < 24 &&
        part(8) < 60;
  }

  Future<void> writeDocuments(List<DocumentRecord> documents) async {
    await ensureRemoteDirectoriesExist();

    final client = _createClient();
    final payload = <String, dynamic>{
      'records': documents.map((document) => document.toJson()).toList(),
    };
    final data = Uint8List.fromList(utf8.encode(jsonEncode(payload)));

    await client.write(remoteMetadataFilePath, data);
  }

  Future<bool> remoteFileExists(DocumentRecord document) async {
    final remotePath = buildRemoteFilePath(document);
    final client = _createClient();

    try {
      await client.readProps(remotePath);
      return true;
    } catch (error) {
      if (_isMissingRemoteResourceError(error)) {
        return false;
      }
      rethrow;
    }
  }

  Future<void> uploadDocumentFile({
    required DocumentRecord document,
    required File localFile,
  }) async {
    final localPath = localFile.path.trim();
    if (localPath.isEmpty) {
      throw ArgumentError.value(localFile.path, 'localFile', 'Invalid path.');
    }

    if (!await localFile.exists()) {
      throw FileSystemException('Document file does not exist.', localFile.path);
    }

    await ensureRemoteDirectoriesExist();

    final client = _createClient();
    await _ensureDirectory(client, buildRemoteDocumentDirectoryPath(document.id));

    final data = await localFile.readAsBytes();
    await client.write(
      buildRemoteFilePath(document),
      Uint8List.fromList(data),
    );
  }

  Future<void> downloadDocumentFile({
    required DocumentRecord document,
    required File destinationFile,
  }) async {
    final remotePath = buildRemoteFilePath(document);
    final client = _createClient();
    final bytes = await client.read(remotePath);

    await destinationFile.parent.create(recursive: true);
    await destinationFile.writeAsBytes(bytes, flush: true);
  }

  Future<void> deleteDocumentFile(DocumentRecord document) async {
    final client = _createClient();

    try {
      await client.remove(buildRemoteFilePath(document));
    } catch (error) {
      if (_isMissingRemoteResourceError(error)) {
        return;
      }
      rethrow;
    }

    await _deleteDocumentDirectoryIfEmpty(client, document.id);
  }

  String buildRemoteFilePath(DocumentRecord document) {
    _validateDocumentId(document.id);
    final extension = _normalizeFileExtension(document.fileExtension);
    if (extension.isEmpty) {
      throw ArgumentError.value(
        document.fileExtension,
        'document.fileExtension',
        'Must not be empty.',
      );
    }

    return _joinPath(
      buildRemoteDocumentDirectoryPath(document.id),
      '$_originalFileBaseName.$extension',
    );
  }

  String buildRemoteDocumentDirectoryPath(String documentId) {
    final normalizedDocumentId = _validateDocumentId(documentId);
    return _joinPath(remoteFilesDirectoryPath, normalizedDocumentId);
  }

  String get remoteDocumentsRootPath =>
      _joinPath(_remoteBaseDirectoryPath, _documentsFolderName);

  String get remoteMetadataDirectoryPath =>
      _joinPath(remoteDocumentsRootPath, _metadataFolderName);

  String get remoteMetadataFilePath =>
      _joinPath(remoteMetadataDirectoryPath, _metadataFileName);

  String get remoteFilesDirectoryPath =>
      _joinPath(remoteDocumentsRootPath, _filesFolderName);

  webdav.Client _createClient() {
    if (!_settings.isValid) {
      throw StateError('WebDAV settings are incomplete.');
    }

    return createConfiguredWebDavClient(
      _settings,
      headers: const <String, String>{
        'accept-charset': 'utf-8',
      },
    );
  }

  Future<void> _ensureDirectory(webdav.Client client, String path) async {
    try {
      await client.mkdir(path);
    } catch (error) {
      if (!await _directoryExists(client, path)) {
        rethrow;
      }
    }
  }

  Future<bool> _directoryExists(webdav.Client client, String path) async {
    try {
      await client.readDir(path);
      return true;
    } catch (_) {
      try {
        await client.readProps(path);
        return true;
      } catch (error) {
        if (_isMissingRemoteResourceError(error)) {
          return false;
        }
        rethrow;
      }
    }
  }

  Future<void> _deleteDocumentDirectoryIfEmpty(
    webdav.Client client,
    String documentId,
  ) async {
    final remoteDirectoryPath = buildRemoteDocumentDirectoryPath(documentId);

    try {
      final entries = await client.readDir(remoteDirectoryPath);
      if (entries.isNotEmpty) {
        return;
      }
    } catch (error) {
      if (_isMissingRemoteResourceError(error)) {
        return;
      }
      rethrow;
    }

    try {
      await client.remove(remoteDirectoryPath);
    } catch (error) {
      if (_isMissingRemoteResourceError(error) ||
          _isSafeToIgnoreNonEmptyDirectoryError(error)) {
        return;
      }
      rethrow;
    }
  }

  bool _isMissingRemoteResourceError(Object error) => _httpStatus(error) == 404;

  int? _httpStatus(Object error) {
    // webdav_client exposes the response via Dio, without a public error type.
    try {
      return (error as dynamic).response?.statusCode as int?;
    } catch (_) {
      return null;
    }
  }

  bool _isSafeToIgnoreNonEmptyDirectoryError(Object error) {
    final message = error.toString().toLowerCase();
    return message.contains('directory not empty') ||
        message.contains('not empty') ||
        message.contains('409');
  }

  String get _remoteBaseDirectoryPath => _normalizePath(_settings.remotePath);

  String _validateDocumentId(String documentId) {
    final normalized = documentId.trim();
    if (normalized.isEmpty) {
      throw ArgumentError.value(documentId, 'documentId', 'Must not be empty.');
    }
    if (normalized.contains('/') || normalized.contains('\\')) {
      throw ArgumentError.value(
        documentId,
        'documentId',
        'Must not contain path separators.',
      );
    }
    if (normalized == '.' || normalized == '..') {
      throw ArgumentError.value(documentId, 'documentId', 'Invalid value.');
    }
    return normalized;
  }

  String _normalizeFileExtension(String extension) {
    final normalized = extension.trim().toLowerCase();
    if (normalized.isEmpty) {
      return '';
    }

    final withoutDot = normalized.startsWith('.')
        ? normalized.substring(1)
        : normalized;
    if (withoutDot.isEmpty ||
        withoutDot == '.' ||
        withoutDot == '..' ||
        withoutDot.contains('/') ||
        withoutDot.contains('\\')) {
      return '';
    }

    return withoutDot;
  }

  String _normalizePath(String path) {
    var normalized = path.trim().replaceAll('\\', '/');
    if (normalized.isEmpty) {
      return '/';
    }
    if (!normalized.startsWith('/')) {
      normalized = '/$normalized';
    }
    while (normalized.contains('//')) {
      normalized = normalized.replaceAll('//', '/');
    }
    return normalized;
  }

  String _joinPath(String left, String right) {
    final normalizedLeft = _normalizePath(left);
    final normalizedRight = right.trim().replaceAll('\\', '/');

    if (normalizedRight.isEmpty) {
      return normalizedLeft;
    }

    if (normalizedLeft == '/') {
      return '/$normalizedRight'.replaceAll('//', '/');
    }

    return '$normalizedLeft/$normalizedRight'.replaceAll('//', '/');
  }
}
