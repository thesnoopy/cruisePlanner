part of 'share_intake_service.dart';

extension DurableAssignment on ShareIntakeService {
  /// A receipt retry needs neither the native source nor a new capture.
  Future<void> assignPending(LocalCommands commands, ShareIntakeItem selected,
      Target owner, Assignment request, {Uint8List? snapshot,
      String? effectiveUrl, String? title}) async {
    if (_assigning) throw StateError('Assignment in progress');
    _assigning = true;
    try {
      if (selected.kind == ShareIntakeItemKind.url) {
        DocumentImportService.checkedUrl(selected.value);
        if (effectiveUrl != null) DocumentImportService.checkedUrl(effectiveUrl);
      }
      final pdf = snapshot == null ? null : Uint8List.fromList(snapshot);
      await _completeAssignment(selected, (key, item) async {
        if (await commands.assigned(owner, key, request)) return;
        final parts = <PreparedDocument>[];
        if (request == Assignment.file && item.isFileBased) {
          parts.add(await DocumentImportService.prepareFile(File(item.value),
              title: title));
        } else if (item.kind == ShareIntakeItemKind.url &&
            request != Assignment.file) {
          final source = DocumentImportService.checkedUrl(item.value);
          if (request.parts.contains('url')) {
            parts.add(DocumentImportService.prepareLink(source, title: title));
          }
          if (request.parts.contains('pdf')) {
            if (pdf == null || pdf.isEmpty) throw StateError('Missing snapshot');
            parts.add(DocumentImportService.prepareBytes(pdf,
                fileName: 'snapshot.pdf', title: title, sourceUrl: source,
                effectiveUrl: effectiveUrl));
          }
        } else {
          throw ArgumentError('Unsupported assignment');
        }
        await commands.assign(owner, key, request, parts);
      });
    } finally {
      _assigning = false;
    }
  }
}
