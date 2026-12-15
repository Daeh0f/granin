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

  Future<({File file, String displayName})?> open() async {
    final document = await _channel.invokeMapMethod<String, Object?>('open');
    if (document == null) return null;
    final path = document['path'];
    final displayName = document['displayName'];
    if (path is! String ||
        path.isEmpty ||
        displayName is! String ||
        displayName.isEmpty) {
      throw PlatformException(
        code: 'invalid_reply',
        message: 'Expected the path and display name of the selected backup',
      );
    }
    return (file: File(path), displayName: displayName);
  }
}
