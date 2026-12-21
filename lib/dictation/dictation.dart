import 'dart:async';

import '../data/granin_store.dart';
import '../data/models.dart';
import 'auto_tracking_diagnostics.dart';
import 'parser_settings.dart';
import 'text_parser.dart';
import 'voice_capture.dart';

enum DictationFailure implements Exception {
  busy,
  notRecording,
  cancelled,
  emptyTranscript,
}

enum DictationOutcome { success, review, cancelled }

final class Dictation {
  Dictation({
    required this.store,
    required this.capture,
    required this.loadParser,
    DateTime Function()? clock,
    AutoTrackingDiagnostics? diagnostics,
  }) : _clock = clock ?? DateTime.now,
       _diagnostics = diagnostics {
    if (diagnostics != null) store.beforeBackupCommit = diagnostics.clear;
  }

  factory Dictation.android(GraninStore store) => Dictation(
    store: store,
    capture: const AndroidVoiceCapture(),
    diagnostics: const AutoTrackingDiagnostics(),
    loadParser: () async {
      final connection = await const PlatformParserSettings().readForRequest();
      return ChatCompletionsParser(connection);
    },
  );

  final GraninStore store;
  final VoiceCapture capture;
  final Future<TextParser> Function() loadParser;
  final DateTime Function() _clock;
  final AutoTrackingDiagnostics? _diagnostics;
  _CaptureSession? _session;
  _HardwareProcessing? _hardwareProcessing;
  bool _cancelling = false;

  Future<bool> readDiagnosticsEnabled() async =>
      await _diagnostics?.readEnabled() ?? false;

  Future<void> setDiagnosticsEnabled(bool enabled) async =>
      await _diagnostics?.setEnabled(enabled);

  Future<void> start() async {
    if (_session != null || _cancelling) throw DictationFailure.busy;
    final session = _CaptureSession(
      newId(),
      store.generation,
      _diagnostics?.captureConsent(),
    );
    _session = session;
    try {
      await capture.start();
      if (_session != session) throw DictationFailure.cancelled;
      final now = _clock();
      session.timing = (
        startedAt: now.toUtc(),
        localDate: WorkDate.local(now),
        offset: now.timeZoneOffset,
      );
    } finally {
      if (_session == session && session.timing == null) _session = null;
    }
  }

  /// Returns the captured text for callers that present a local preview.
  Future<String> stop() async => (await _stop()).transcript;

  Future<DictationOutcome> stopWithOutcome() async {
    final session = _session;
    if (session == null || session.timing == null || session.stopping) {
      throw DictationFailure.notRecording;
    }
    final hardware = _HardwareProcessing(session);
    _hardwareProcessing = hardware;
    try {
      return (await _stop(hardware: hardware)).outcome;
    } finally {
      if (_hardwareProcessing == hardware) _hardwareProcessing = null;
    }
  }

  Future<void> timeoutHardwareProcessing() async {
    final hardware = _hardwareProcessing;
    if (hardware == null || hardware.timedOut) return;
    hardware.timedOut = true;
    final session = hardware.session;
    if (!hardware.hasTranscript) {
      if (_session == session) await cancel();
      return;
    }
    if (!await hardware.enqueued.future) return;
    final report = store.inboxReport(session.id);
    try {
      final updated =
          report != null &&
          await store.updateInboxResult(
            reportId: session.id,
            requestId: hardware.requestId,
            generation: session.generation,
            reason: 'timeout',
            workDate: report.workDate,
            minutes: report.minutes,
            candidateIds: report.candidateIds,
          );
      final current = store.inboxReport(session.id);
      if (store.generation != session.generation) {
        hardware.timeoutOutcome.complete(DictationOutcome.cancelled);
      } else if (updated &&
          current?.requestId == null &&
          current?.reason == 'timeout') {
        hardware.timeoutOutcome.complete(DictationOutcome.review);
      } else if (!updated &&
          (hardware.committed ||
              (current != null &&
                  current.requestId == null &&
                  current.reason != 'unconfirmed'))) {
        // The original processing reached a terminal result first.
        hardware.timeoutOutcome.complete(null);
      } else {
        hardware.timeoutOutcome.complete(DictationOutcome.cancelled);
      }
    } on StaleStoreOperation {
      hardware.timeoutOutcome.complete(DictationOutcome.cancelled);
    } catch (error, stack) {
      hardware.timeoutOutcome.completeError(error, stack);
    }
  }

