import 'dart:io';

import 'package:flutter/services.dart';

class BackupFiles {
  const BackupFiles();

  static const _channel = MethodChannel('dev.granin.app/backup_files');

  Future<File> createTemporaryFile() async {
    final path = await _channel.invokeMethod<String>('createTemporaryFile');
    if (path == null || path.isEmpty) {
      throw PlatformException(
        code: 'invalid_reply',
        message: 'Expected the path of a temporary backup file',
      );
    }
    return File(path);
  }

  Future<String?> save(File file) =>
      _channel.invokeMethod<String>('save', file.path);

  Future<BackupSource?> open() async {
    final document = await _channel.invokeMapMethod<String, Object?>('open');
    if (document == null) return null;
    final id = document['sourceId'];
    final displayName = document['displayName'];
    if (id is! String || id.isEmpty) {
      throw PlatformException(code: 'invalid_reply');
    }
    if (displayName is! String || displayName.isEmpty) {
      await BackupSource._(id, '').close();
      throw PlatformException(code: 'invalid_reply');
    }
    return BackupSource._(id, displayName);
  }
}

final class BackupSource {
  BackupSource._(this._id, this.displayName);

  static const _maxChunkSize = 64 * 1024;
  final String _id;
  final String displayName;
  bool _closed = false;
  bool _started = false;

  Stream<List<int>> read() async* {
    if (_closed || _started) throw StateError('Backup source is single use');
    _started = true;
    try {
      while (!_closed) {
        final bytes = await BackupFiles._channel.invokeMethod<Uint8List>(
          'read',
          _id,
        );
        if (bytes == null || _closed) return;
        if (bytes.isEmpty || bytes.length > _maxChunkSize) {
          throw PlatformException(code: 'invalid_reply');
        }
        yield bytes;
      }
    } finally {
      await close();
    }
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    try {
      await BackupFiles._channel.invokeMethod<void>('close', _id);
    } on PlatformException {
      // The Activity also owns and closes the source.
    } on MissingPluginException {
      // The engine may have detached during the import.
    }
  }
}
