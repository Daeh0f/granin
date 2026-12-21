import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../backup_files.dart';
import '../data/granin_store.dart';
import '../dictation/dictation.dart';
import 'granin_theme.dart';
import 'parser_settings_screen.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    required this.store,
    required this.onRestored,
    this.dictation,
    super.key,
  });

  final GraninStore store;
  final Future<void> Function() onRestored;
  final Dictation? dictation;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool? _diagnostics;
  bool _diagnosticsBusy = false;
  bool _diagnosticsReadFailed = false;

  @override
  void initState() {
    super.initState();
    _readDiagnostics();
  }

  Future<void> _readDiagnostics() async {
    final dictation = widget.dictation;
    if (dictation == null) return;
    try {
      final enabled = await dictation.readDiagnosticsEnabled();
      if (mounted) {
        setState(() {
          _diagnostics = enabled;
          _diagnosticsReadFailed = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _diagnostics = null;
          _diagnosticsReadFailed = true;
        });
      }
    }
  }

  Future<void> _toggleDiagnostics() async {
    final dictation = widget.dictation;
    final enabled = _diagnostics;
    if (dictation == null || enabled == null || _diagnosticsBusy) return;
    setState(() => _diagnosticsBusy = true);
    try {
      if (!enabled) {
        final accepted = await showDialog<bool>(
          context: context,
          barrierColor: const Color(0x7A202D24),
          builder: (_) => const _SettingsDialog(
            title: 'Включить диагностику автоучёта?',
            message:
                'На устройстве будут сохраняться расшифровка и результат '
                'автоучёта: амбиция, минуты и дата. Журнал доступен через ADB '
                'и хранит до 100 последних записей за 7 дней. '
                'Выключение очищает журнал.',
            icon: PhosphorIconsRegular.warning,
            actionLabel: 'Включить',
            dismissLabel: 'Отмена',
            fileName: null,
            error: false,
            destructive: false,
          ),
        );
        if (!mounted || accepted != true) return;
      }
      await dictation.setDiagnosticsEnabled(!enabled);
      if (mounted) setState(() => _diagnostics = !enabled);
    } catch (_) {
      if (mounted) {
        showSaveError(context, 'Не удалось изменить настройку диагностики.');
        await _readDiagnostics();
      }
    } finally {
      if (mounted) setState(() => _diagnosticsBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) => GraninPage(
    child: Column(
      children: [
        const ScreenHeader('Настройки', titleMaxLines: null),
        Expanded(
          child: ListView(
            padding: graninGutter.add(
              const EdgeInsets.only(top: 24, bottom: 20),
            ),
            children: [
              _SettingsAction(
                title: 'Резервные копии',
                subtitle: 'Сохранение и восстановление',
                icon: const Icon(PhosphorIconsRegular.copy),
                onTap: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) => _BackupScreen(
                      store: widget.store,
                      onRestored: widget.onRestored,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              _SettingsAction(
                title: 'Текстовый разбор',
                subtitle: 'Модель для разбора расшифровок',
                icon: const Image(
                  image: AssetImage('assets/images/parser-settings-icon.png'),
                  width: 50 / 3,
                  height: 56 / 3,
                  excludeFromSemantics: true,
                ),
                onTap: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) => const ParserSettingsScreen(),
                  ),
                ),
              ),
              const SizedBox(height: 24),
              _DiagnosticsCard(
                enabled: _diagnostics ?? false,
                onTap: _diagnostics == null || _diagnosticsBusy
                    ? null
                    : _toggleDiagnostics,
                onRetry: _diagnosticsReadFailed ? _readDiagnostics : null,
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class _DiagnosticsCard extends StatelessWidget {
  const _DiagnosticsCard({
    required this.enabled,
    required this.onTap,
    required this.onRetry,
  });

  final bool enabled;
  final VoidCallback? onTap;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => GraninCard(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 149),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            label: 'Диагностика автоучёта',
            toggled: enabled,
            enabled: onTap != null,
            onTap: onTap,
            excludeSemantics: true,
            child: InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(14),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 56),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Диагностика автоучёта',
                        style: body(16, weight: FontWeight.w700),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      width: 48,
                      height: 28,
                      padding: const EdgeInsets.all(3),
                      alignment: enabled
                          ? Alignment.centerRight
                          : Alignment.centerLeft,
                      decoration: BoxDecoration(
                        color: enabled
                            ? GraninColors.forest
                            : GraninColors.filter,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: enabled
                              ? GraninColors.forest
                              : const Color(0xFF818F81),
                        ),
                      ),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: enabled
                              ? GraninColors.lime
                              : GraninColors.secondary,
                        ),
                        child: const SizedBox.square(dimension: 20),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '${enabled ? 'Журнал' : 'При включении журнал'} сохраняет '
            'расшифровку, амбицию, минуты и дату автоучёта. '
            'Доступ только через ADB. Выключение очищает журнал.',
            style: body(
              14,
              color: GraninColors.secondary,
            ).copyWith(height: 22 / 14),
          ),
          if (onRetry != null)
            TextButton(
              onPressed: onRetry,
              child: const Text('Не удалось прочитать настройку. Повторить'),
            ),
        ],
      ),
    ),
  );
}

