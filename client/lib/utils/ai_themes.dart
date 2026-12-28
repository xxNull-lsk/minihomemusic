import '../models/models.dart';

const List<({int value, String label})> kThemeWeekdayOptions =
    <({int value, String label})>[
      (value: 1, label: '周一'),
      (value: 2, label: '周二'),
      (value: 3, label: '周三'),
      (value: 4, label: '周四'),
      (value: 5, label: '周五'),
      (value: 6, label: '周六'),
      (value: 7, label: '周日'),
    ];

String themeTopFolder(String raw) {
  final cleaned = raw
      .replaceAll('\\', '/')
      .replaceAll(RegExp(r'^/+|/+$'), '')
      .trim();
  if (cleaned.isEmpty) return '';
  final first = cleaned.split('/').where((part) => part.trim().isNotEmpty);
  if (first.isEmpty) return '';
  return first.first.trim().toLowerCase();
}

String themeDirectoryRaw(AIRecommendTheme theme) {
  final raw = theme.directory.trim().isNotEmpty ? theme.directory : theme.name;
  return raw.trim();
}

List<AIRecommendTheme> themesForPlaylist(
  Playlist playlist,
  List<AIRecommendTheme> themes,
) {
  if (themes.isEmpty || playlist.kind != 'folder') {
    return const <AIRecommendTheme>[];
  }
  final target = playlist.name.trim().toLowerCase();
  if (target.isEmpty) return const <AIRecommendTheme>[];
  return themes
      .where((theme) => themeTopFolder(themeDirectoryRaw(theme)) == target)
      .toList(growable: false);
}

bool isAIThemeFolderName(String name, List<AIRecommendTheme> themes) {
  if (themes.isEmpty) return false;
  final target = name.trim().toLowerCase();
  if (target.isEmpty) return false;
  return themes.any(
    (theme) => themeTopFolder(themeDirectoryRaw(theme)) == target,
  );
}

({bool ai, bool scheduled}) playlistThemeBadges(
  Playlist playlist,
  List<AIRecommendTheme> themes,
) {
  final matched = themesForPlaylist(playlist, themes);
  return (
    ai: matched.isNotEmpty,
    scheduled: matched.any((theme) => theme.scheduleEnabled),
  );
}

String formatThemeSchedule(AIRecommendTheme theme) {
  final times = theme.scheduleTime.trim().isEmpty
      ? '08:00'
      : theme.scheduleTime.trim();
  switch (theme.scheduleMode.trim().toLowerCase()) {
    case 'weekdays':
      final selected = kThemeWeekdayOptions
          .where((day) => theme.scheduleWeekdays.contains(day.value))
          .toList(growable: false);
      if (selected.isEmpty) return '未选择星期 · $times';
      final labels = selected
          .map((day) => day.label.replaceFirst('周', ''))
          .join('、');
      return '每周$labels $times';
    case 'interval':
      final days = theme.scheduleIntervalDays > 0
          ? theme.scheduleIntervalDays
          : 2;
      final start = theme.scheduleStartDate.trim().isEmpty
          ? ''
          : '，从 ${theme.scheduleStartDate.trim()} 起';
      return '每 $days 天$start $times';
    case 'daily':
    default:
      return '每天 $times';
  }
}

String localDateInputValue([DateTime? now]) {
  final date = now ?? DateTime.now();
  String pad(int value) => value.toString().padLeft(2, '0');
  return '${date.year}-${pad(date.month)}-${pad(date.day)}';
}

bool isSingleThemeTopFolder(String raw) {
  final cleaned = raw
      .replaceAll('\\', '/')
      .replaceAll(RegExp(r'^/+|/+$'), '')
      .trim();
  return cleaned.isNotEmpty &&
      !cleaned.contains('/') &&
      cleaned != '.' &&
      cleaned != '..';
}

LocalFolderInfo? themeDeleteFolderInfo(
  AIRecommendTheme theme,
  List<LocalFolderInfo> folders,
) {
  final top = themeTopFolder(themeDirectoryRaw(theme));
  if (top.isEmpty) return null;
  for (final folder in folders) {
    if (folder.name.trim().toLowerCase() == top) return folder;
  }
  return null;
}

bool themeDeleteFolderEligible(
  AIRecommendTheme theme,
  List<AIRecommendTheme> allThemes,
) {
  final raw = themeDirectoryRaw(theme).replaceAll('\\', '/');
  final cleaned = raw.replaceAll(RegExp(r'^/+|/+$'), '').trim();
  if (!isSingleThemeTopFolder(cleaned)) return false;
  final target = cleaned.toLowerCase();
  for (final other in allThemes) {
    if (other.id == theme.id) continue;
    if (themeTopFolder(themeDirectoryRaw(other)) == target) return false;
  }
  return true;
}

AIRecommendTheme defaultNewTheme(List<AIRecommendTheme> existing) {
  final index = existing.length + 1;
  final name = '主题$index';
  final stamp = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
  return AIRecommendTheme(
    id: 'theme-$stamp',
    name: name,
    directory: name,
    scheduleTime: '08:00',
    scheduleMode: 'daily',
    scheduleWeekdays: const <int>[1, 3, 5],
    scheduleIntervalDays: 2,
    scheduleStartDate: localDateInputValue(),
    voiceCommand: '刷新本地$name',
    count: 8,
    scheduleEnabled: true,
  );
}

/// Validates one or more comma separated 24-hour HH:MM times.
bool validateThemeClockTimes(String raw) {
  final parts = raw
      .trim()
      .split(RegExp(r'[,，;；\s]+'))
      .where((part) => part.isNotEmpty)
      .toList(growable: false);
  if (parts.isEmpty) return false;
  for (final part in parts) {
    final match = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(part);
    if (match == null) return false;
    final hour = int.tryParse(match.group(1) ?? '');
    final minute = int.tryParse(match.group(2) ?? '');
    if (hour == null || minute == null) return false;
    if (hour < 0 || hour > 23 || minute < 0 || minute > 59) return false;
  }
  return true;
}

bool validThemeDate(String value) {
  final trimmed = value.trim();
  final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(trimmed);
  if (match == null) return false;
  final year = int.tryParse(match.group(1) ?? '');
  final month = int.tryParse(match.group(2) ?? '');
  final day = int.tryParse(match.group(3) ?? '');
  if (year == null || month == null || day == null) return false;
  final parsed = DateTime(year, month, day);
  return parsed.year == year && parsed.month == month && parsed.day == day;
}
