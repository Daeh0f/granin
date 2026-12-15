part of 'granin_store.dart';

const _backupJsonSyntaxError = FormatException(
  'Файл содержит повреждённый JSON.',
);
const _backupJsonMaxDepth = 32;
const _backupJsonNumberLength = 64;

final _backupRootKeyLength = _longestKey([
  'format',
  'schemaVersion',
  ..._backupColumns.keys,
]);

final _backupRowKeyLength = _longestKey([
  for (final columns in _backupColumns.values) ...columns.keys,
  'candidateIds',
]);

int _longestKey(Iterable<String> keys) =>
    keys.fold(0, (length, key) => key.length > length ? key.length : length);

Future<void> _readBackupJson(
  File file, {
  required void Function(String key, Object? value) onScalar,
  required void Function(String key) onCollection,
  required Future<void> Function(String key, Map<String, Object?> row) onRow,
  required Future<void> Function(Object? value) onCandidate,
}) async {
  final input = _BackupJsonReader(file.openRead().transform(utf8.decoder));
  final seen = <String>{};
  try {
    await input.object(1, (key) async {
      final columns = _backupColumns[key];
      if (columns != null) {
        if (!seen.add(key)) throw _backupJsonSyntaxError;
        await input.array(
          2,
          opened: () => onCollection(key),
          readElement: () async {
            if (key != 'inbox') {
              final flatRow = input.flatRow(columns);
              if (flatRow != null) {
                await onRow(key, flatRow);
                return;
              }
            }
            final row = <String, Object?>{};
            await input.object(3, (field) async {
              final isCandidates = key == 'inbox' && field == 'candidateIds';
              if (columns.containsKey(field) || isCandidates) {
                if (row.containsKey(field)) throw _backupJsonSyntaxError;
                if (isCandidates && await input.nonWhitespace() == 0x5b) {
                  await input.array(
                    4,
                    readElement: () async {
                      await onCandidate(await input.value(5, keep: true));
                    },
                  );
                  row[field] = const <Object?>[];
                } else {
                  row[field] = await input.value(4, keep: true);
                }
              } else {
                await input.skip(4);
              }
            }, maxKeyLength: _backupRowKeyLength);
            await onRow(key, row);
          },
        );
      } else if (key == 'format' || key == 'schemaVersion') {
        if (!seen.add(key)) throw _backupJsonSyntaxError;
        onScalar(key, await input.value(2, keep: true));
      } else {
        await input.skip(2);
      }
    }, maxKeyLength: _backupRootKeyLength);
    if (await input.nonWhitespace() != -1) throw _backupJsonSyntaxError;
  } finally {
    await input.close();
  }
}

/// Reads across UTF-8 chunks and keeps the fields of only the current row.
/// Callbacks provide backpressure while the caller writes the staging table.
class _BackupJsonReader {
  _BackupJsonReader(Stream<String> chunks) : _chunks = StreamIterator(chunks);

  final StreamIterator<String> _chunks;
  String _chunk = '';
  int _offset = 0;
  bool _ended = false;

  Future<void> close() => _chunks.cancel();

  Future<bool> _fill() async {
    while (_offset == _chunk.length && !_ended) {
      try {
        _ended = !await _chunks.moveNext();
      } on FormatException {
        throw _backupJsonSyntaxError;
      }
      if (!_ended) {
        _chunk = _chunks.current;
        _offset = 0;
      }
    }
    return !_ended;
  }

  Future<int> _peek() async => await _fill() ? _chunk.codeUnitAt(_offset) : -1;

  Future<int> _read() async =>
      await _fill() ? _chunk.codeUnitAt(_offset++) : -1;

  Future<int> nonWhitespace() async {
    while (await _fill()) {
      _offset = _skipWhitespaceAt(_offset);
      if (_offset < _chunk.length) return _chunk.codeUnitAt(_offset);
    }
    return -1;
  }

  Future<bool> _consume(int punctuation) async {
    if (await nonWhitespace() != punctuation) return false;
    _offset++;
    return true;
  }

  Future<void> _expect(int punctuation) async {
    if (!await _consume(punctuation)) throw _backupJsonSyntaxError;
  }

  void _checkDepth(int depth) {
    if (depth > _backupJsonMaxDepth) {
      throw const FormatException('В файле слишком глубокая вложенность JSON.');
    }
  }

