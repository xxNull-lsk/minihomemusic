import 'package:flutter_test/flutter_test.dart';
import 'package:minihomemusic_client/models/models.dart';

void main() {
  group('models', () {
    test('Track preserves plugin fields when round-tripping', () {
      final original = <String, dynamic>{
        'id': 'plugin:demo:item-1',
        'type': 'online',
        'source': 'plugin:demo',
        'plugin_id': 'demo',
        'provider': '演示插件',
        'title': '插件歌曲',
        'artist': '歌手',
        'duration': 123.5,
        'stream_url': '/api/stream/plugin?plugin=demo&id=item-1',
        'plugin_item': <String, dynamic>{
          'id': 'item-1',
          'extra': <String, dynamic>{
            'quality': 'high',
            'nested': <int>[1, 2, 3],
          },
        },
        'future_field': 'keep-me',
      };
      final track = Track.fromJson(original);
      expect(track.id, 'plugin:demo:item-1');
      expect(track.isPlugin, isTrue);
      expect(track.providerLabel, '演示插件');
      expect(track.duration, 123.5);

      final json = track.toJson();
      expect(json['plugin_item'], original['plugin_item']);
      expect(json['future_field'], 'keep-me');
      expect(json['stream_url'], original['stream_url']);
      expect(json['plugin_id'], 'demo');
    });

    test('PlayerState parses server fields and mode cycle', () {
      final track = Track.fromJson(<String, dynamic>{
        'id': 'local:1',
        'type': 'local',
        'title': '测试',
        'duration': 200,
        'stream_url': '/api/stream/local?id=local%3A1',
      });
      final state = PlayerState.fromJson(<String, dynamic>{
        'target': 'browser',
        'playing': true,
        'track': track.toJson(),
        'queue': <dynamic>[track.toJson()],
        'index': 0,
        'mode': 'repeat_all',
        'volume': 140,
        'position': 12.5,
        'duration': 200.0,
        'play_token': 7,
        'updated_at': '2026-12-28T10:00:00+08:00',
      });
      expect(state.target, OutputTarget.local);
      expect(state.playing, isTrue);
      expect(state.mode, PlayMode.repeatAll);
      expect(state.volume, 100);
      expect(state.position, 12.5);
      expect(state.playToken, 7);

      expect(PlayMode.sequence.next, PlayMode.repeatAll);
      expect(PlayMode.repeatAll.next, PlayMode.repeatOne);
      expect(PlayMode.repeatOne.next, PlayMode.shuffle);
      expect(PlayMode.shuffle.next, PlayMode.sequence);
    });

    test('Bootstrap and library payloads are parsed defensively', () {
      final boot = Bootstrap.fromJson(<String, dynamic>{
        'version': '1.2.3',
        'bound': false,
        'access': <String, dynamic>{'lan': false},
        'library': <String, dynamic>{
          'status': <String, dynamic>{'scanning': false, 'tracks': 2},
          'playlists': <dynamic>[
            <String, dynamic>{
              'id': 'all',
              'name': '全部歌曲',
              'kind': 'system',
              'count': 2,
            },
          ],
        },
        'favorites': <dynamic>[],
        'player': <String, dynamic>{'target': 'browser', 'mode': 'shuffle'},
        'devices': <String, dynamic>{
          'devices': <dynamic>[],
          'selected_did': '',
        },
        'settings': <String, dynamic>{'hostname': 'http://192.168.1.2:8090'},
        'system': <String, dynamic>{
          'version': '1.2.3',
          'lan_urls': <String>['http://192.168.1.2:8090'],
        },
        'capabilities': <String, dynamic>{
          'online_sources': <String>['netease'],
        },
      });
      expect(boot.version, '1.2.3');
      expect(boot.lan, isFalse);
      expect(boot.library.playlists.single.name, '全部歌曲');
      expect(boot.player.mode, PlayMode.shuffle);
      expect(boot.system.lanUrls.single, 'http://192.168.1.2:8090');
    });

    test('Compact player state without queue is marked for merging', () {
      final state = PlayerState.fromJson(<String, dynamic>{
        'target': 'browser',
        'playing': false,
        'track': null,
        'index': 0,
        'mode': 'sequence',
        'volume': 70,
        'position': 0,
        'duration': 0,
        'play_token': 3,
        'queue_revision': 2,
        'updated_at': '2026-12-30T10:00:00Z',
      });
      expect(state.queueProvided, isFalse);
      expect(state.queue, isEmpty);
      expect(state.playToken, 3);

      final full = PlayerState.fromJson(<String, dynamic>{
        'target': 'browser',
        'playing': true,
        'track': null,
        'queue': <dynamic>[],
        'index': 0,
        'mode': 'sequence',
        'volume': 70,
        'position': 0,
        'duration': 0,
        'play_token': 4,
        'updated_at': '2026-12-30T10:00:01Z',
      });
      expect(full.queueProvided, isTrue);
    });
  });
}