  Future<({String transcript, DictationOutcome outcome})> _stop({
    _HardwareProcessing? hardware,
  }) async {
    final session = _session;
    final timing = session?.timing;
    if (session == null || timing == null || session.stopping) {
      throw DictationFailure.notRecording;
    }
    session.stopping = true;
    final String transcript;
    var enqueued = false;
    try {
      transcript = (await capture.stop()).trim();
      if (_session != session) throw DictationFailure.cancelled;
      if (transcript.isEmpty) throw DictationFailure.emptyTranscript;
      hardware?.hasTranscript = true;
      final diagnosticsGeneration = await session.diagnosticsGeneration;
      if (_session != session) throw DictationFailure.cancelled;
      final added = await store.enqueue(
        InboxReport(
          id: session.id,
          startedAt: timing.startedAt,
          localDate: timing.localDate,
          timeZoneOffset: timing.offset,
          transcript: transcript,
          reason: 'unconfirmed',
          diagnosticsGeneration: diagnosticsGeneration,
        ),
        generation: session.generation,
      );
      if (_session != session || !added) throw DictationFailure.cancelled;
      enqueued = true;
    } on StaleStoreOperation {
      throw DictationFailure.cancelled;
    } finally {
      if (_session == session) _session = null;
      hardware?.enqueued.complete(enqueued);
    }
    final processing = _process(
      session.id,
      generation: session.generation,
      hardware: hardware,
    );
    final outcome = hardware == null
        ? await processing
        : await Future.any([
            processing.then((result) async {
              if (!hardware.timedOut) return result;
              return (await hardware.timeoutOutcome.future) ?? result;
            }),
            hardware.timeoutOutcome.future.then(
              (outcome) async => outcome ?? await processing,
            ),
          ]);
    return (transcript: transcript, outcome: outcome);
  }

  Future<void> cancel() async {
    if (_cancelling) return;
    final session = _session;
    if (session == null) return;
    _session = null;
    _cancelling = true;
    try {
      await capture.cancel();
    } finally {
      try {
        await discard(session.id, generation: session.generation);
      } on StaleStoreOperation {
        // A restored store cannot contain a report from this session.
      } finally {
        _cancelling = false;
      }
    }
  }

  Future<void> retry(String reportId, {required int generation}) async {
    await _process(reportId, generation: generation);
  }

