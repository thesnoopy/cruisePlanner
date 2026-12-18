import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart'
    show ChangeNotifier, TargetPlatform, debugPrint, defaultTargetPlatform, kIsWeb;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../../commands/local_commands.dart';
import '../../models/share/share_intake_payload.dart';
import '../documents/document_import_service.dart';
import 'share_intake_native_bridge.dart';

part 'durable_assignment.dart';

typedef SharedPreferencesAsyncLoader = Future<SharedPreferences> Function();

class ShareIntakeService extends ChangeNotifier {
  factory ShareIntakeService({
    SharedPreferencesAsyncLoader? preferencesLoader,
    ShareIntakeNativeBridge? nativeBridge,
    Uuid? uuid,
  }) {
    _instance ??= ShareIntakeService._internal(
      nativeBridge: nativeBridge,
      preferencesLoader: preferencesLoader,
      uuid: uuid,
    );
    return _instance!;
  }

  ShareIntakeService._internal({
    ShareIntakeNativeBridge? nativeBridge,
    SharedPreferencesAsyncLoader? preferencesLoader,
    Uuid? uuid,
  })  : _preferencesLoader = preferencesLoader ?? SharedPreferences.getInstance,
        _nativeBridge = nativeBridge ?? const ShareIntakeNativeBridge(),
        _uuid = uuid ?? const Uuid();

  static ShareIntakeService? _instance;
  static const String _storageKey = 'share_intake_queue_v1';

  final SharedPreferencesAsyncLoader _preferencesLoader;
  final ShareIntakeNativeBridge _nativeBridge;
  final Uuid _uuid;

  Future<void>? _initialization;
  StreamSubscription<List<ShareIntakeItem>>? _shareSubscription;
  List<ShareIntakeBatch> _pendingBatches = const <ShareIntakeBatch>[];

  List<ShareIntakeBatch> get pendingBatches =>
      List<ShareIntakeBatch>.unmodifiable(_pendingBatches);

  ShareIntakeBatch? get latestPendingBatch =>
      _pendingBatches.isEmpty ? null : _pendingBatches.last;

  ShareIntakeBatch? getPendingBatch(String batchId) {
    final normalizedId = batchId.trim();
    if (normalizedId.isEmpty) {
      return null;
    }

    for (final batch in _pendingBatches) {
      if (batch.id == normalizedId) {
        return batch;
      }
    }

    return null;
  }

  ShareIntakeItem? getPendingItem({
    required String batchId,
    required int itemIndex,
  }) {
    final batch = getPendingBatch(batchId);
    if (batch == null || itemIndex < 0 || itemIndex >= batch.items.length) {
      return null;
    }

    return batch.items[itemIndex];
  }

  bool get hasPendingBatches => _pendingBatches.isNotEmpty;

  int get pendingItemCount => _pendingBatches.fold<int>(
    0,
    (count, batch) => count + batch.items.length,
  );

  Future<void> initialize() {
    return _initialization ??= _initialize();
  }

  /// Opt-in only. Persist stable identities before handing an item to the
  /// generation writer. A failed acknowledgment leaves the item replayable.
  bool _assigning = false;

  Future<void> _completeAssignment(ShareIntakeItem selected,
      Future<void> Function(String key, ShareIntakeItem item) commit) async {
    await initialize();
    final preferences = await _preferencesLoader();
    final batch = _pendingBatches.singleWhere((b) => b.items.contains(selected));
    if (batch.items.any((i) => i.itemId == null)) {
      final identified = ShareIntakeBatch(
        id: batch.id, source: batch.source, receivedAt: batch.receivedAt,
        items: List.unmodifiable([
          for (final (index, item) in batch.items.indexed)
            item.itemId == null ? item.identified(sha256.convert(utf8.encode(
                jsonEncode([batch.id, index, item.toJson()]))).toString()) : item,
        ]),
      );
      selected = identified.items[batch.items.indexOf(selected)];
      _pendingBatches = List.unmodifiable([
        for (final current in _pendingBatches)
          identical(batch, current) ? identified : current,
      ]);
      notifyListeners();
    }
    final current = _pendingBatches.singleWhere((b) => b.id == batch.id);
    if (selected.kind == ShareIntakeItemKind.url) {
      selected = current.items.firstWhere((i) =>
          i.kind == selected.kind && i.value == selected.value);
    }
    if (current.items.map((i) => i.itemId).toSet().length != current.items.length) {
      throw StateError('Duplicate pending identity');
    }
    await _writeAssignmentQueue(preferences, _pendingBatches);
    if (getPendingBatch(batch.id) != current) {
      throw StateError('Stale assignment selection');
    }
    final key = jsonEncode([batch.id, selected.itemId]);
    await commit(key, selected);
    final latest = getPendingBatch(batch.id);
    if (latest == null || !latest.items.contains(selected)) return;
    final remaining = latest.items.where((item) =>
        item.itemId != selected.itemId &&
        !(selected.kind == ShareIntakeItemKind.url &&
          item.kind == selected.kind && item.value == selected.value)).toList();
    final before = _pendingBatches;
    final after = List<ShareIntakeBatch>.unmodifiable([
      for (final b in before)
        if (b.id != latest.id) b
        else if (remaining.isNotEmpty)
          ShareIntakeBatch(id: b.id, source: b.source, receivedAt: b.receivedAt,
              items: List.unmodifiable(remaining)),
    ]);
    await _writeAssignmentQueue(preferences, after);
    if (!identical(before, _pendingBatches)) {
      await _writeAssignmentQueue(preferences, _pendingBatches);
      throw StateError('Queue changed during acknowledgment');
    }
    _pendingBatches = after;
    notifyListeners();
  }

