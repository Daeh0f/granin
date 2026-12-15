import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../backup_files.dart';
import '../data/granin_store.dart';
import 'granin_theme.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({
    required this.store,
    required this.onRestored,
    super.key,
  });

  final GraninStore store;
  final Future<void> Function() onRestored;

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
                icon: PhosphorIconsRegular.copy,
                onTap: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) =>
                        _BackupScreen(store: store, onRestored: onRestored),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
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
      final ({File file, String displayName})? selected;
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
        result = await _restoreSelected(selected.file, selected.displayName);
      } finally {
        await _removeTemporaryFile(selected.file);
      }
      if (result == _RestoreResult.retry) continue;
      if (result == _RestoreResult.restored && mounted) {
        await _showRestoreSuccess(selected.displayName);
      }
      return;
    }
  }

  Future<_RestoreResult> _restoreSelected(File file, String name) async {
    try {
      await widget.store.validateBackupFile(file);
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

    final confirmed = await _dialog(
      title: 'Заменить текущие данные?',
      message:
          'Все данные учёта на этом устройстве будут полностью заменены '
          'данными из файла.',
      icon: PhosphorIconsRegular.warning,
      fileName: name,
      dismissLabel: 'Отмена',
      actionLabel: 'Заменить данные',
      destructive: true,
    );
    if (!mounted || !confirmed) return _RestoreResult.cancelled;

    try {
      await widget.store.restoreBackupFile(file);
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
      message:
          'Проекты, история времени и записи для разбора загружены из копии.',
      icon: PhosphorIconsRegular.check,
      fileName: name,
      actionLabel: 'К проектам',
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
      builder: (context) => _BackupDialog(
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
                'Сохраните проекты, архив, историю времени '
                'и записи для разбора в файл JSON.',
                style: body(
                  14,
                  color: GraninColors.secondary,
                ).copyWith(height: 1.5, letterSpacing: 0),
              ),
              const SizedBox(height: 23),
              _SettingsAction(
                title: 'Сохранить копию',
                subtitle: 'Выбрать место для файла JSON',
                icon: PhosphorIconsRegular.downloadSimple,
                primary: true,
                onTap: _busy ? null : () => _run(_save),
              ),
              const SizedBox(height: 12),
              _SettingsAction(
                title: 'Восстановить из файла',
                subtitle: 'Выбрать ранее сохранённую копию',
                icon: PhosphorIconsRegular.uploadSimple,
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
  final IconData icon;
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
                const SizedBox(width: 10),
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

  final IconData icon;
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
      child: Icon(icon, size: 20, color: color),
    ),
  );
}

class _BackupDialog extends StatelessWidget {
  const _BackupDialog({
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
                icon,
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
