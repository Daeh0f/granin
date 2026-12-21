import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:granin/data/granin_store.dart';
import 'package:granin/main.dart';
import 'package:granin/ui/granin_theme.dart';
import 'package:granin/ui/parser_settings_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _parser = MethodChannel('granin/parser_settings');
const _diagnostics = MethodChannel('dev.granin.app/auto_tracking_diagnostics');

void main() {
  testWidgets('diagnostics requires consent and can be turned off', (
    tester,
  ) async {
    sqfliteFfiInit();
    final store = (await tester.runAsync(
      () => GraninStore.open(
        factory: databaseFactoryFfiNoIsolate,
        databasePath: inMemoryDatabasePath,
      ),
    ))!;
    addTearDown(store.close);
    var enabled = false;
    final mutations = <bool>[];
    _mock(_diagnostics, (call) async {
      if (call.method == 'setEnabled') {
        enabled = call.arguments as bool;
        mutations.add(enabled);
      } else {
        expect(call.method, 'getState');
      }
      return {'enabled': enabled};
    });
    tester.view.physicalSize = const Size(393, 852);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(GraninApp(database: Future.value(store)));
    await tester.runAsync(() async {
      await store.projects();
      await tester.pumpAndSettle();
    });
    await _tap(tester, find.byTooltip('Настройки'));
    final label = find.text('Диагностика автоучёта');
    await _tap(tester, label);
    expect(
      find.textContaining('будут сохраняться расшифровка'),
      findsOneWidget,
    );
    expect(mutations, isEmpty);
    await _tap(tester, find.text('Отмена'));
    expect(mutations, isEmpty);
    await _tap(tester, label);
    await _tap(tester, find.text('Включить'));
    expect(find.textContaining('Журнал сохраняет'), findsOneWidget);
    expect(mutations, [true]);

    await _tap(tester, find.byTooltip('Назад'));
    await _tap(tester, find.byTooltip('Настройки'));
    expect(find.textContaining('Журнал сохраняет'), findsOneWidget);
    await _tap(tester, label);
    expect(mutations, [true, false]);
    expect(find.textContaining('При включении журнал'), findsOneWidget);
  });

  testWidgets('first use shows DeepSeek Flash and cancel discards the draft', (
    tester,
  ) async {
    _mock(_parser, (call) async {
      expect(call.method, 'read');
      return null;
    });
    await _openParser(tester, size: const Size(320, 570), scale: 1.8);
    Finder field(String hint) => find.byWidgetPredicate(
      (widget) => widget is TextField && widget.decoration?.hintText == hint,
    );
    final url = field('https://адрес-сервера/v1');
    final model = field('Имя модели на сервере');
    final key = field('Введите ключ API');
    final scrollable = find
        .descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        )
        .first;
    expect(
      tester.widget<TextField>(url).controller!.text,
      'https://api.deepseek.com',
    );
    await tester.scrollUntilVisible(model, 80, scrollable: scrollable);
    expect(tester.widget<TextField>(model).controller!.text, 'deepseek-flash');
    await tester.scrollUntilVisible(key, 80, scrollable: scrollable);
    await tester.enterText(key, 'test-draft');
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(key).obscureText, isTrue);
    final save = find.widgetWithText(GraninButton, 'Сохранить');
    await tester.scrollUntilVisible(save, 80, scrollable: scrollable);
    expect(tester.widget<GraninButton>(save).onPressed, isNotNull);
    await _tap(tester, find.text('Отмена'));
    await _tap(tester, find.text('Открыть'));
    await tester.scrollUntilVisible(key, 80, scrollable: scrollable);
    expect(tester.widget<TextField>(key).controller!.text, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'an edited address clears the draft key and does not send the stored key',
    (tester) async {
      const home = 'https://model.home.example/v1';
      var stored = <String, Object>{
        'baseUrl': 'https://api.deepseek.com',
        'model': 'deepseek-flash',
        'hasKey': true,
      };
      final saves = <Map<Object?, Object?>>[];
      _mock(_parser, (call) async {
        switch (call.method) {
          case 'read':
            return stored;
          case 'save':
            final args = call.arguments as Map<Object?, Object?>;
            saves.add(args);
            stored = {
              'baseUrl': args['baseUrl']! as String,
              'model': args['model']! as String,
              'hasKey': false,
            };
            return null;
          default:
            throw StateError('Unexpected parser method ${call.method}');
        }
      });
      await _openParser(tester);
      final fields = find.byType(TextField);
      expect(tester.widget<TextField>(fields.at(2)).controller!.text, isEmpty);
      expect(find.text('Ключ сохранён для этого адреса.'), findsOneWidget);
      await tester.enterText(fields.at(2), 'test-draft');
      await tester.enterText(fields.at(0), home);
      await tester.enterText(fields.at(1), 'llama-3.1');
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(fields.at(2)).controller!.text, isEmpty);
      expect(find.textContaining('Сохранённый ключ привязан'), findsOneWidget);
      await _tap(tester, find.text('Сохранить'));
      expect(saves, [
        {'baseUrl': home, 'model': 'llama-3.1', 'key': null},
      ]);
      await _tap(tester, find.text('Открыть'));
      expect(find.text('Этот адрес настроен без ключа.'), findsOneWidget);
    },
  );
}

void _mock(
  MethodChannel channel,
  Future<Object?> Function(MethodCall) handler,
) {
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(channel, handler);
  addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
}

Future<void> _openParser(
  WidgetTester tester, {
  Size size = const Size(393, 852),
  double scale = 1,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  await tester.pumpWidget(
    MaterialApp(
      theme: graninTheme(),
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute(builder: (_) => const ParserSettingsScreen()),
            ),
            child: const Text('Открыть'),
          ),
        ),
      ),
    ),
  );
  await _tap(tester, find.text('Открыть'));
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pumpAndSettle();
}
