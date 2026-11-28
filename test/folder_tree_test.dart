import 'package:flutter_test/flutter_test.dart';
import 'package:postbaby/data/app_db.dart';
import 'package:postbaby/ui/folder_tree.dart';

Request _req(String id, String folderPath, int order) => Request(
      id: id,
      collectionId: 'c1',
      name: id,
      method: 'GET',
      url: 'https://a/$id',
      headers: '[]',
      params: '[]',
      bodyMode: 'none',
      body: '',
      description: '',
      examples: '[]',
      folderPath: folderPath,
      sortKey: order,
      createAt: 0,
      updateAt: 0,
    );

void main() {
  group('folder tree', () {
    test('groups nested paths preserving first-seen order', () {
      final root = buildFolderTree([
        _req('root1', '[]', 0),
        _req('deep', '["internal","sub"]', 1),
        _req('list', '["internal"]', 2),
        _req('root2', '[]', 3),
        _req('other', '["misc"]', 4),
      ]);
      expect(root.children.length, 4);
      expect((root.children[0] as Request).id, 'root1');
      final internal = root.children[1] as FolderNode;
      expect(internal.name, 'internal');
      expect(internal.key, 'internal');
      expect(internal.totalCount, 2);
      final sub = internal.children[0] as FolderNode;
      expect(sub.key, 'internal/sub');
      expect((sub.children.single as Request).id, 'deep');
      expect((internal.children[1] as Request).id, 'list');
      expect((root.children[2] as Request).id, 'root2');
      expect((root.children[3] as FolderNode).name, 'misc');
    });

    test('empty and invalid paths fall back to root', () {
      final root = buildFolderTree([
        _req('a', '', 0),
        _req('b', '{"a":1}', 1),
        _req('c', '[]', 2),
      ]);
      expect(root.children.length, 3);
      expect(root.children.every((child) => child is Request), true);
      expect(root.totalCount, 3);
    });
  });
}