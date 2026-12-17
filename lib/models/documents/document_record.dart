import '../sync_metadata.dart';
import 'document_kind.dart';
import 'document_original_path.dart';

enum DocumentOrigin {
  localFile,
  urlImport,
  ;

  String get jsonValue {
    switch (this) {
      case DocumentOrigin.localFile:
        return 'localFile';
      case DocumentOrigin.urlImport:
        return 'urlImport';
    }
  }

  static DocumentOrigin fromJsonValue(Object? value) {
    switch (value) {
      case 'urlImport':
        return DocumentOrigin.urlImport;
      case 'localFile':
      default:
        return DocumentOrigin.localFile;
    }
  }
}

enum DocumentSnapshotStatus {
  available,
  linkOnly,
  failed,
  ;

  String get jsonValue {
    switch (this) {
      case DocumentSnapshotStatus.available:
        return 'available';
      case DocumentSnapshotStatus.linkOnly:
        return 'linkOnly';
      case DocumentSnapshotStatus.failed:
        return 'failed';
    }
  }

  static DocumentSnapshotStatus? fromJsonValue(Object? value) {
    switch (value) {
      case 'available':
        return DocumentSnapshotStatus.available;
      case 'linkOnly':
        return DocumentSnapshotStatus.linkOnly;
      case 'failed':
        return DocumentSnapshotStatus.failed;
      default:
        return null;
    }
  }
}

class DocumentRecord {
  final String id;
  final DocumentKind kind;
  final String title;
  final String originalFileName;
  final String mimeType;
  final String fileExtension;
  final String localRelativePath;
  final int byteSize;
  final String contentHash;
  final DateTime createdAt;
  final DateTime updatedAt;
  final bool deleted;
  final DocumentOrigin origin;
  final String? sourceUrl;
  final DocumentSnapshotStatus? snapshotStatus;
  final DateTime? capturedAtUtc;
  final String? sourceDescription;
  final String? sourceHost;

  const DocumentRecord({
    required this.id,
    required this.kind,
    required this.title,
    required this.originalFileName,
    required this.mimeType,
    required this.fileExtension,
    required this.localRelativePath,
    required this.byteSize,
    required this.contentHash,
    required this.createdAt,
    required this.updatedAt,
    required this.deleted,
    this.origin = DocumentOrigin.localFile,
    this.sourceUrl,
    this.snapshotStatus,
    this.capturedAtUtc,
    this.sourceDescription,
    this.sourceHost,
  });

  DocumentRecord copyWith({
    String? id,
    DocumentKind? kind,
    String? title,
    String? originalFileName,
    String? mimeType,
    String? fileExtension,
    String? localRelativePath,
    int? byteSize,
    String? contentHash,
    DateTime? createdAt,
    DateTime? updatedAt,
    bool? deleted,
    DocumentOrigin? origin,
    String? sourceUrl,
    bool clearSourceUrl = false,
    DocumentSnapshotStatus? snapshotStatus,
    bool clearSnapshotStatus = false,
    DateTime? capturedAtUtc,
    bool clearCapturedAtUtc = false,
    String? sourceDescription,
    bool clearSourceDescription = false,
    String? sourceHost,
    bool clearSourceHost = false,
  }) {
    return DocumentRecord(
      id: id ?? this.id,
      kind: kind ?? this.kind,
      title: title ?? this.title,
      originalFileName: originalFileName ?? this.originalFileName,
      mimeType: mimeType ?? this.mimeType,
      fileExtension: fileExtension ?? this.fileExtension,
      localRelativePath: localRelativePath ?? this.localRelativePath,
      byteSize: byteSize ?? this.byteSize,
      contentHash: contentHash ?? this.contentHash,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      deleted: deleted ?? this.deleted,
      origin: origin ?? this.origin,
      sourceUrl: clearSourceUrl ? null : sourceUrl ?? this.sourceUrl,
      snapshotStatus: clearSnapshotStatus
          ? null
          : snapshotStatus ?? this.snapshotStatus,
      capturedAtUtc: clearCapturedAtUtc
          ? null
          : capturedAtUtc ?? this.capturedAtUtc,
      sourceDescription: clearSourceDescription
          ? null
          : sourceDescription ?? this.sourceDescription,
      sourceHost: clearSourceHost ? null : sourceHost ?? this.sourceHost,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'kind': kind.jsonValue,
      'title': title,
      'originalFileName': originalFileName,
      'mimeType': mimeType,
      'fileExtension': fileExtension,
      'localRelativePath': localRelativePath,
      'byteSize': byteSize,
      'contentHash': contentHash,
      'createdAt': createdAt.toIso8601String(),
      'updatedAt': updatedAt.toIso8601String(),
      'deleted': deleted,
      'origin': origin.jsonValue,
      'sourceUrl': sourceUrl,
      'snapshotStatus': snapshotStatus?.jsonValue,
      'capturedAtUtc': capturedAtUtc?.toIso8601String(),
      'sourceDescription': sourceDescription,
      'sourceHost': sourceHost,
    };
  }

