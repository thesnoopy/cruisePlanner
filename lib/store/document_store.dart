import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/documents/document_record.dart';

class DocumentStore {
  static const String _storageKey = 'document_store_v1';

  Future<List<DocumentRecord>> loadDocuments({
    bool includeDeleted = false,
  }) async {
    final records = await _loadRecordMap();
    final values = records.values.toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

    if (includeDeleted) {
      return values;
    }

    return values.where((record) => !record.deleted).toList();
  }

  Future<DocumentRecord?> getDocumentById(String id) async {
    if (id.trim().isEmpty) {
      return null;
    }

    final records = await _loadRecordMap();
    return records[id];
  }

  Future<DocumentRecord?> findDocumentByContentHash(
    String contentHash, {
    bool includeDeleted = false,
  }) async {
    final normalizedHash = contentHash.trim();
    if (normalizedHash.isEmpty) {
      return null;
    }

    final records = await _loadRecordMap();
    final candidates = records.values.where(
      (record) => includeDeleted || !record.deleted,
    );

    for (final record in candidates) {
      if (record.contentHash == normalizedHash) {
        return record;
      }
    }

    return null;
  }

  Future<void> saveDocument(DocumentRecord record) async {
    final records = await _loadRecordMap();
    records[record.id] = record;
    await _persistRecordMap(records);
  }

  Future<void> saveDocuments(List<DocumentRecord> documents) async {
    final records = await _loadRecordMap();
    // Validate before map insertion can hide an invalid or duplicate row.
    DocumentRecord.validateOriginalPaths(documents);
    for (final document in documents) {
      records[document.id] = document;
    }
    await _persistRecordMap(records);
  }

  Future<bool> deleteDocumentSoft(String id) async {
    final records = await _loadRecordMap();
    final existing = records[id];
    if (existing == null) {
      return false;
    }

    records[id] = existing.copyWith(
      deleted: true,
      updatedAt: DateTime.now().toUtc(),
    );
    await _persistRecordMap(records);
    return true;
  }

  Future<bool> restoreDocument(String id) async {
    final records = await _loadRecordMap();
    final existing = records[id];
    if (existing == null) {
      return false;
    }

    records[id] = existing.copyWith(
      deleted: false,
      updatedAt: DateTime.now().toUtc(),
    );
    await _persistRecordMap(records);
    return true;
  }

  Future<bool> removeDocumentMetadata(String id) async {
    final records = await _loadRecordMap();
    final removed = records.remove(id);
    if (removed == null) {
      return false;
    }

    await _persistRecordMap(records);
    return true;
  }

  Future<Map<String, DocumentRecord>> _loadRecordMap() async {
    final prefs = await SharedPreferences.getInstance();
    if (!prefs.containsKey(_storageKey)) {
      return <String, DocumentRecord>{};
    }

    final rawValue = prefs.get(_storageKey);
    if (rawValue is! String || rawValue.trim().isEmpty) {
      throw const FormatException('Invalid local document metadata value.');
    }

    final Object? decoded;
    try {
      decoded = jsonDecode(rawValue);
    } on FormatException {
      // The decoder's exception can include the original metadata.
      throw const FormatException('Malformed local document metadata JSON.');
    }

    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Invalid local document metadata root.');
    }
    final recordsJson = decoded['records'];
    if (recordsJson is! List) {
      throw const FormatException('Missing or invalid local document list.');
    }

    return DocumentRecord.decodeCollection(recordsJson);
  }

  Future<void> _persistRecordMap(Map<String, DocumentRecord> records) async {
    DocumentRecord.validateOriginalPaths(records.values);
    final prefs = await SharedPreferences.getInstance();
    final payload = <String, dynamic>{
      'records': records.values.map((record) => record.toJson()).toList(),
    };
    await prefs.setString(_storageKey, jsonEncode(payload));
  }
}