  Future<void> _writeAssignmentQueue(SharedPreferences preferences,
      List<ShareIntakeBatch> batches) async {
    final payload = jsonEncode([for (final batch in batches) batch.toJson()]);
    if (!await preferences.setString(_storageKey, payload)) {
      throw StateError('Pending assignment persistence failed');
    }
  }

  Future<void> clearPendingBatch(String batchId) async {
    final normalizedId = batchId.trim();
    if (normalizedId.isEmpty) {
      return;
    }

    _pendingBatches = List<ShareIntakeBatch>.unmodifiable(
      _pendingBatches.where((batch) => batch.id != normalizedId),
    );
    await _persist();
    notifyListeners();
  }

  Future<void> clearAllPending() async {
    if (_pendingBatches.isEmpty) {
      return;
    }

    _pendingBatches = const <ShareIntakeBatch>[];
    await _persist();
    notifyListeners();
  }

  Future<void> removePendingItem({
    required String batchId,
    required int itemIndex,
  }) async {
    final normalizedId = batchId.trim();
    if (normalizedId.isEmpty) {
      return;
    }

    final batchIndex = _pendingBatches.indexWhere(
      (batch) => batch.id == normalizedId,
    );
    if (batchIndex < 0) {
      return;
    }

    final batch = _pendingBatches[batchIndex];
    if (itemIndex < 0 || itemIndex >= batch.items.length) {
      return;
    }

    final nextItems = <ShareIntakeItem>[
      ...batch.items.take(itemIndex),
      ...batch.items.skip(itemIndex + 1),
    ];
    final nextBatches = <ShareIntakeBatch>[
      ..._pendingBatches.take(batchIndex),
      if (nextItems.isNotEmpty)
        ShareIntakeBatch(
          id: batch.id,
          source: batch.source,
          receivedAt: batch.receivedAt,
          items: List<ShareIntakeItem>.unmodifiable(nextItems),
        ),
      ..._pendingBatches.skip(batchIndex + 1),
    ];

    _pendingBatches = List<ShareIntakeBatch>.unmodifiable(nextBatches);
    await _persist();
    notifyListeners();
  }

  Future<void> _initialize() async {
    await _loadPersisted();
    if (_shareSubscription != null || kIsWeb) {
      return;
    }

    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
      case TargetPlatform.iOS:
        await _initializeNative();
        return;
      case TargetPlatform.fuchsia:
      case TargetPlatform.linux:
      case TargetPlatform.macOS:
      case TargetPlatform.windows:
        return;
    }
  }

  Future<void> _initializeNative() async {
    final initialItems = await _nativeBridge.getInitialSharedItems();

    _shareSubscription = _nativeBridge.sharedItemsStream.listen(
      (items) {
        unawaited(
          _captureSharedItems(
            items,
            source: ShareIntakeSource.resumedShare,
          ),
        );
      },
      onError: (Object error, StackTrace stackTrace) {
        debugPrint('Share intake stream error: $error');
      },
    );

    await _captureSharedItems(
      initialItems,
      source: ShareIntakeSource.initialLaunch,
    );
  }

  Future<void> _captureSharedItems(
    List<ShareIntakeItem> items, {
    required ShareIntakeSource source,
  }) async {
    if (items.isEmpty) {
      return;
    }

    final batch = ShareIntakeBatch(
      id: _uuid.v4(),
      source: source,
      receivedAt: DateTime.now().toUtc(),
      items: items,
    );

    _pendingBatches = List<ShareIntakeBatch>.unmodifiable(
      <ShareIntakeBatch>[
        ..._pendingBatches,
        batch,
      ],
    );
    await _persist();
    notifyListeners();
  }

  Future<void> _loadPersisted() async {
    final preferences = await _preferencesLoader();
    final rawValue = preferences.getString(_storageKey);
    if (rawValue == null || rawValue.trim().isEmpty) {
      _pendingBatches = const <ShareIntakeBatch>[];
      return;
    }

    try {
      final decoded = jsonDecode(rawValue);
      if (decoded is! List) {
        _pendingBatches = const <ShareIntakeBatch>[];
        return;
      }

      final batches = decoded
          .whereType<Map>()
          .map(
            (item) => ShareIntakeBatch.fromJson(
              Map<String, dynamic>.from(
                item.map((key, value) => MapEntry(key.toString(), value)),
              ),
            ),
          )
          .whereType<ShareIntakeBatch>()
          .toList(growable: false);

      _pendingBatches = List<ShareIntakeBatch>.unmodifiable(batches);
    } catch (_) {
      _pendingBatches = const <ShareIntakeBatch>[];
    }
  }

  Future<void> _persist() async {
    final preferences = await _preferencesLoader();
    final payload = jsonEncode(
      _pendingBatches.map((batch) => batch.toJson()).toList(growable: false),
    );
    await preferences.setString(_storageKey, payload);
  }
}
