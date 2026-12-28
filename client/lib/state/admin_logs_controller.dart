import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/admin_models.dart';
import '../models/models.dart';
import '../services/api_client.dart';
import 'admin_common.dart';
import 'app_controller.dart';

class AdminLogsController extends ChangeNotifier {
  AdminLogsController(this.app);

  final AppController app;

  AuditLogQuery _query = const AuditLogQuery();
  List<AuditLogEntry> _entries = const <AuditLogEntry>[];
  int _total = 0;
  int _returnedLimit = 50;
  bool _loading = false;
  String? _error;
  int _auditSeq = 0;
  Timer? _keywordDebounce;

  List<AuditArchiveInfo> _archives = const <AuditArchiveInfo>[];
  bool _archivesLoading = false;
  String? _archivesError;
  int _archivesSeq = 0;

  String? _selectedArchiveId;
  bool _archiveQueryActive = false;
  AuditLogQuery _archiveQuery = const AuditLogQuery();
  List<AuditLogEntry> _archiveEntries = const <AuditLogEntry>[];
  int _archiveTotal = 0;
  int _archiveReturnedLimit = 50;
  bool _archiveLoading = false;
  String? _archiveError;
  int _archiveSeq = 0;
  Timer? _archiveKeywordDebounce;

  final Set<String> _busy = <String>{};

  AuditLogQuery get query => _query;
  List<AuditLogEntry> get entries => _entries;
  int get total => _total;
  int get limit => _returnedLimit;
  bool get loading => _loading;
  String? get error => _error;
  bool get hasPreviousPage => _query.offset > 0;
  bool get hasNextPage => _query.offset + _entries.length < _total;

  List<AuditArchiveInfo> get archives => _archives;
  bool get archivesLoading => _archivesLoading;
  String? get archivesError => _archivesError;

  String? get selectedArchiveId => _selectedArchiveId;
  bool get archiveQueryActive => _archiveQueryActive;
  AuditLogQuery get archiveQuery => _archiveQuery;
  List<AuditLogEntry> get archiveEntries => _archiveEntries;
  int get archiveTotal => _archiveTotal;
  bool get archiveLoading => _archiveLoading;
  String? get archiveError => _archiveError;
  bool get archiveHasPreviousPage => _archiveQuery.offset > 0;
  bool get archiveHasNextPage =>
      _archiveQuery.offset + _archiveEntries.length < _archiveTotal;

  bool isBusy(String key) => _busy.contains(key);

  ApiClient? get _api => app.api;

  Future<void> init() async {
    await Future.wait<void>(<Future<void>>[loadAudit(), loadArchives()]);
  }

  Future<T> _runBusy<T>(String key, Future<T> Function() action) async {
    _busy.add(key);
    notifyListeners();
    try {
      return await action();
    } finally {
      _busy.remove(key);
      notifyListeners();
    }
  }

  Future<void> loadAudit({bool silent = false}) async {
    final api = _api;
    if (api == null) return;
    final seq = ++_auditSeq;
    if (!silent) {
      _loading = true;
      _error = null;
      notifyListeners();
    }
    try {
      final response = await api.auditLogs(_query);
      if (seq != _auditSeq) return;
      _entries = response.entries;
      _total = response.total;
      _returnedLimit = response.limit > 0 ? response.limit : _query.limit;
      _error = null;
    } catch (e) {
      if (seq != _auditSeq) return;
      if (!silent) _error = adminErrorMessage(e, '加载系统日志失败');
    } finally {
      if (seq == _auditSeq) {
        _loading = false;
        notifyListeners();
      }
    }
  }

  void setType(String type) {
    if (_query.type == type) return;
    _query = _query.copyWith(type: type, offset: 0);
    notifyListeners();
    unawaited(loadAudit());
  }

  void setStatus(String status) {
    if (_query.status == status) return;
    _query = _query.copyWith(status: status, offset: 0);
    notifyListeners();
    unawaited(loadAudit());
  }

  void setDateRange({String? from, String? to}) {
    final nextFrom = from ?? '';
    final nextTo = to ?? '';
    if (_query.from == nextFrom && _query.to == nextTo) return;
    _query = _query.copyWith(from: nextFrom, to: nextTo, offset: 0);
    notifyListeners();
    unawaited(loadAudit());
  }

