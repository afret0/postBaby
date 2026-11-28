import 'package:flutter_test/flutter_test.dart';
import 'package:postbaby/ui/list_reorder.dart';

DragEntry col(String id) =>
    DragEntry(kind: DragEntryKind.collection, collectionId: id);

DragEntry folder(String colId, String key) => DragEntry(
    kind: DragEntryKind.folder, collectionId: colId, folderKey: key);

DragEntry req(String colId, String id, {String folderKey = ''}) =>
    DragEntry(
        kind: DragEntryKind.request,
        collectionId: colId,
        requestId: id,
        folderKey: folderKey);

void main() {
  const collectionOrder = ['A', 'B', 'C'];
  final requestOrder = {
    'A': [
      const RequestSlot(id: 'a1', folderKey: ''),
      const RequestSlot(id: 'a2', folderKey: ''),
    ],
    'B': [const RequestSlot(id: 'b1', folderKey: '')],
    'C': <RequestSlot>[],
  };

  ReorderDecision? resolve(List<DragEntry> entries, int old, int next) =>
      resolveListReorder(entries, old, next,
          collectionOrder: collectionOrder, requestOrder: requestOrder);

  group('集合拖动', () {
    final entries = [col('A'), req('A', 'a1'), col('B'), req('B', 'b1'), col('C')];

    test('拖到另一集合头部上方落在其前', () {
      final d = resolve(entries, 4, 2)!;
      expect(d.collection, isTrue);
      expect(d.id, 'C');
      expect(d.target, 1);
    });

    test('拖进另一集合的请求区落在该集合之后', () {
      final d = resolve(entries, 0, 2)!;
      expect(d.collection, isTrue);
      expect(d.id, 'A');
      expect(d.target, 1);
    });

    test('拖到列表末尾落在最后', () {
      final d = resolve(entries, 0, 4)!;
      expect(d.target, 2);
    });

    test('落回自身区块不产生决策', () {
      expect(resolve(entries, 0, 0), isNull);
      expect(resolve(entries, 2, 2), isNull);
    });
  });

  group('接口拖动', () {
    test('同文件夹内下移越过兄弟', () {
      final entries = [col('A'), req('A', 'a1'), req('A', 'a2')];
      final d = resolve(entries, 1, 2)!;
      expect(d.collection, isFalse);
      expect(d.id, 'a1');
      expect(d.target, 1);
    });

    test('同文件夹内上移', () {
      final entries = [col('A'), req('A', 'a1'), req('A', 'a2')];
      final d = resolve(entries, 2, 1)!;
      expect(d.target, 0);
    });

    test('拖到其它集合回弹', () {
      final entries = [col('A'), req('A', 'a1'), col('B'), req('B', 'b1')];
      expect(resolve(entries, 1, 2), isNull);
      expect(resolve(entries, 1, 3), isNull);
    });

    test('跨文件夹回弹', () {
      final order = {
        'A': [
          const RequestSlot(id: 'r1', folderKey: ''),
          const RequestSlot(id: 'f1', folderKey: 'X'),
        ],
      };
      final entries = [col('A'), req('A', 'r1'), folder('A', 'X'), req('A', 'f1', folderKey: 'X')];
      expect(
          resolveListReorder(entries, 1, 3,
              collectionOrder: const ['A'], requestOrder: order),
          isNull);
      expect(
          resolveListReorder(entries, 3, 1,
              collectionOrder: const ['A'], requestOrder: order),
          isNull);
    });

    test('根级请求拖到自身集合顶部归零', () {
      final entries = [col('A'), req('A', 'a1'), req('A', 'a2')];
      final d = resolve(entries, 2, 0)!;
      expect(d.target, 0);
    });

    test('折叠文件夹隐藏兄弟时按完整序计算落点', () {
      final order = {
        'A': [
          const RequestSlot(id: 'a', folderKey: ''),
          const RequestSlot(id: 'x1', folderKey: 'X'),
          const RequestSlot(id: 'x2', folderKey: 'X'),
          const RequestSlot(id: 'c', folderKey: ''),
        ],
      };
      final entries = [col('A'), req('A', 'a'), folder('A', 'X'), req('A', 'c')];
      final d = resolveListReorder(entries, 1, 3,
          collectionOrder: const ['A'], requestOrder: order)!;
      expect(d.id, 'a');
      expect(d.target, 3);
      final up = resolveListReorder(entries, 3, 1,
          collectionOrder: const ['A'], requestOrder: order)!;
      expect(up.id, 'c');
      expect(up.target, 0);
    });

    test('拖到本文件夹末尾追加', () {
      final order = {
        'A': [
          const RequestSlot(id: 'x1', folderKey: 'X'),
          const RequestSlot(id: 'x2', folderKey: 'X'),
          const RequestSlot(id: 'r', folderKey: ''),
        ],
      };
      final entries = [
        col('A'),
        folder('A', 'X'),
        req('A', 'x1', folderKey: 'X'),
        req('A', 'x2', folderKey: 'X'),
        req('A', 'r'),
      ];
      final d = resolveListReorder(entries, 2, 3,
          collectionOrder: const ['A'], requestOrder: order)!;
      expect(d.id, 'x1');
      expect(d.target, 1);
    });

    test('文件夹头不可拖动', () {
      final entries = [col('A'), folder('A', 'X'), req('A', 'a1')];
      expect(resolve(entries, 1, 0), isNull);
    });
  });
}