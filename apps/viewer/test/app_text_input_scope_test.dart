@Tags(['platform'])
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shen_view/src/presentation/components/app_text_input_scope.dart';

void main() {
  testWidgets(
    'inactive focus is ignored before its mounted element is disposed',
    (tester) async {
      final focus = FocusNode();
      addTearDown(focus.dispose);
      var checked = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Focus(
            focusNode: focus,
            child: _DeactivationProbe(
              onDeactivate: () {
                final staleContext =
                    FocusManager.instance.primaryFocus!.context! as Element;
                expect(staleContext.mounted, isTrue);
                expect(staleContext.debugIsActive, isFalse);
                expect(activeFocusContext, isNull);
                expect(focusedTextEditor, isNull);
                checked = true;
              },
            ),
          ),
        ),
      );
      focus.requestFocus();
      await tester.pump();
      expect(activeFocusContext, same(focus.context));
      expect(
        activeFocusContext?.findAncestorWidgetOfExactType<MaterialApp>(),
        isNotNull,
      );
      await tester.pumpWidget(const SizedBox());
      expect(checked, isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('focused text lookup follows live editors and canvas focus', (
    tester,
  ) async {
    final editor = FocusNode();
    final readOnly = FocusNode();
    final canvas = FocusNode();
    final controller = TextEditingController();
    addTearDown(editor.dispose);
    addTearDown(readOnly.dispose);
    addTearDown(canvas.dispose);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              TextField(focusNode: editor, controller: controller),
              TextField(focusNode: readOnly, readOnly: true),
              Focus(focusNode: canvas, child: const SizedBox()),
            ],
          ),
        ),
      ),
    );
    editor.requestFocus();
    await tester.pumpAndSettle();
    expect(focusedTextEditor?.controller, same(controller));
    readOnly.requestFocus();
    await tester.pumpAndSettle();
    expect(focusedTextEditor?.readOnly, isTrue);
    canvas.requestFocus();
    await tester.pumpAndSettle();
    expect(focusedTextEditor, isNull);
    editor.requestFocus();
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    expect(focusedTextEditor, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Windows IME follows editable focus without interrupting composition',
    (tester) async {
      const channel = MethodChannel('shenview/text_input');
      final changes = <bool>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expectSync(call.method, 'setEnabled');
        changes.add(call.arguments as bool);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final editor = FocusNode();
      final canvas = FocusNode();
      final readOnly = FocusNode();
      final controller = TextEditingController();
      addTearDown(editor.dispose);
      addTearDown(canvas.dispose);
      addTearDown(readOnly.dispose);
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        AppTextInputScope(
          child: MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  TextField(focusNode: editor, controller: controller),
                  TextField(focusNode: readOnly, readOnly: true),
                  Focus(focusNode: canvas, child: const SizedBox()),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(changes, isNotEmpty);
      expect(changes.every((enabled) => !enabled), isTrue);
      editor.requestFocus();
      await tester.pumpAndSettle();
      expect(changes.last, isTrue);
      final beforeComposition = changes.length;
      expect(focusedTextEditor?.controller, same(controller));
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'zhong',
          selection: TextSelection.collapsed(offset: 5),
          composing: TextRange(start: 0, end: 5),
        ),
      );
      await tester.pumpAndSettle();
      expect(controller.value.composing, const TextRange(start: 0, end: 5));
      expect(changes.length, beforeComposition);
      canvas.requestFocus();
      FocusManager.instance.applyFocusChangesIfNeeded();
      await tester.idle();
      expect(changes.last, isFalse, reason: '失去编辑焦点后不能等待下一帧才关闭输入法');
      await tester.pumpAndSettle();
      expect(changes.last, isFalse);
      expect(focusedTextEditor, isNull);
      final beforeReadOnly = changes.length;
      readOnly.requestFocus();
      await tester.pumpAndSettle();
      expect(changes.last, isFalse);
      expect(changes.length, greaterThan(beforeReadOnly));
      editor.requestFocus();
      await tester.pumpAndSettle();
      expect(changes.last, isTrue);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    },
    skip: !Platform.isWindows,
  );

  testWidgets(
    'late platform input attachment cannot enable IME after canvas refocus',
    (tester) async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const channel = MethodChannel('shenview/text_input');
      final changes = <bool>[];
      final attach = Completer<void>();
      var holdShow = false;
      messenger.setMockMethodCallHandler(channel, (call) async {
        changes.add(call.arguments as bool);
        return null;
      });
      messenger.setMockMethodCallHandler(SystemChannels.textInput, (
        call,
      ) async {
        if (holdShow && call.method == 'TextInput.show') await attach.future;
        return null;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(channel, null);
        tester.testTextInput.register();
      });
      final editor = FocusNode();
      final canvas = FocusNode();
      addTearDown(editor.dispose);
      addTearDown(canvas.dispose);
      await tester.pumpWidget(
        AppTextInputScope(
          child: MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  TextField(focusNode: editor),
                  Focus(focusNode: canvas, child: const SizedBox()),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      holdShow = true;
      editor.requestFocus();
      await tester.pump();
      await tester.idle();
      expect(changes.every((enabled) => !enabled), isTrue);
      canvas.requestFocus();
      FocusManager.instance.applyFocusChangesIfNeeded();
      await tester.idle();
      expect(changes.last, isFalse);
      attach.complete();
      await tester.pumpAndSettle();
      expect(changes.every((enabled) => !enabled), isTrue);
      holdShow = false;
      editor.requestFocus();
      await tester.pumpAndSettle();
      expect(changes.last, isTrue);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    },
    skip: !Platform.isWindows,
  );
}

class _DeactivationProbe extends StatefulWidget {
  const _DeactivationProbe({required this.onDeactivate});
  final VoidCallback onDeactivate;

  @override
  State<_DeactivationProbe> createState() => _DeactivationProbeState();
}

class _DeactivationProbeState extends State<_DeactivationProbe> {
  @override
  void deactivate() {
    widget.onDeactivate();
    super.deactivate();
  }

  @override
  Widget build(BuildContext context) => const SizedBox();
}