  DocumentOriginalPath checkedOriginalPath() {
    final DocumentOriginalPath path;
    try {
      path = DocumentOriginalPath(id, fileExtension);
    } on ArgumentError {
      throw const FormatException('Invalid document ID or extension.');
    }
    if (!path.matches(localRelativePath, originalFileName)) {
      throw const FormatException('Invalid document original path.');
    }
    return path;
  }

  /// Each canonical path includes the complete, case-preserving ID segment.
  static void validateOriginalPaths(Iterable<DocumentRecord> records) {
    final ids = <String>{};
    for (final record in records) {
      if (!ids.add(record.checkedOriginalPath().id)) {
        throw const FormatException('Duplicate document ID.');
      }
    }
  }

  static final _sha256 = RegExp(r'^[0-9a-fA-F]{64}$');

  void _validateMetadata() {
    if (title.trim().isEmpty || mimeType.trim().isEmpty || byteSize < 0 ||
        !_sha256.hasMatch(contentHash)) {
      throw const FormatException('Invalid document metadata.');
    }
    if (origin == DocumentOrigin.urlImport || snapshotStatus != null ||
        sourceUrl != null) {
      final uri = Uri.tryParse(sourceUrl?.trim() ?? '');
      if (uri == null || uri.host.isEmpty ||
          !(uri.isScheme('http') || uri.isScheme('https'))) {
        throw const FormatException('Invalid document source URL.');
      }
    }
  }

  static Map<String, dynamic> storagePayload(Iterable<DocumentRecord> records) {
    validateOriginalPaths(records);
    final rows = <Map<String, dynamic>>[];
    for (final record in records) {
      record._validateMetadata();
      rows.add(record.toJson());
    }
    return {'records': rows};
  }

  /// Validate the complete collection before exposing a mutable save base.
  static Map<String, DocumentRecord> decodeCollection(
    List<dynamic> rows, {
    void Function(Map<String, dynamic>, DocumentRecord)? validateRecord,
  }) {
    final result = <String, DocumentRecord>{};
    for (final row in rows) {
      if (row is! Map<String, dynamic>) {
        throw const FormatException('Invalid document record.');
      }
      // Only an omitted flag may use the legacy default.
      if (row.containsKey('deleted') && _readBool(row['deleted']) == null) {
        throw const FormatException('Invalid document deletion flag.');
      }
      // Validate before the legacy numeric conversion can discard a fraction.
      final size = row['byteSize'];
      if (size is double && (!size.isFinite || size.toInt() != size)) {
        throw const FormatException('Invalid document byte size.');
      }
      final record = fromJson(row);
      if (record == null) {
        throw const FormatException('Invalid document record.');
      }
      // Check the raw values against the model's legacy defaults.
      if (row['kind'] != record.kind.jsonValue ||
          (row.containsKey('origin') && row['origin'] != record.origin.jsonValue) ||
          row['snapshotStatus'] != record.snapshotStatus?.jsonValue ||
          (row['capturedAtUtc'] != null && record.capturedAtUtc == null)) {
        throw const FormatException('Invalid document properties.');
      }
      for (final key in const ['sourceUrl', 'sourceDescription', 'sourceHost']) {
        if (row[key] != null && row[key] is! String) {
          throw const FormatException('Invalid document source.');
        }
      }
      record._validateMetadata();
      record.checkedOriginalPath();
      if (result.containsKey(record.id)) {
        throw const FormatException('Duplicate document ID.');
      }
      validateRecord?.call(row, record);
      result[record.id] = record;
    }
    return result;
  }

