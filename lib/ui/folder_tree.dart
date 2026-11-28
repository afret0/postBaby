import '../data/app_db.dart';

class FolderNode {
  FolderNode({required this.name, required this.path});

  final String name;
  final List<String> path;
  final List<Object> children = [];

  String get key => path.join('/');

  int get totalCount => children.fold(
      0,
      (sum, child) =>
          sum + (child is FolderNode ? child.totalCount : 1));
}

FolderNode buildFolderTree(Iterable<Request> items) {
  final root = FolderNode(name: '', path: const []);
  final nodes = <String, FolderNode>{'': root};
  for (final request in items) {
    final path = KvEntry.decodeFolderPath(request.folderPath);
    var parent = root;
    for (var depth = 0; depth < path.length; depth++) {
      final prefix = path.sublist(0, depth + 1);
      final key = prefix.join('/');
      var node = nodes[key];
      if (node == null) {
        node = FolderNode(name: path[depth], path: prefix);
        nodes[key] = node;
        parent.children.add(node);
      }
      parent = node;
    }
    parent.children.add(request);
  }
  return root;
}