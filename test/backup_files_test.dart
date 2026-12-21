import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:granin/backup_files.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('dev.granin.app/backup_files');
  const files = BackupFiles();
  const path = '/private/cache/backup-files/session/backup.json';
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('createTemporaryFile returns the private staging file', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'createTemporaryFile');
      expect(call.arguments, isNull);
      return path;
    });
    expect((await files.createTemporaryFile()).path, path);
  });

  test(
    'save sends only the staging path and returns the picker outcome',
    () async {
      for (final saved in ['Резервная копия (1).json', null]) {
        messenger.setMockMethodCallHandler(channel, (call) async {
          expect(call.method, 'save');
          expect(call.arguments, path);
          return saved;
        });
        expect(await files.save(File(path)), saved);
      }
    },
  );

  test('open returns the selected document or null for cancellation', () async {
    const displayName = 'Резервная копия.json';
    for (final opened in [
      {'sourceId': 'document1', 'displayName': displayName},
      null,
    ]) {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'open');
        expect(call.arguments, isNull);
        return opened;
      });
      final result = await files.open();
      if (opened == null) {
        expect(result, isNull);
      } else {
        expect(result?.displayName, displayName);
      }
    }
  });

  test(
    'selected backup is streamed in order, closed once, and cannot be reopened',
    () async {
      final calls = <String>[];
      final chunks = [
        Uint8List.fromList([1, 2]),
        Uint8List.fromList([3]),
      ];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        if (call.method == 'open') {
          return {'sourceId': 'document', 'displayName': 'Копия'};
        }
        expect(call.arguments, 'document');
        if (call.method == 'read' && chunks.isNotEmpty) {
          return chunks.removeAt(0);
        }
        return null;
      });
      final source = (await files.open())!;
      expect(await source.read().toList(), [
        [1, 2],
        [3],
      ]);
      await source.close();
      expect(calls, ['open', 'read', 'read', 'read', 'close']);
      await expectLater(source.read(), emitsError(isA<StateError>()));
    },
  );

  test(
    'cancelling consumption closes the source before any further read',
    () async {
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return switch (call.method) {
          'open' => {'sourceId': 'one', 'displayName': 'Копия'},
          'read' => Uint8List.fromList([1]),
          _ => null,
        };
      });
      final source = (await files.open())!;
      expect(await source.read().first, [1]);
      expect(calls, ['open', 'read', 'close']);
    },
  );

  test(
    'disk-space and transport failures retain their platform codes',
    () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        throw PlatformException(
          code: switch (call.method) {
            'createTemporaryFile' => 'no_space',
            'save' => 'write_failed',
            _ => 'read_failed',
          },
        );
      });
      await expectLater(
        files.createTemporaryFile(),
        _platformError('no_space'),
      );
      await expectLater(files.save(File(path)), _platformError('write_failed'));
      await expectLater(files.open(), _platformError('read_failed'));
    },
  );

  test('incomplete channel replies are reported as errors', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      return call.method == 'createTemporaryFile' ? null : {'path': path};
    });
    await expectLater(
      files.createTemporaryFile(),
      _platformError('invalid_reply'),
    );
    await expectLater(files.open(), _platformError('invalid_reply'));
  });
}

Matcher _platformError(String code) => throwsA(
  isA<PlatformException>().having((error) => error.code, 'code', code),
);
