enum DragEntryKind { collection, folder, request }

class DragEntry {
  const DragEntry({
    required this.kind,
    required this.collectionId,
    this.requestId = '',
    this.folderKey = '',
  });

  final DragEntryKind kind;
  final String collectionId;
  final String requestId;
  final String folderKey;
}

class RequestSlot {
  const RequestSlot({required this.id, required this.folderKey});

  final String id;
  final String folderKey;
}

class ReorderDecision {
  const ReorderDecision({
    required this.collection,
    required this.id,
    required this.target,
  });

  final bool collection;
  final String id;
  final int target;
}

ReorderDecision? resolveListReorder(
  List<DragEntry> entries,
  int oldIndex,
  int newIndex, {
  required List<String> collectionOrder,
  required Map<String, List<RequestSlot>> requestOrder,
}) {
  final to = newIndex;
  if (to == oldIndex || oldIndex < 0 || oldIndex >= entries.length) {
    return null;
  }
  final dragged = entries[oldIndex];
  final remaining = [...entries]..removeAt(oldIndex);
  final next = to < remaining.length ? remaining[to] : null;
  final prev = to > 0 ? remaining[to - 1] : null;

  if (dragged.kind == DragEntryKind.collection) {
    final from = collectionOrder.indexOf(dragged.collectionId);
    if (from < 0) {
      return null;
    }
    if (next == null) {
      return ReorderDecision(
          collection: true,
          id: dragged.collectionId,
          target: collectionOrder.length - 1);
    }
    if (next.kind == DragEntryKind.collection) {
      if (next.collectionId == dragged.collectionId) {
        return null;
      }
      final n = collectionOrder.indexOf(next.collectionId);
      return ReorderDecision(
          collection: true,
          id: dragged.collectionId,
          target: n - (from < n ? 1 : 0));
    }
    if (next.collectionId == dragged.collectionId) {
      return null;
    }
    return ReorderDecision(
        collection: true,
        id: dragged.collectionId,
        target: collectionOrder.indexOf(next.collectionId));
  }

  if (dragged.kind != DragEntryKind.request) {
    return null;
  }
  final whole = requestOrder[dragged.collectionId];
  if (whole == null) {
    return null;
  }
  final from = whole.indexWhere((r) => r.id == dragged.requestId);
  if (from < 0) {
    return null;
  }
  final siblings =
      whole.where((r) => r.folderKey == dragged.folderKey).toList();
  final last = whole.indexWhere((r) => r.id == siblings.last.id);

  ReorderDecision append() => ReorderDecision(
      collection: false,
      id: dragged.requestId,
      target: from < last ? last : last + 1);

  if (next != null &&
      next.kind == DragEntryKind.request &&
      next.collectionId == dragged.collectionId &&
      next.folderKey == dragged.folderKey) {
    final n = whole.indexWhere((r) => r.id == next.requestId);
    if (n == from) {
      return null;
    }
    return ReorderDecision(
        collection: false,
        id: dragged.requestId,
        target: n - (from < n ? 1 : 0));
  }
  if (next != null &&
      next.kind == DragEntryKind.collection &&
      next.collectionId == dragged.collectionId &&
      dragged.folderKey == '') {
    return ReorderDecision(
        collection: false, id: dragged.requestId, target: 0);
  }
  if (next != null &&
      next.kind == DragEntryKind.folder &&
      next.collectionId == dragged.collectionId &&
      dragged.folderKey == '' &&
      (prev == null ||
          (prev.kind == DragEntryKind.collection &&
              prev.collectionId == dragged.collectionId))) {
    return append();
  }
  if (prev != null &&
      prev.kind == DragEntryKind.request &&
      prev.collectionId == dragged.collectionId &&
      prev.folderKey == dragged.folderKey) {
    return append();
  }
  return null;
}