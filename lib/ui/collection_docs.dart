import 'dart:developer' as developer;

import 'package:flutter/material.dart';

import '../data/app_db.dart';
import '../state/app_state.dart';
import 'history_dialog.dart';
import 'markdown_field.dart';
import 'request_editor.dart';
import 'theme.dart';
import 'widgets.dart';

class CollectionDocs extends StatelessWidget {
  const CollectionDocs({super.key, required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    final tokens = pbOf(context);
    final id = state.docCollectionId;
    if (id == null) {
      return const SizedBox.shrink();
    }
    final found = state.collections.where((c) => c.id == id).toList();
    if (found.isEmpty) {
      return const SizedBox.shrink();
    }
    final collection = found.first;
    final pathKey = FolderDocs.keyOf(state.docFolderPath);
    final targetKey = '$id:$pathKey';
    final crumbs = [
      collection.name,
      ...state.docFolderPath,
    ].join(' / ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(spaceMd, spaceSm, spaceMd, 0),
          child: Text(
            '${state.docIsFolder ? '文件夹' : '集合'} · $crumbs',
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: textCaption, color: tokens.inkFaint),
          ),
        ),
        _nameRow(context, tokens, targetKey, collection.name),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(spaceMd, spaceXs, spaceMd, spaceMd),
            child: PbMarkdownField(
              key: ValueKey('docDesc:$targetKey'),
              text: state.docDescription,
              hint: state.docIsFolder
                  ? '文件夹说明（支持 Markdown，点击编辑；发布文档页展示，随同步与 Postman 导出携带）'
                  : '集合说明（支持 Markdown，点击编辑；发布文档页展示，随同步与 Postman 导出携带）',
              onChanged: (description) {
                state.updateDoc(description: description);
              },
            ),
          ),
        ),
      ],
    );
  }

  Widget _nameRow(BuildContext context, PbTokens tokens, String targetKey,
      String collectionName) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(spaceMd, spaceXs, spaceSm, spaceXs),
      child: Row(
        children: [
          Expanded(
            child: PbInlineName(
              key: ValueKey('docName:$targetKey'),
              name: state.docName,
              onRename: (name) {
                state.updateDoc(name: name);
              },
            ),
          ),
          if (!state.autoSave)
            Semantics(
              label: '保存',
              button: true,
              child: PbIconButton(
                icon: Icons.save_outlined,
                color: state.docDirty ? tokens.accentText : null,
                onPressed: state.docDirty
                    ? () {
                        developer.log(
                            'hit, 说明手动保存按钮, collectionId: ${state.docCollectionId}');
                        state.saveDocNow();
                      }
                    : null,
              ),
            ),
          PbIconButton(
            icon: Icons.history_outlined,
            tooltip: '历史版本',
            onPressed: () => showHistory(context, state,
                recordId: state.docCollectionId,
                title: '历史 · $collectionName'),
          ),
        ],
      ),
    );
  }
}