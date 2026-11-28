import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:postbaby/ui/theme.dart';

void main() {
  for (final brightness in Brightness.values) {
    final theme = buildPbTheme(brightness);
    final cursors = <String, WidgetStateProperty<MouseCursor?>?>{
      'filledButton': theme.filledButtonTheme.style?.mouseCursor,
      'textButton': theme.textButtonTheme.style?.mouseCursor,
      'iconButton': theme.iconButtonTheme.style?.mouseCursor,
      'outlinedButton': theme.outlinedButtonTheme.style?.mouseCursor,
      'tabBar': theme.tabBarTheme.mouseCursor,
      'listTile': theme.listTileTheme.mouseCursor,
      'popupMenu': theme.popupMenuTheme.mouseCursor,
      'checkbox': theme.checkboxTheme.mouseCursor,
    };
    cursors.forEach((name, cursor) {
      testWidgets('$name hover 小手 ${brightness.name}', (tester) async {
        expect(cursor, isNotNull, reason: '$name 未配置 mouseCursor');
        expect(cursor!.resolve(<WidgetState>{}), SystemMouseCursors.click);
        expect(
            cursor.resolve({WidgetState.disabled}), SystemMouseCursors.basic);
      });
    });
  }
}