  static DocumentRecord? fromJson(Map<String, dynamic>? json) {
    if (json == null) {
      return null;
    }

    final id = _readNonEmptyString(json['id']);
    final title = _readNonEmptyString(json['title']);
    final originalFileName = _readNonEmptyString(json['originalFileName']);
    final mimeType = _readNonEmptyString(json['mimeType']);
    final fileExtension = _readNonEmptyString(json['fileExtension']);
    final localRelativePath = _readRelativePath(json['localRelativePath']);
    final contentHash = _readNonEmptyString(json['contentHash']);
    final byteSize = _readInt(json['byteSize']);
    final createdAt = _readDateTime(json['createdAt']);
    final updatedAt = _readDateTime(json['updatedAt']);

    if (id == null ||
        title == null ||
        originalFileName == null ||
        mimeType == null ||
        fileExtension == null ||
        localRelativePath == null ||
        contentHash == null ||
        byteSize == null ||
        byteSize < 0 ||
        createdAt == null ||
        updatedAt == null) {
      return null;
    }

    return DocumentRecord(
      id: id,
      kind: DocumentKind.fromJsonValue(json['kind']),
      title: title,
      originalFileName: originalFileName,
      mimeType: mimeType,
      fileExtension: fileExtension,
      localRelativePath: localRelativePath,
      byteSize: byteSize,
      contentHash: contentHash,
      createdAt: createdAt,
      updatedAt: updatedAt,
      deleted: _readBool(json['deleted']) ?? false,
      origin: DocumentOrigin.fromJsonValue(json['origin']),
      sourceUrl: _readNullableString(json['sourceUrl']),
      snapshotStatus: DocumentSnapshotStatus.fromJsonValue(
        json['snapshotStatus'],
      ),
      capturedAtUtc: _readNullableDateTime(json['capturedAtUtc']),
      sourceDescription: _readNullableString(json['sourceDescription']),
      sourceHost: _readNullableString(json['sourceHost']),
    );
  }

  static String? _readNonEmptyString(Object? value) {
    if (value is! String) {
      return null;
    }

    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      return null;
    }

    return trimmed;
  }

  static String? _readRelativePath(Object? value) {
    if (value is! String) return null;
    final normalized = DocumentOriginalPath.normalizeRelativePath(value);
    if (normalized.isEmpty ||
        normalized.startsWith('/') ||
        normalized.contains(':/') ||
        normalized.contains('../') ||
        normalized == '..') {
      return null;
    }

    return normalized;
  }

  static String? _readNullableString(Object? value) {
    if (value is! String) {
      return null;
    }

    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  static int? _readInt(Object? value) {
    if (value is int) {
      return value;
    }

    if (value is num) {
      return value.toInt();
    }

    if (value is String) {
      return int.tryParse(value);
    }

    return null;
  }

  static bool? _readBool(Object? value) {
    if (value is bool) {
      return value;
    }

    if (value is String) {
      switch (value.toLowerCase()) {
        case 'true':
          return true;
        case 'false':
          return false;
      }
    }

    return null;
  }

  static DateTime? _readDateTime(Object? value) {
    if (value is DateTime) {
      return value;
    }

    if (value is String && value.trim().isNotEmpty) {
      return tryParsePersistedDateTime(value);
    }

    return null;
  }

  static DateTime? _readNullableDateTime(Object? value) {
    if (value == null) {
      return null;
    }

    return _readDateTime(value);
  }
}
