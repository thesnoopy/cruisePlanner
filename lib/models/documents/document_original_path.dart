import 'package:path/path.dart' as p;

/// The same original name is used under the local and WebDAV document roots.
class DocumentOriginalPath {
  static const folder = 'documents';

  final String id;
  final String extension;

  DocumentOriginalPath(String documentId, String fileExtension)
      : id = checkedId(documentId),
        extension = _checkedExtension(fileExtension);

  String get fileName => 'original.$extension';
  String get relativePath => '$folder/$id/$fileName';

  static String checkedId(String documentId) {
    final id = documentId.trim();
    // The legacy relative path reader rejects ":/" and "../" anywhere.
    if (!_isSegment(id) || id.endsWith(':') || id.endsWith('..')) {
      throw ArgumentError('Invalid document ID.');
    }
    return id;
  }

  static String _checkedExtension(String fileExtension) {
    final value = fileExtension.trim().toLowerCase();
    final extension = value.startsWith('.') ? value.substring(1) : value;
    if (!_isSegment(extension)) {
      throw ArgumentError('Invalid document extension.');
    }
    return extension;
  }

  static bool _isSegment(String value) =>
      value.isNotEmpty &&
      value != '.' &&
      value != '..' &&
      !value.contains('/') &&
      !value.contains('\\') &&
      !value.contains('\x00');

  static String normalizeRelativePath(String value) =>
      value.trim().replaceAll('\\', '/');

  bool matches(String localRelativePath, String originalFileName) {
    // Compare the entire path without resolving or repairing its segments.
    if (normalizeRelativePath(localRelativePath) != relativePath) return false;

    // Match DocumentImportService's bin fallback for extensionless sources.
    final name = originalFileName.trim();
    if (name.isEmpty) return false;
    final suffix = p.extension(name).trim().toLowerCase();
    final sourceExtension = suffix.length <= 1 ? 'bin' : suffix.substring(1);
    return sourceExtension == extension;
  }
}