  Future<DictationOutcome> _process(
    String reportId, {
    required int generation,
    _HardwareProcessing? hardware,
  }) async {
    if (store.generation != generation) return DictationOutcome.cancelled;
    final report = store.inboxReport(reportId);
    if (report == null) return DictationOutcome.cancelled;
    final requestId = newId();

    bool isCurrent() =>
        hardware?.timedOut != true &&
        store.generation == generation &&
        store.inboxReport(reportId)?.requestId == requestId;

    Future<DictationOutcome> review({
      required String reason,
      WorkDate? workDate,
      int? minutes,
      List<String> candidateIds = const [],
    }) async {
      if (hardware?.timedOut ?? false) return DictationOutcome.cancelled;
      final updated = await store.updateInboxResult(
        reportId: reportId,
        requestId: requestId,
        generation: generation,
        reason: reason,
        workDate: workDate,
        minutes: minutes,
        candidateIds: candidateIds,
      );
      final current = store.inboxReport(reportId);
      return updated &&
              store.generation == generation &&
              current?.reason == reason &&
              current?.requestId == null
          ? DictationOutcome.review
          : DictationOutcome.cancelled;
    }

    try {
      final candidates = await store.activeProjects();
      if (hardware?.timedOut ?? false) return DictationOutcome.cancelled;
      hardware?.requestId = requestId;
      final began = await store.beginInboxRequest(
        reportId,
        requestId,
        candidates.map((project) => project.id).toList(),
        generation: generation,
      );
      if (!began || !isCurrent()) return DictationOutcome.cancelled;

      final sentIds = store.inboxReport(reportId)!.candidateIds.toSet();
      final eligible = candidates
          .where((project) => sentIds.contains(project.id))
          .toList();
      if (eligible.isEmpty) {
        return await review(
          reason: 'no_active_projects',
          workDate: report.workDate,
          minutes: report.minutes,
        );
      }

      final TextDecision decision;
      try {
        final parser = await loadParser();
        if (!isCurrent()) return DictationOutcome.cancelled;
        decision = await parser.parse(report.transcript, eligible);
      } on ParseFailure catch (failure) {
        return await review(
          reason: _failureReason(failure),
          workDate: report.workDate,
          minutes: report.minutes,
          candidateIds: report.candidateIds,
        );
      } catch (_) {
        return await review(
          reason: _failureReason(ParseFailure.endpointUnavailable),
          workDate: report.workDate,
          minutes: report.minutes,
          candidateIds: report.candidateIds,
        );
      }
      if (!isCurrent()) return DictationOutcome.cancelled;

      final chosen = sentIds.contains(decision.projectId)
          ? decision.projectId
          : null;
      final minutes = decision.minutes;
      final positiveMinutes = minutes != null && minutes > 0 ? minutes : null;
      final date = _workDate(decision.date, report.localDate);
      if (decision.matched &&
          chosen != null &&
          date != null &&
          positiveMinutes != null) {
        try {
          final operation = TimeOperation(
            id: reportId,
            projectId: chosen,
            date: date,
            minutes: positiveMinutes,
            source: TimeSource.dictation,
          );
          final diagnosticsGeneration = report.diagnosticsGeneration;
          String? projectName;
          final completed = await store.completeReport(
            operation,
            requestId: requestId,
            generation: generation,
            canCommit: hardware == null ? null : () => !hardware.timedOut,
            onInserted: (name) {
              projectName = name;
              hardware?.committed = true;
            },
          );
          if (completed) {
            if (diagnosticsGeneration != null &&
                projectName != null &&
                store.generation == generation) {
              await _diagnostics?.record(
                generation: diagnosticsGeneration,
                transcript: report.transcript,
                projectName: projectName!,
                operation: operation,
              );
            }
            return store.generation == generation
                ? DictationOutcome.success
                : DictationOutcome.cancelled;
          }
        } on ProjectUnavailable {
          // An ambition may be archived while the request is in flight.
        } on TimeConflict {
          // Keep the report available for review if the day total cannot be written.
        }
      }
      return await review(
        reason: 'needs_review',
        workDate: date,
        minutes: positiveMinutes,
        candidateIds: [?chosen],
      );
    } on StaleStoreOperation {
      return DictationOutcome.cancelled;
    }
  }

  Future<bool> clarify(
    String reportId, {
    required String projectId,
    required WorkDate date,
    required int minutes,
    required int generation,
  }) => store.completeReport(
    TimeOperation(
      id: reportId,
      projectId: projectId,
      date: date,
      minutes: minutes,
      source: TimeSource.review,
    ),
    generation: generation,
  );

  Future<void> discard(String reportId, {required int generation}) =>
      store.discardReport(reportId, generation: generation);

  static String _failureReason(ParseFailure failure) => switch (failure) {
    ParseFailure.settingsMissing => 'settings_missing',
    ParseFailure.endpointUnavailable => 'endpoint_unavailable',
    ParseFailure.timeout => 'timeout',
    ParseFailure.invalidResponse => 'invalid_response',
    ParseFailure.localOnly => 'local_only',
  };

  static WorkDate? _workDate(String? value, WorkDate localDate) {
    if (value == null) return null;
    try {
      final date = switch (value) {
        'today' || 'unspecified' => localDate,
        'yesterday' => localDate.plusDays(-1),
        _ => WorkDate.parse(value),
      };
      return date.isAfter(localDate) ? null : date;
    } on FormatException {
      return null;
    } on ArgumentError {
      return null;
    }
  }
}

final class _CaptureSession {
  _CaptureSession(this.id, this.generation, this.diagnosticsGeneration);

  final String id;
  final int generation;
  final Future<String?>? diagnosticsGeneration;
  ({DateTime startedAt, WorkDate localDate, Duration offset})? timing;
  bool stopping = false;
}

final class _HardwareProcessing {
  _HardwareProcessing(this.session);

  final _CaptureSession session;
  final enqueued = Completer<bool>();
  final timeoutOutcome = Completer<DictationOutcome?>();
  bool hasTranscript = false;
  bool timedOut = false;
  bool committed = false;
  String? requestId;
}