  void setKeyword(String keyword) {
    if (_query.q == keyword) return;
    _query = _query.copyWith(q: keyword, offset: 0);
    notifyListeners();
    _keywordDebounce?.cancel();
    _keywordDebounce = Timer(const Duration(milliseconds: 300), () {
      unawaited(loadAudit());
    });
  }

  void resetFilters() {
    _keywordDebounce?.cancel();
    _query = AuditLogQuery(limit: _returnedLimit);
    notifyListeners();
    unawaited(loadAudit());
  }

  Future<void> refreshAudit() async {
    await loadAudit();
  }

  void previousPage() {
    if (!hasPreviousPage || _loading) return;
    _query = _query.copyWith(
      offset: (_query.offset - _returnedLimit).clamp(0, 1 << 30),
    );
    notifyListeners();
    unawaited(loadAudit());
  }

  void nextPage() {
    if (!hasNextPage || _loading) return;
    _query = _query.copyWith(offset: _query.offset + _returnedLimit);
    notifyListeners();
    unawaited(loadAudit());
  }

  Future<String> exportAudit(String format) async {
    final api = _api;
    if (api == null) throw ApiError('尚未连接服务器', 0);
    return _runBusy('export:$format', () async {
      final content = await api.exportAuditLogs(_query, format: format);
      return content.startsWith('\uFEFF') ? content.substring(1) : content;
    });
  }

  Future<RawLogContent> fetchRawLog({String action = 'view'}) async {
    final api = _api;
    if (api == null) throw ApiError('尚未连接服务器', 0);
    return _runBusy(
      'raw:$action',
      () => api.fetchRawLogContent(action: action),
    );
  }

  Future<RawLogLinkResponse> createRawLogLink(String action) async {
    final api = _api;
    if (api == null) throw ApiError('尚未连接服务器', 0);
    return _runBusy('rawlink:$action', () => api.rawLogLink(action));
  }

  String absoluteUrlFor(RawLogLinkResponse link) {
    final resolved = _api?.resolveUri(link.url);
    return resolved?.toString() ?? link.url;
  }

  Future<void> loadArchives() async {
    final api = _api;
    if (api == null) return;
    final seq = ++_archivesSeq;
    _archivesLoading = true;
    _archivesError = null;
    notifyListeners();
    try {
      final response = await api.auditArchives();
      if (seq != _archivesSeq) return;
      _archives = response.archives;
      _archivesError = null;
    } catch (e) {
      if (seq != _archivesSeq) return;
      _archivesError = adminErrorMessage(e, '加载归档日志失败');
    } finally {
      if (seq == _archivesSeq) {
        _archivesLoading = false;
        notifyListeners();
      }
    }
  }

  Future<AuditArchiveCreateResponse> createArchive() async {
    final api = _api;
    if (api == null) throw ApiError('尚未连接服务器', 0);
    return _runBusy('createArchive', () async {
      final response = await api.createAuditArchive();
      app.showMessage('已归档 ${response.archived} 条系统日志');
      await loadAudit(silent: true);
      await loadArchives();
      if (_archiveQueryActive) await loadArchiveLogs();
      return response;
    });
  }

  void selectArchive(String? archiveId) {
    if (archiveId == null) {
      _selectedArchiveId = null;
      _archiveQueryActive = false;
      _archiveEntries = const <AuditLogEntry>[];
      _archiveTotal = 0;
      _archiveError = null;
      _archiveLoading = false;
      _archiveSeq += 1;
      notifyListeners();
      return;
    }
    _selectedArchiveId = archiveId;
    _archiveQueryActive = true;
    _archiveQuery = AuditLogQuery(limit: _archiveQuery.limit);
    _archiveEntries = const <AuditLogEntry>[];
    _archiveTotal = 0;
    notifyListeners();
    unawaited(loadArchiveLogs());
  }