  /// Exported time rows usually fit within one chunk and contain plain
  /// strings and integers. Leave the cursor untouched on other input so that
  /// the streaming parser can handle escapes, extensions and chunk boundaries.
  Map<String, Object?>? flatRow(Map<String, String> columns) {
    var cursor = _skipWhitespaceAt(_offset);
    if (_unitAt(cursor++) != 0x7b) return null;
    final row = <String, Object?>{};
    while (true) {
      cursor = _skipWhitespaceAt(cursor);
      if (_unitAt(cursor) != 0x22) return null;
      final keyEnd = _plainStringEnd(cursor);
      if (keyEnd == null) return null;
      final key = _chunk.substring(cursor + 1, keyEnd);
      if (!columns.containsKey(key)) return null;
      cursor = _skipWhitespaceAt(keyEnd + 1);
      if (_unitAt(cursor++) != 0x3a) return null;

      cursor = _skipWhitespaceAt(cursor);
      final code = _unitAt(cursor);
      final Object? value;
      if (code == 0x22) {
        final valueEnd = _plainStringEnd(cursor);
        if (valueEnd == null) return null;
        value = _chunk.substring(cursor + 1, valueEnd);
        cursor = valueEnd + 1;
      } else if (code == 0x6e && _chunk.startsWith('null', cursor)) {
        value = null;
        cursor += 4;
      } else {
        final digitsStart = code == 0x2d ? cursor + 1 : cursor;
        var end = digitsStart;
        while (_isDigit(_unitAt(end))) {
          end++;
          if (end - digitsStart > 19) return null;
        }
        if (end == digitsStart ||
            (end - digitsStart > 1 && _unitAt(digitsStart) == 0x30)) {
          return null;
        }
        value = int.tryParse(_chunk.substring(cursor, end));
        if (value == null) return null;
        cursor = end;
      }

      if (row.containsKey(key)) throw _backupJsonSyntaxError;
      row[key] = value;
      cursor = _skipWhitespaceAt(cursor);
      final separator = _unitAt(cursor++);
      if (separator == 0x7d) {
        _offset = cursor;
        return row;
      }
      if (separator != 0x2c) return null;
    }
  }

  int _unitAt(int offset) =>
      offset < _chunk.length ? _chunk.codeUnitAt(offset) : -1;

  int _skipWhitespaceAt(int offset) {
    while (_isWhitespace(_unitAt(offset))) {
      offset++;
    }
    return offset;
  }

  int? _plainStringEnd(int openingQuote) {
    for (var index = openingQuote + 1; index < _chunk.length; index++) {
      final code = _chunk.codeUnitAt(index);
      if (code == 0x22) return index;
      if (code == 0x5c || code < 0x20) return null;
    }
    return null;
  }

  Future<void> object(
    int depth,
    Future<void> Function(String key) readMember, {
    bool keepKeys = true,
    int? maxKeyLength,
  }) async {
    _checkDepth(depth);
    await _expect(0x7b); // Opening brace.
    if (await _consume(0x7d)) return;
    while (true) {
      final key = await _string(keep: keepKeys, maxLength: maxKeyLength);
      await _expect(0x3a); // Colon.
      await readMember(key);
      if (await _consume(0x7d)) return;
      await _expect(0x2c); // Comma.
    }
  }

  Future<void> array(
    int depth, {
    void Function()? opened,
    required Future<void> Function() readElement,
  }) async {
    _checkDepth(depth);
    await _expect(0x5b); // Opening bracket.
    opened?.call();
    if (await _consume(0x5d)) return;
    while (true) {
      await readElement();
      if (await _consume(0x5d)) return;
      await _expect(0x2c); // Comma.
    }
  }

  Future<void> skip(int depth) async {
    await value(depth, keep: false);
  }

  Future<Object?> value(int depth, {required bool keep}) async {
    final code = await nonWhitespace();
    switch (code) {
      case 0x22: // Double quote.
        return _string(keep: keep);
      case 0x7b: // Opening brace.
        await object(depth, (_) => skip(depth + 1), keepKeys: false);
        return const <String, Object?>{};
      case 0x5b: // Opening bracket.
        await array(depth, readElement: () => skip(depth + 1));
        return const <Object?>[];
      case 0x74:
        await _literal('true');
        return true;
      case 0x66:
        await _literal('false');
        return false;
      case 0x6e:
        await _literal('null');
        return null;
      default:
        if (code == 0x2d || _isDigit(code)) return _number(keep: keep);
        throw _backupJsonSyntaxError;
    }
  }

