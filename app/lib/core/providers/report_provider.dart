import 'package:flutter/foundation.dart';
import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/services/report_service.dart';

enum ReportStatus { idle, sending, sent, failed }

@immutable
class ReportView {
  const ReportView({this.status = ReportStatus.idle, this.error});

  final ReportStatus status;
  final AppError? error;
}

/// Sending a report on a picture, clip, video, script or translation (blueprint F163).
class ReportProvider {
  ReportProvider(this._service);

  final ReportService _service;
  final ValueNotifier<ReportView> view = ValueNotifier<ReportView>(const ReportView());

  /// Returns whether the report was received. A second tap while sending does nothing.
  Future<bool> submit(String kind, String ref) async {
    if (view.value.status == ReportStatus.sending) return false;
    view.value = const ReportView(status: ReportStatus.sending);
    try {
      await _service.submit(kind, ref);
      view.value = const ReportView(status: ReportStatus.sent);
      return true;
    } on AppError catch (e) {
      view.value = ReportView(status: ReportStatus.failed, error: e);
    } on Object catch (e) {
      view.value = ReportView(status: ReportStatus.failed, error: AppError.offline(detail: '$e'));
    }
    return false;
  }

  /// Back to the start, for the next report.
  void reset() => view.value = const ReportView();

  void dispose() => view.dispose();
}
