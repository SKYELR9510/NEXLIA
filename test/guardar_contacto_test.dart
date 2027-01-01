// Guardar contacto: nunca falla en silencio (permiso, error del teléfono, editor del sistema).
// Datos ficticios.
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phone/common.dart';

void main() {
  late List<String> calls;
  late List<String> results;
  late bool editorOk;

  Future<String> add(String n, String p) async {
    calls.add('add:$n:$p');
    return results.removeAt(0);
  }

  Future<bool> perm() async {
    calls.add('perm');
    return true;
  }

  Future<bool> editor(String n, String p) async {
    calls.add('editor:$n:$p');
    return editorOk;
  }

  setUp(() {
    calls = [];
    results = [];
    editorOk = true;
  });

  Future<ContactSaveResult> run(WidgetTester t, String name, String number) async {
    late BuildContext ctx;
    await t.pumpWidget(
      CupertinoApp(
        home: Builder(
          builder: (c) {
            ctx = c;
            return const SizedBox();
          },
        ),
      ),
    );
    final f = saveContact(
      ctx,
      name,
      number,
      add: add,
      askPermission: perm,
      openEditor: editor,
      reload: () async {},
    );
    await t.pumpAndSettle();
    // Cierra el aviso si lo hay.
    if (find.text('OK').evaluate().isNotEmpty) {
      await t.tap(find.text('OK'));
      await t.pumpAndSettle();
    }
    return f;
  }

  testWidgets('se guarda directamente', (t) async {
    results = ['ok'];
    expect(await run(t, ' Ana ', ' +51900000001 '), ContactSaveResult.saved);
    expect(calls, ['add:Ana:+51900000001']);
  });

  testWidgets('sin permiso: lo pide una vez y vuelve a intentar', (t) async {
    results = ['permission', 'ok'];
    expect(await run(t, 'Ana', '+51900000001'), ContactSaveResult.saved);
    expect(calls, ['add:Ana:+51900000001', 'perm', 'add:Ana:+51900000001']);
  });

  testWidgets('si el teléfono no deja guardar: abre el editor del sistema y lo explica', (t) async {
    results = ['error'];
    late BuildContext ctx;
    await t.pumpWidget(
      CupertinoApp(
        home: Builder(
          builder: (c) {
            ctx = c;
            return const SizedBox();
          },
        ),
      ),
    );
    final f = saveContact(
      ctx,
      'Ana',
      '+51900000001',
      add: add,
      askPermission: perm,
      openEditor: editor,
      reload: () async {},
    );
    await t.pumpAndSettle();
    expect(find.text('Termina de guardar el contacto'), findsOneWidget);
    expect(calls, ['add:Ana:+51900000001', 'editor:Ana:+51900000001']);
    await t.tap(find.text('OK'));
    await t.pumpAndSettle();
    expect(await f, ContactSaveResult.openedEditor);
  });

  testWidgets('permiso denegado del todo: editor del sistema', (t) async {
    results = ['permission', 'permission'];
    expect(await run(t, 'Ana', '+51900000001'), ContactSaveResult.openedEditor);
    expect(calls.last, 'editor:Ana:+51900000001');
  });

  testWidgets('ni guardar ni editor: avisa que no se pudo', (t) async {
    results = ['error'];
    editorOk = false;
    late BuildContext ctx;
    await t.pumpWidget(
      CupertinoApp(
        home: Builder(
          builder: (c) {
            ctx = c;
            return const SizedBox();
          },
        ),
      ),
    );
    final f = saveContact(
      ctx,
      'Ana',
      '+51900000001',
      add: add,
      askPermission: perm,
      openEditor: editor,
      reload: () async {},
    );
    await t.pumpAndSettle();
    expect(find.text('No se pudo guardar el contacto'), findsOneWidget);
    await t.tap(find.text('OK'));
    await t.pumpAndSettle();
    expect(await f, ContactSaveResult.failed);
  });

  testWidgets('nombre o número vacíos: no se intenta', (t) async {
    expect(await run(t, '  ', '123'), ContactSaveResult.failed);
    expect(calls, isEmpty);
  });
}
