const _mediaFileExtensions = <String>{
  'mp3',
  'flac',
  'm4a',
  'mp4',
  'm4b',
  'aac',
  'wav',
  'ogg',
  'oga',
  'opus',
  'webm',
};

/// Strips a trailing audio/video container extension for UI display.
String hideMediaFileExtension(String value) {
  final trimmed = value.trim();
  if (trimmed.isEmpty) return trimmed;
  final dot = trimmed.lastIndexOf('.');
  if (dot <= 0 || dot >= trimmed.length - 1) return trimmed;
  final separator = trimmed.lastIndexOf(RegExp(r'[\\/]'));
  if (dot <= separator + 1) return trimmed;
  final extension = trimmed.substring(dot + 1).toLowerCase();
  if (!_mediaFileExtensions.contains(extension)) return trimmed;
  return trimmed.substring(0, dot);
}

String formatTime(double? seconds) {
  if (seconds == null || !seconds.isFinite || seconds < 0) return '0:00';
  final total = seconds.floor();
  final minutes = total ~/ 60;
  final secs = total % 60;
  if (minutes >= 60) {
    final hours = minutes ~/ 60;
    final mins = minutes % 60;
    return '$hours:${mins.toString().padLeft(2, '0')}:${secs.toString().padLeft(2, '0')}';
  }
  return '$minutes:${secs.toString().padLeft(2, '0')}';
}

String formatTotalDuration(double seconds) {
  if (!seconds.isFinite || seconds <= 0) return '0 分钟';
  final minutes = (seconds / 60).round();
  if (minutes < 60) return '${minutes < 1 ? 1 : minutes} 分钟';
  final hours = minutes ~/ 60;
  final rest = minutes % 60;
  return rest > 0 ? '$hours 小时 $rest 分钟' : '$hours 小时';
}

String formatBytes(int bytes) {
  if (bytes <= 0) return '0 B';
  const units = <String>['B', 'KB', 'MB', 'GB', 'TB'];
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit += 1;
  }
  final digits = value >= 100 || unit == 0 ? 0 : (value >= 10 ? 1 : 2);
  return '${value.toStringAsFixed(digits)} ${units[unit]}';
}

String formatDateTime(String? iso) {
  if (iso == null || iso.trim().isEmpty) return '—';
  final date = DateTime.tryParse(iso)?.toLocal();
  if (date == null) return '—';
  final now = DateTime.now();
  final sameDay =
      date.year == now.year && date.month == now.month && date.day == now.day;
  final hour = date.hour.toString().padLeft(2, '0');
  final minute = date.minute.toString().padLeft(2, '0');
  if (sameDay) return '今天 $hour:$minute';
  return '${date.month} 月 ${date.day} 日 $hour:$minute';
}

String formatDurationLabel(double seconds) {
  if (seconds <= 0) return '--:--';
  return formatTime(seconds);
}

String playlistKindLabel(String kind) {
  switch (kind) {
    case 'system':
      return '系统歌单';
    case 'favorites':
      return '收藏歌单';
    case 'folder':
      return '文件夹歌单';
    default:
      return '歌单';
  }
}