class _BackupScreen extends StatefulWidget {
  const _BackupScreen({required this.store, required this.onRestored});

  final GraninStore store;
  final Future<void> Function() onRestored;

  @override
  State<_BackupScreen> createState() => _BackupScreenState();
}

enum _RestoreResult { cancelled, retry, restored }

class _BackupScreenState extends State<_BackupScreen> {
  static const _files = BackupFiles();
  bool _busy = false;

  Future<void> _run(Future<void> Function() operation) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await operation();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    while (mounted) {
      final String? name;
      try {
        final file = await _files.createTemporaryFile();
        try {
          await widget.store.exportBackupFile(file);
          if (!mounted) return;
          name = await _files.save(file);
        } finally {
          await _removeTemporaryFile(file);
        }
      } catch (error) {
        final retry = await _error(
          title: 'Копию сохранить не удалось',
          message: _outOfSpace(error)
              ? 'Недостаточно места для сохранения копии.'
              : 'Не удалось записать файл. Попробуйте выбрать другое место.',
          retryLabel: 'Выбрать место',
        );
        if (retry) continue;
        return;
      }
      if (!mounted || name == null) return;
      await _dialog(
        title: 'Копия сохранена',
        message:
            'Используйте этот файл для восстановления после переустановки '
            'или на другом телефоне.',
        icon: PhosphorIconsRegular.check,
        fileName: name,
        actionLabel: 'Готово',
      );
      return;
    }
  }

  Future<void> _restore() async {
    while (mounted) {
      final BackupSource? selected;
      try {
        selected = await _files.open();
      } on PlatformException catch (error) {
        final reason = switch (error.code) {
          'no_space' => 'Недостаточно места для чтения копии.',
          'picker_failed' => 'Не удалось открыть системный выбор файла.',
          _ => 'Не удалось открыть выбранный файл.',
        };
        if (await _fileError(reason)) continue;
        return;
      } on MissingPluginException {
        if (await _fileError('Не удалось открыть системный выбор файла.')) {
          continue;
        }
        return;
      }

      if (selected == null) return;
      final _RestoreResult result;
      try {
        if (!mounted) return;
        result = await _restoreSelected(selected);
      } finally {
        await selected.close();
      }
      if (result == _RestoreResult.retry) continue;
      if (result == _RestoreResult.restored && mounted) {
        await _showRestoreSuccess(selected.displayName);
      }
      return;
    }
  }

  Future<_RestoreResult> _restoreSelected(BackupSource source) async {
    try {
      return await widget.store.withPreparedBackup(
        source.read(),
        (restore) => _confirmRestore(source.displayName, restore),
      );
    } on UnsupportedBackupVersion {
      final retry = await _error(
        title: 'Версия копии не поддерживается',
        message:
            'Выберите файл, который поддерживает эта версия Granin. '
            'Текущие данные сохранены.',
        retryLabel: 'Выбрать файл',
      );
      return _restoreRetry(retry);
    } on FormatException catch (error) {
      return _restoreRetry(await _fileError(error.message));
    } catch (error) {
      final reason = _outOfSpace(error)
          ? 'Недостаточно места для проверки копии.'
          : 'Не удалось проверить выбранную копию.';
      return _restoreRetry(await _fileError(reason));
    }
  }

  Future<_RestoreResult> _confirmRestore(
    String name,
    Future<void> Function() restore,
  ) async {
    final confirmed = await _dialog(
      title: 'Заменить текущие данные?',
      message:
          'Все данные учёта на этом устройстве будут полностью заменены '
          'данными из файла. Незавершённые отчёты будут удалены.',
      icon: PhosphorIconsRegular.warning,
      fileName: name,
      dismissLabel: 'Отмена',
      actionLabel: 'Заменить данные',
      destructive: true,
    );
    if (!mounted || !confirmed) return _RestoreResult.cancelled;

    try {
      await restore();
    } on LegacyInboxOnDevice {
      await _dialog(
        title: 'На устройстве есть сохранённые записи для разбора',
        message: 'Замена недоступна. Текущие данные сохранены.',
        icon: PhosphorIconsRegular.warningCircle,
        actionLabel: 'Закрыть',
        error: true,
      );
      return _RestoreResult.cancelled;
    } catch (error) {
      final retry = await _error(
        title: 'Данные восстановить не удалось',
        message: _outOfSpace(error)
            ? 'Недостаточно места для замены. Текущие данные сохранены.'
            : 'При замене произошла ошибка. Текущие данные сохранены.',
        retryLabel: 'Выбрать файл',
      );
      return _restoreRetry(retry);
    }
    return _RestoreResult.restored;
  }

  _RestoreResult _restoreRetry(bool retry) =>
      retry ? _RestoreResult.retry : _RestoreResult.cancelled;

  Future<void> _showRestoreSuccess(String name) async {
    await widget.onRestored();
    final toProjects = await _dialog(
      title: 'Данные восстановлены',
      message: 'Амбиции и история времени загружены из копии.',
      icon: PhosphorIconsRegular.check,
      fileName: name,
      actionLabel: 'К амбициям',
    );
    if (mounted && toProjects) {
      Navigator.of(context).popUntil((route) => route.isFirst);
    }
  }

  bool _outOfSpace(Object error) => switch (error) {
    PlatformException(code: 'no_space') => true,
    FileSystemException(osError: OSError(errorCode: 28)) => true,
    _ => false,
  };

  Future<void> _removeTemporaryFile(File file) async {
    try {
      await file.delete();
    } on FileSystemException {
      // The cache file no longer affects the completed operation.
    }
  }

  Future<bool> _fileError(String reason) => _error(
    title: 'Файл не удалось прочитать',
    message: '$reason Текущие данные сохранены.',
    retryLabel: 'Выбрать файл',
  );

  Future<bool> _error({
    required String title,
    required String message,
    required String retryLabel,
  }) => _dialog(
    title: title,
    message: message,
    icon: PhosphorIconsRegular.warningCircle,
    actionLabel: retryLabel,
    dismissLabel: 'Закрыть',
    error: true,
  );

  Future<bool> _dialog({
    required String title,
    required String message,
    required IconData icon,
    required String actionLabel,
    String? dismissLabel,
    String? fileName,
    bool error = false,
    bool destructive = false,
  }) async {
    if (!mounted) return false;
    final result = await showDialog<bool>(
      context: context,
      barrierColor: const Color(0x7A202D24),
      builder: (context) => _SettingsDialog(
        title: title,
        message: message,
        icon: icon,
        actionLabel: actionLabel,
        dismissLabel: dismissLabel,
        fileName: fileName,
        error: error || destructive,
        destructive: destructive,
      ),
    );
    return result == true;
  }

  @override
  Widget build(BuildContext context) => GraninPage(
    canPop: !_busy,
    child: Column(
      children: [
        const ScreenHeader('Резервные копии', titleMaxLines: null),
        Expanded(
          child: ListView(
            padding: graninGutter.add(
              const EdgeInsets.only(top: 11, bottom: 20),
            ),
            children: [
              Text(
                'Сохраните амбиции, архив и историю времени в файл JSON.',
                style: body(
                  14,
                  color: GraninColors.secondary,
                ).copyWith(height: 1.5, letterSpacing: 0),
              ),
              const SizedBox(height: 23),
              _SettingsAction(
                title: 'Сохранить копию',
                subtitle: 'Выбрать место для файла JSON',
                icon: const Icon(PhosphorIconsRegular.downloadSimple),
                primary: true,
                onTap: _busy ? null : () => _run(_save),
              ),
              const SizedBox(height: 12),
              _SettingsAction(
                title: 'Восстановить из файла',
                subtitle: 'Выбрать ранее сохранённую копию',
                icon: const Icon(PhosphorIconsRegular.uploadSimple),
                onTap: _busy ? null : () => _run(_restore),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class _SettingsAction extends StatelessWidget {
  const _SettingsAction({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.onTap,
    this.primary = false,
  });

  final String title;
  final String subtitle;
  final Widget icon;
  final VoidCallback? onTap;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final accent = primary ? GraninColors.lime : GraninColors.forest;
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: '$title. $subtitle',
      onTap: onTap,
      excludeSemantics: true,
      child: GraninCard(
        color: primary ? GraninColors.forest : GraninColors.card,
        onTap: onTap,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 94),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Row(
              children: [
                _ActionIcon(
                  icon,
                  background: primary ? GraninColors.lime : GraninColors.filter,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: body(
                          16,
                          weight: FontWeight.w700,
                          color: primary ? accent : GraninColors.text,
                        ).copyWith(letterSpacing: 0),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        subtitle,
                        style: body(
                          13,
                          color: primary
                              ? GraninColors.onForestAction
                              : GraninColors.secondary,
                        ).copyWith(letterSpacing: 0),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                Icon(PhosphorIconsRegular.caretRight, size: 16, color: accent),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ActionIcon extends StatelessWidget {
  const _ActionIcon(
    this.icon, {
    this.background = GraninColors.filter,
    this.color = GraninColors.forest,
  });

  final Widget icon;
  final Color background;
  final Color color;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: background,
      borderRadius: BorderRadius.circular(14),
    ),
    child: SizedBox.square(
      dimension: 44,
      child: Center(
        child: IconTheme(
          data: IconThemeData(size: 20, color: color),
          child: icon,
        ),
      ),
    ),
  );
}

class _SettingsDialog extends StatelessWidget {
  const _SettingsDialog({
    required this.title,
    required this.message,
    required this.icon,
    required this.actionLabel,
    required this.dismissLabel,
    required this.fileName,
    required this.error,
    required this.destructive,
  });

  final String title;
  final String message;
  final IconData icon;
  final String actionLabel;
  final String? dismissLabel;
  final String? fileName;
  final bool error;
  final bool destructive;

  @override
  Widget build(BuildContext context) => Dialog(
    insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
    backgroundColor: GraninColors.card,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 450),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: _ActionIcon(
                Icon(icon),
                background: error
                    ? GraninColors.dangerContainer
                    : GraninColors.filter,
                color: error ? GraninColors.danger : GraninColors.forest,
              ),
            ),
            const SizedBox(height: 9),
            Semantics(
              namesRoute: true,
              label: '$title $message',
              excludeSemantics: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: heading(22)
                        .copyWith(height: 30 / 22, letterSpacing: 0),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    message,
                    style: body(
                      14,
                      color: GraninColors.secondary,
                    ).copyWith(height: 1.5, letterSpacing: 0),
                  ),
                ],
              ),
            ),
            if (fileName case final name?) ...[
              const SizedBox(height: 12),
              Semantics(
                label: name,
                excludeSemantics: true,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: GraninColors.filter,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 48),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            PhosphorIconsRegular.fileText,
                            size: 18,
                            color: GraninColors.forest,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: body(
                                14,
                                weight: FontWeight.w600,
                                color: GraninColors.forest,
                              ).copyWith(letterSpacing: 0),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
            SizedBox(height: fileName == null ? 20 : 16),
            _actions(context),
          ],
        ),
      ),
    ),
  );

  Widget _actions(BuildContext context) {
    void close(bool accepted) {
      if (ModalRoute.of(context)?.isCurrent == true) {
        Navigator.of(context).pop(accepted);
      }
    }

    final action = GraninButton(
      actionLabel,
      compact: true,
      isDestructive: destructive,
      onPressed: () => close(true),
    );
    final dismiss = dismissLabel;
    if (dismiss == null) return action;
    final cancel = GraninButton(
      dismiss,
      compact: true,
      secondary: true,
      onPressed: () => close(false),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth <
            MediaQuery.textScalerOf(context).scale(14) * 19) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [cancel, const SizedBox(height: 8), action],
          );
        }
        return Row(
          children: [
            Expanded(flex: 35, child: cancel),
            const SizedBox(width: 12),
            Expanded(flex: 65, child: action),
          ],
        );
      },
    );
  }
}