  Future<void> _literal(String literal) async {
    for (final code in literal.codeUnits) {
      if (await _read() != code) throw _backupJsonSyntaxError;
    }
  }

  Future<String> _string({required bool keep, int? maxLength}) async {
    await _expect(0x22);
    var output = keep ? StringBuffer() : null;
    while (await _fill()) {
      final start = _offset;
      while (_offset < _chunk.length) {
        final code = _chunk.codeUnitAt(_offset);
        if (code < 0x20) throw _backupJsonSyntaxError;
        if (code == 0x22 || code == 0x5c) break;
        _offset++;
      }
      if (output != null &&
          maxLength != null &&
          output.length + _offset - start > maxLength) {
        output = null;
      }
      output?.write(_chunk.substring(start, _offset));
      if (_offset == _chunk.length) continue;
      if (_chunk.codeUnitAt(_offset++) == 0x22) return output?.toString() ?? '';
      final escaped = await _escape();
      if (maxLength != null && output?.length == maxLength) output = null;
      output?.writeCharCode(escaped);
    }
    throw _backupJsonSyntaxError;
  }

  Future<int> _escape() async {
    final code = await _read();
    return switch (code) {
      0x22 || 0x2f || 0x5c => code,
      0x62 => 0x08, // Backspace.
      0x66 => 0x0c, // Form feed.
      0x6e => 0x0a, // Line feed.
      0x72 => 0x0d, // Carriage return.
      0x74 => 0x09, // Tab.
      0x75 => await _unicodeEscape(),
      _ => throw _backupJsonSyntaxError,
    };
  }

  Future<int> _unicodeEscape() async {
    var value = 0;
    for (var index = 0; index < 4; index++) {
      final code = await _read();
      final digit = switch (code) {
        >= 0x30 && <= 0x39 => code - 0x30,
        >= 0x41 && <= 0x46 => code - 0x41 + 10,
        >= 0x61 && <= 0x66 => code - 0x61 + 10,
        _ => throw _backupJsonSyntaxError,
      };
      value = (value << 4) + digit;
    }
    return value;
  }

  static bool _isDigit(int code) => code >= 0x30 && code <= 0x39;

  static bool _isWhitespace(int code) =>
      code == 0x20 || code == 0x09 || code == 0x0a || code == 0x0d;

  Future<void> _digits(StringBuffer? output) async {
    if (!_isDigit(await _peek())) throw _backupJsonSyntaxError;
    while (await _fill()) {
      final start = _offset;
      while (_offset < _chunk.length && _isDigit(_chunk.codeUnitAt(_offset))) {
        _offset++;
      }
      if (output != null && output.length <= _backupJsonNumberLength) {
        final remaining = _backupJsonNumberLength + 1 - output.length;
        final end = (start + remaining).clamp(start, _offset);
        output.write(_chunk.substring(start, end));
      }
      if (_offset < _chunk.length) return;
    }
  }

  Future<num?> _number({required bool keep}) async {
    final output = keep ? StringBuffer() : null;
    if (await _peek() == 0x2d) {
      output?.write('-');
      _offset++;
    }
    if (await _peek() == 0x30) {
      output?.write('0');
      _offset++;
    } else {
      await _digits(output);
    }
    if (await _peek() == 0x2e) {
      output?.write('.');
      _offset++;
      await _digits(output);
    }
    final exponent = await _peek();
    if (exponent == 0x65 || exponent == 0x45) {
      output?.write('e');
      _offset++;
      final sign = await _peek();
      if (sign == 0x2b || sign == 0x2d) {
        output?.writeCharCode(sign);
        _offset++;
      }
      await _digits(output);
    }
    if (output == null) return null;
    // Every numeric field in the schema requires a signed 64-bit integer.
    // Keep an oversized valid token distinguishable from a JSON null.
    if (output.length > _backupJsonNumberLength) return double.infinity;
    return num.tryParse(output.toString()) ?? (throw _backupJsonSyntaxError);
  }
}
