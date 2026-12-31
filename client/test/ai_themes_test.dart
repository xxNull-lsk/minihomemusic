import 'package:flutter_test/flutter_test.dart';
import 'package:minihomemusic_client/models/models.dart';
import 'package:minihomemusic_client/utils/ai_themes.dart';

void main() {
  const playlistAI = Playlist(
    id: 'folder:theme-1',
    name: '热门歌曲',
    kind: 'folder',
    count: 2,
  );
  const theme = AIRecommendTheme(
    id: 'theme-1',
    name: '热门歌曲',
    keywords: '流行',
    directory: '热门歌曲',
    scheduleTime: '08:00, 20:00',
    scheduleMode: 'daily',
    count: 8,
    scheduleEnabled: true,
  );

  test('AIRecommendTheme json round trip and Settings parsing', () {
    final parsed = AIRecommendTheme.fromJson(<String, dynamic>{
      'id': 'theme-x',
      'name': '轻音乐',
      'keywords': '钢琴',
      'directory': '轻音乐/纯音乐',
      'schedule_time': '09:30',
      'schedule_mode': 'weekdays',
      'schedule_weekdays': <int>[1, 3, 5],
      'schedule_interval_days': 3,
      'schedule_start_date': '2026-12-20',
      'voice_command': '刷新本地轻音乐',
      'count': 12,
      'max_songs': 80,
      'schedule_enabled': true,
      'created_at': '2026-12-20T09:00:00+08:00',
      'last_refreshed_at': '2026-12-21T09:00:00+08:00',
    });
    expect(parsed.id, 'theme-x');
    expect(parsed.scheduleWeekdays, <int>[1, 3, 5]);
    expect(parsed.scheduleMode, 'weekdays');
    expect(parsed.scheduleEnabled, isTrue);
    expect(parsed.maxSongs, 80);
    final encoded = parsed.toJson();
    expect(encoded['schedule_weekdays'], <int>[1, 3, 5]);
    expect(encoded['schedule_interval_days'], 3);
    expect(encoded['max_songs'], 80);
    expect(AIRecommendTheme.fromJson(encoded).name, '轻音乐');
    expect(
      AIRecommendTheme.fromJson(<String, dynamic>{
        'id': 'legacy',
        'name': '旧主题',
      }).maxSongs,
      50,
    );

    final settings = Settings.fromJson(<String, dynamic>{
      'ai_select_enabled': true,
      'ai_api_url': 'https://api.example.com/v1',
      'ai_api_key_set': true,
      'ai_model': 'gpt-test',
      'ai_recommend_themes': <dynamic>[encoded],
    });
    expect(settings.aiSelectEnabled, isTrue);
    expect(settings.aiApiUrl, 'https://api.example.com/v1');
    expect(settings.aiApiKeySet, isTrue);
    expect(settings.aiModel, 'gpt-test');
    expect(settings.aiRecommendThemes.single.id, 'theme-x');
  });

  test('theme folder matching and badges', () {
    expect(themeTopFolder(r'\\Hot\\Sub\\'), 'hot');
    expect(themeTopFolder(' 热门/子目录 '), '热门');
    expect(themeTopFolder(''), '');

    expect(
      themesForPlaylist(playlistAI, <AIRecommendTheme>[theme]),
      hasLength(1),
    );
    expect(
      themesForPlaylist(
        const Playlist(id: 'all', name: '热门歌曲', kind: 'system', count: 0),
        <AIRecommendTheme>[theme],
      ),
      isEmpty,
    );
    expect(
      playlistThemeBadges(playlistAI, <AIRecommendTheme>[theme]).ai,
      isTrue,
    );
    expect(
      playlistThemeBadges(playlistAI, <AIRecommendTheme>[theme]).scheduled,
      isTrue,
    );
    expect(isAIThemeFolderName('热门歌曲', <AIRecommendTheme>[theme]), isTrue);
    expect(isAIThemeFolderName('测试歌单', <AIRecommendTheme>[theme]), isFalse);
    const fallback = AIRecommendTheme(id: 't', name: '轻音乐', directory: '');
    expect(themeDirectoryRaw(fallback), '轻音乐');
  });

  test('schedule formatting and validation', () {
    expect(formatThemeSchedule(theme), '每天 08:00, 20:00');
    const weekdays = AIRecommendTheme(
      id: 'w',
      name: 'w',
      scheduleMode: 'weekdays',
      scheduleWeekdays: <int>[1, 3, 5],
      scheduleTime: '07:30',
    );
    expect(formatThemeSchedule(weekdays), '每周一、三、五 07:30');
    const emptyWeek = AIRecommendTheme(
      id: 'w',
      name: 'w',
      scheduleMode: 'weekdays',
      scheduleTime: '07:30',
    );
    expect(formatThemeSchedule(emptyWeek), '未选择星期 · 07:30');
    const interval = AIRecommendTheme(
      id: 'i',
      name: 'i',
      scheduleMode: 'interval',
      scheduleIntervalDays: 3,
      scheduleStartDate: '2026-12-20',
      scheduleTime: '06:15',
    );
    expect(formatThemeSchedule(interval), '每 3 天，从 2026-12-20 起 06:15');

    expect(validateThemeClockTimes('08:00'), isTrue);
    expect(validateThemeClockTimes('08:00, 18:30'), isTrue);
    expect(validateThemeClockTimes('8:05，20:00'), isTrue);
    expect(validateThemeClockTimes('25:00'), isFalse);
    expect(validateThemeClockTimes('8:0'), isFalse);
    expect(validateThemeClockTimes(''), isFalse);
    expect(validThemeDate('2026-02-28'), isTrue);
    expect(validThemeDate('2026-02-30'), isFalse);
    expect(validThemeDate('2026/02/28'), isFalse);
    expect(localDateInputValue(DateTime(2026, 1, 5)), '2026-01-05');
  });

  test('theme delete folder eligibility and info', () {
    const folders = <LocalFolderInfo>[
      LocalFolderInfo(id: 'folder:hot', name: '热门歌曲', trackCount: 3),
      LocalFolderInfo(id: 'folder:other', name: '其他', trackCount: 1),
    ];
    expect(themeDeleteFolderInfo(theme, folders)?.id, 'folder:hot');
    expect(themeDeleteFolderEligible(theme, <AIRecommendTheme>[theme]), isTrue);
    const nested = AIRecommendTheme(
      id: 'nested',
      name: '多级',
      directory: '热门歌曲/子目录',
    );
    expect(
      themeDeleteFolderEligible(nested, <AIRecommendTheme>[nested]),
      isFalse,
    );
    const shared = AIRecommendTheme(
      id: 'shared',
      name: '共享',
      directory: '热门歌曲/其它',
    );
    expect(
      themeDeleteFolderEligible(theme, <AIRecommendTheme>[theme, shared]),
      isFalse,
    );
  });

  test('defaultNewTheme creates a valid editable theme', () {
    final next = defaultNewTheme(<AIRecommendTheme>[theme]);
    expect(next.name, '主题2');
    expect(next.directory, '主题2');
    expect(next.voiceCommand, '刷新本地主题2');
    expect(next.id, startsWith('theme-'));
    expect(next.scheduleEnabled, isTrue);
    expect(next.scheduleMode, 'daily');
    expect(next.count, 8);
    expect(next.maxSongs, 50);
    expect(validateThemeClockTimes(next.scheduleTime), isTrue);
    expect(validThemeDate(next.scheduleStartDate), isTrue);
  });
}