  Future<void> loadArchiveLogs({bool silent = false}) async {
    if (!_archiveQueryActive) return;
    final api = _api;
    if (api == null) return;
    final seq = ++_archiveSeq;
    if (!silent) {
      _archiveLoading = true;
      _archiveError = null;
      notifyListeners();
    }
    try {
      final response = await api.auditArchiveLogs(
        archiveId: _selectedArchiveId ?? '',
        query: _archiveQuery,
      );
      if (seq != _archiveSeq) return;
      _archiveEntries = response.entries;
      _archiveTotal = response.total;
      _archiveReturnedLimit = response.limit > 0
          ? response.limit
          : _archiveQuery.limit;
      _archiveError = null;
    } catch (e) {
      if (seq != _archiveSeq) return;
      if (!silent) _archiveError = adminErrorMessage(e, '查询归档日志失败');
    } finally {
      if (seq == _archiveSeq) {
        _archiveLoading = false;
        notifyListeners();
      }
    }
  }

  void setArchiveType(String type) {
    if (_archiveQuery.type == type) return;
    _archiveQuery = _archiveQuery.copyWith(type: type, offset: 0);
    notifyListeners();
    unawaited(loadArchiveLogs());
  }

  void setArchiveStatus(String status) {
    if (_archiveQuery.status == status) return;
    _archiveQuery = _archiveQuery.copyWith(status: status, offset: 0);
    notifyListeners();
    unawaited(loadArchiveLogs());
  }

  void setArchiveDateRange({String? from, String? to}) {
    final nextFrom = from ?? '';
    final nextTo = to ?? '';
    if (_archiveQuery.from == nextFrom && _archiveQuery.to == nextTo) return;
    _archiveQuery = _archiveQuery.copyWith(
      from: nextFrom,
      to: nextTo,
      offset: 0,
    );
    notifyListeners();
    unawaited(loadArchiveLogs());
  }

  void setArchiveKeyword(String keyword) {
    if (_archiveQuery.q == keyword) return;
    _archiveQuery = _archiveQuery.copyWith(q: keyword, offset: 0);
    notifyListeners();
    _archiveKeywordDebounce?.cancel();
    _archiveKeywordDebounce = Timer(const Duration(milliseconds: 300), () {
      unawaited(loadArchiveLogs());
    });
  }

  void resetArchiveFilters() {
    _archiveKeywordDebounce?.cancel();
    _archiveQuery = AuditLogQuery(limit: _archiveReturnedLimit);
    notifyListeners();
    unawaited(loadArchiveLogs());
  }

  void previousArchivePage() {
    if (!archiveHasPreviousPage || _archiveLoading) return;
    _archiveQuery = _archiveQuery.copyWith(
      offset: (_archiveQuery.offset - _archiveReturnedLimit).clamp(0, 1 << 30),
    );
    notifyListeners();
    unawaited(loadArchiveLogs());
  }

  void nextArchivePage() {
    if (!archiveHasNextPage || _archiveLoading) return;
    _archiveQuery = _archiveQuery.copyWith(
      offset: _archiveQuery.offset + _archiveReturnedLimit,
    );
    notifyListeners();
    unawaited(loadArchiveLogs());
  }

  Future<String> downloadArchive(
    String archiveId, {
    String format = 'jsonl',
  }) async {
    final api = _api;
    if (api == null) throw ApiError('尚未连接服务器', 0);
    return _runBusy('archiveDownload:$archiveId:$format', () async {
      final content = await api.downloadAuditArchive(archiveId, format: format);
      return content.startsWith('\uFEFF') ? content.substring(1) : content;
    });
  }

  Future<void> saveArchiveSettings({
    required bool enabled,
    required int intervalDays,
  }) async {
    final api = _api;
    if (api == null) throw ApiError('尚未连接服务器', 0);
    if (intervalDays < 1 || intervalDays > 365) {
      throw const FormatException('归档周期需为 1-365 天');
    }
    await _runBusy('archiveSettings', () async {
      final envelope = await api.updateSettingsPatch(<String, dynamic>{
        'log_archive_enabled': enabled,
        'log_archive_interval_days': intervalDays,
      });
      app.applySettingsUpdate(
        envelope.settings,
        system: envelope.system,
        bound: envelope.bound,
      );
      app.showMessage('日志归档设置已保存');
    });
  }

  @override
  void dispose() {
    _keywordDebounce?.cancel();
    _archiveKeywordDebounce?.cancel();
    super.dispose();
  }
}
