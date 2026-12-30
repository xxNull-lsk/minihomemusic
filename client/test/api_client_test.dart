import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:minihomemusic_client/models/models.dart';
import 'package:minihomemusic_client/services/api_client.dart';

Map<String, dynamic> _emptyPlayerJson() => <String, dynamic>{
  'target': 'browser',
  'playing': false,
  'track': null,
  'queue': <dynamic>[],
  'index': 0,
  'mode': 'sequence',
  'volume': 70,
  'position': 0,
  'duration': 0,
  'play_token': 0,
  'updated_at': '',
};

void main() {
  group('ApiClient.normalizeBaseUrl', () {
    test('adds scheme and strips trailing slashes', () {
      expect(
        ApiClient.normalizeBaseUrl('192.168.1.10:8090/'),
        'http://192.168.1.10:8090',
      );
      expect(
        ApiClient.normalizeBaseUrl(' https://music.example.com/ '),
        'https://music.example.com',
      );
      expect(
        ApiClient.normalizeBaseUrl('http://localhost:8090'),
        'http://localhost:8090',
      );
    });

    test('rejects empty, unsupported and query URLs', () {
      expect(() => ApiClient.normalizeBaseUrl(' '), throwsFormatException);
      expect(
        () => ApiClient.normalizeBaseUrl('ftp://example.com'),
        throwsFormatException,
      );
      expect(
        () => ApiClient.normalizeBaseUrl('http://example.com?x=1'),
        throwsFormatException,
      );
    });
  });

  group('ApiClient auth and requests', () {
    test(
      'login captures cookie and csrf, later requests attach both',
      () async {
        final requests = <http.Request>[];
        final sessionChanges = <List<String>>[];
        var unauthorizedCount = 0;
        final client = ApiClient(
          baseUrl: 'http://music.test:8090',
          onSessionChanged: (cookie, csrf) =>
              sessionChanges.add(<String>[cookie, csrf]),
          onUnauthorized: () => unauthorizedCount += 1,
          client: MockClient((request) async {
            requests.add(request);
            if (request.url.path == '/api/auth/login') {
              return http.Response(
                jsonEncode(<String, dynamic>{
                  'configured': true,
                  'authenticated': true,
                  'username': 'admin',
                  'lan': true,
                  'csrf_token': 'csrf-abc',
                }),
                200,
                headers: <String, String>{
                  'content-type': 'application/json',
                  'set-cookie':
                      'mhm_session=sess-123; Path=/; HttpOnly; SameSite=Lax',
                },
              );
            }
            if (request.url.path == '/api/player/pause') {
              return http.Response(
                jsonEncode(_emptyPlayerJson()),
                200,
                headers: <String, String>{'content-type': 'application/json'},
              );
            }
            if (request.url.path == '/api/library/tracks') {
              return http.Response(
                jsonEncode(<String, dynamic>{
                  'playlist': 'all',
                  'total': 0,
                  'tracks': <dynamic>[],
                }),
                200,
                headers: <String, String>{'content-type': 'application/json'},
              );
            }
            return http.Response(
              '{}',
              404,
              headers: <String, String>{'content-type': 'application/json'},
            );
          }),
        );

        final status = await client.login('admin', 'password123');
        expect(status.authenticated, isTrue);
        expect(client.cookie, 'sess-123');
        expect(client.csrfToken, 'csrf-abc');
        expect(sessionChanges.last, <String>['sess-123', 'csrf-abc']);
        expect(jsonDecode(requests.first.body), <String, dynamic>{
          'username': 'admin',
          'password': 'password123',
        });

        await client.pause();
        final pauseRequest = requests.last;
        expect(pauseRequest.headers['cookie'], 'mhm_session=sess-123');
        expect(pauseRequest.headers['x-csrf-token'], 'csrf-abc');
        expect(pauseRequest.url.queryParameters['omit_queue'], '1');

        final tracks = await client.libraryTracks('all');
        expect(tracks.tracks, isEmpty);
        final getRequest = requests.last;
        expect(getRequest.headers['cookie'], 'mhm_session=sess-123');
        expect(getRequest.headers.containsKey('x-csrf-token'), isFalse);
        expect(unauthorizedCount, 0);
      },
    );

    test('setup sends credentials and stores the new session', () async {
      late http.Request captured;
      final client = ApiClient(
        baseUrl: 'http://music.test:8090',
        client: MockClient((request) async {
          captured = request;
          return http.Response(
            jsonEncode(<String, dynamic>{
              'configured': true,
              'authenticated': true,
              'username': 'owner',
              'lan': true,
              'csrf_token': 'csrf-new',
            }),
            200,
            headers: <String, String>{
              'content-type': 'application/json',
              'set-cookie': 'mhm_session=sess-new; Path=/; HttpOnly',
            },
          );
        }),
      );
      final status = await client.setup('owner', 'password123');
      expect(status.configured, isTrue);
      expect(captured.url.path, '/api/auth/setup');
      expect(jsonDecode(captured.body), <String, dynamic>{
        'username': 'owner',
        'password': 'password123',
      });
      expect(client.cookie, 'sess-new');
      expect(client.csrfToken, 'csrf-new');
    });

    test('401 clears the session and calls onUnauthorized', () async {
      var unauthorized = 0;
      final client = ApiClient(
        baseUrl: 'http://music.test:8090',
        onUnauthorized: () => unauthorized += 1,
        client: MockClient((request) async {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'error': '请先登录',
              'code': 'unauthorized',
            }),
            401,
            headers: <String, String>{'content-type': 'application/json'},
          );
        }),
      );
      client.setSession(cookie: 'old-cookie', csrf: 'old-csrf');
      await expectLater(
        client.bootstrap(),
        throwsA(
          isA<ApiError>()
              .having((error) => error.status, 'status', 401)
              .having((error) => error.code, 'code', 'unauthorized'),
        ),
      );
      expect(client.cookie, isEmpty);
      expect(client.csrfToken, isEmpty);
      expect(unauthorized, 1);
    });

    test('parses server error messages, codes and retry-after', () async {
      final client = ApiClient(
        baseUrl: 'http://music.test:8090',
        client: MockClient((request) async {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'error': '登录失败次数过多',
              'code': 'rate_limited',
            }),
            429,
            headers: <String, String>{
              'content-type': 'application/json',
              'retry-after': '120',
            },
          );
        }),
      );
      await expectLater(
        client.login('admin', 'bad'),
        throwsA(
          isA<ApiError>()
              .having((error) => error.message, 'message', '登录失败次数过多')
              .having((error) => error.code, 'code', 'rate_limited')
              .having(
                (error) => error.retryAfter,
                'retryAfter',
                const Duration(seconds: 120),
              ),
        ),
      );
    });

    test('play sends complete tracks including plugin_item', () async {
      late Map<String, dynamic> payload;
      late Uri playUri;
      final client = ApiClient(
        baseUrl: 'http://music.test:8090',
        client: MockClient((request) async {
          payload = asJsonMap(jsonDecode(request.body));
          playUri = request.url;
          return http.Response(
            jsonEncode(_emptyPlayerJson()),
            200,
            headers: <String, String>{'content-type': 'application/json'},
          );
        }),
      );
      client.setSession(cookie: 'sess', csrf: 'csrf');
      final track = Track.fromJson(<String, dynamic>{
        'id': 'plugin:demo:1',
        'type': 'online',
        'source': 'plugin:demo',
        'plugin_id': 'demo',
        'title': '插件歌曲',
        'stream_url': '/api/stream/plugin?plugin=demo&id=1',
        'plugin_item': <String, dynamic>{
          'id': '1',
          'media': <String, dynamic>{'url': 'x'},
        },
      });
      await client.play(
        track: track,
        queue: <Track>[track],
        index: 0,
        target: OutputTarget.local,
      );
      expect(payload['target'], 'browser');
      final sentTrack = asJsonMap(asJsonList(payload['queue']).first);
      expect(sentTrack['plugin_item'], track.raw['plugin_item']);
      expect(sentTrack['stream_url'], track.streamUrl);
      expect(playUri.queryParameters['omit_queue'], '1');
    });
  });

  group('ApiClient SSE', () {
    test(
      'parses named events split across chunks and ignores keepalives',
      () async {
        late http.BaseRequest captured;
        final sseClient = MockClient.streaming((request, bodyStream) async {
          captured = request;
          final bytes = utf8.encode(
            'event: player\ndata: {"playing":true}\n\n'
            ': keepalive\n\n'
            'event: library\ndata: {"status":{"scanning":false}}\n\n',
          );
          final stream = Stream<List<int>>.fromIterable(<List<int>>[
            bytes.sublist(0, 17),
            bytes.sublist(17, 45),
            bytes.sublist(45),
          ]);
          return http.StreamedResponse(
            stream,
            200,
            headers: <String, String>{'content-type': 'text/event-stream'},
          );
        });
        final client = ApiClient(
          baseUrl: 'http://music.test:8090',
          client: MockClient((_) async => http.Response('{}', 200)),
          sseClientFactory: () => sseClient,
        );
        client.setSession(cookie: 'sess-sse');
        final events = await client.connectEvents().toList();
        expect(captured.headers['cookie'], 'mhm_session=sess-sse');
        expect(captured.url.queryParameters['compact'], '1');
        expect(events.map((event) => event.event).toList(), <String>[
          'player',
          'library',
        ]);
        expect(decodeJsonMap(events.first.data)['playing'], isTrue);
        expect(decodeJsonMap(events.last.data)['status']['scanning'], isFalse);
      },
    );

    test('SSE 401 surfaces an ApiError', () async {
      final client = ApiClient(
        baseUrl: 'http://music.test:8090',
        sseClientFactory: () =>
            MockClient.streaming((request, bodyStream) async {
              return http.StreamedResponse(
                Stream<List<int>>.value(
                  utf8.encode('{"error":"未登录","code":"unauthorized"}'),
                ),
                401,
                headers: <String, String>{'content-type': 'application/json'},
              );
            }),
      );
      await expectLater(
        client.connectEvents().toList(),
        throwsA(isA<ApiError>().having((error) => error.status, 'status', 401)),
      );
    });
  });

  group('ApiClient admin endpoints', () {
    test(
      'account update rotates cookie and CSRF for subsequent requests',
      () async {
        final requests = <http.Request>[];
        final client = ApiClient(
          baseUrl: 'http://music.test:8090',
          client: MockClient((request) async {
            requests.add(request);
            if (request.url.path == '/api/auth/account') {
              return http.Response(
                jsonEncode(<String, dynamic>{
                  'configured': true,
                  'authenticated': true,
                  'username': 'owner',
                  'lan': true,
                  'csrf_token': 'csrf-new',
                }),
                200,
                headers: <String, String>{
                  'content-type': 'application/json',
                  'set-cookie': 'mhm_session=cookie-new; Path=/; HttpOnly',
                },
              );
            }
            return http.Response(
              jsonEncode(_emptyPlayerJson()),
              200,
              headers: <String, String>{'content-type': 'application/json'},
            );
          }),
        );
        client.setSession(cookie: 'cookie-old', csrf: 'csrf-old');
        final status = await client.updateAccount(
          currentPassword: 'old-password',
          username: 'owner',
          newPassword: 'new-password-123',
        );
        expect(status.username, 'owner');
        expect(client.cookie, 'cookie-new');
        expect(client.csrfToken, 'csrf-new');

        final updateRequest = requests.first;
        expect(updateRequest.headers['cookie'], 'mhm_session=cookie-old');
        expect(updateRequest.headers['x-csrf-token'], 'csrf-old');
        expect(jsonDecode(updateRequest.body), <String, dynamic>{
          'current_password': 'old-password',
          'username': 'owner',
          'new_password': 'new-password-123',
        });

        await client.pause();
        final nextRequest = requests.last;
        expect(nextRequest.headers['cookie'], 'mhm_session=cookie-new');
        expect(nextRequest.headers['x-csrf-token'], 'csrf-new');
      },
    );

    test(
      'multipart track upload attaches cookie, CSRF and target playlist',
      () async {
        late http.Request captured;
        final client = ApiClient(
          baseUrl: 'http://music.test:8090',
          client: MockClient((request) async {
            captured = request;
            return http.Response(
              jsonEncode(<String, dynamic>{
                'track': <String, dynamic>{
                  'id': 'local:upload-1',
                  'type': 'local',
                  'title': '上传歌曲',
                  'artist': '',
                  'duration': 0,
                  'stream_url': '/api/stream/local?id=local%3Aupload-1',
                  'playlist_id': 'folder:test',
                  'playlist_name': '测试歌单',
                  'filename': '上传歌曲.wav',
                },
                'playlists': <dynamic>[
                  <String, dynamic>{
                    'id': 'folder:test',
                    'name': '测试歌单',
                    'kind': 'folder',
                    'count': 1,
                  },
                ],
              }),
              200,
              headers: <String, String>{'content-type': 'application/json'},
            );
          }),
        );
        client.setSession(cookie: 'sess-track', csrf: 'csrf-track');
        final result = await client.uploadLibraryTrack(
          filename: '上传歌曲.wav',
          bytes: utf8.encode('RIFF-test-audio'),
          targetPlaylistId: 'folder:test',
        );
        expect(result.track.id, 'local:upload-1');
        expect(result.track.playlistName, '测试歌单');
        expect(result.playlists.single.id, 'folder:test');
        expect(captured.method, 'POST');
        expect(captured.url.path, '/api/library/tracks/upload');
        expect(captured.headers['cookie'], 'mhm_session=sess-track');
        expect(captured.headers['x-csrf-token'], 'csrf-track');
        expect(
          captured.headers['content-type'],
          contains('multipart/form-data'),
        );
        expect(captured.body, contains('name="target_playlist_id"'));
        expect(captured.body, contains('folder:test'));
        expect(captured.body, contains('filename="上传歌曲.wav"'));
      },
    );

    test(
      'multipart plugin upload attaches cookie, CSRF and parses JSON',
      () async {
        late http.Request captured;
        final client = ApiClient(
          baseUrl: 'http://music.test:8090',
          client: MockClient((request) async {
            captured = request;
            return http.Response(
              jsonEncode(<String, dynamic>{
                'plugin': <String, dynamic>{
                  'id': 'mf-up-1',
                  'name': 'local',
                  'enabled': true,
                  'url': '',
                  'upload_name': 'local.js',
                  'methods': <String>['search'],
                },
              }),
              200,
              headers: <String, String>{'content-type': 'application/json'},
            );
          }),
        );
        client.setSession(cookie: 'sess-upload', csrf: 'csrf-upload');
        final plugin = await client.uploadPlugin(
          filename: 'local.js',
          bytes: utf8.encode('module.exports = {};'),
        );
        expect(plugin.id, 'mf-up-1');
        expect(plugin.uploadName, 'local.js');
        expect(captured.method, 'POST');
        expect(captured.url.path, '/api/plugins/upload');
        expect(captured.headers['cookie'], 'mhm_session=sess-upload');
        expect(captured.headers['x-csrf-token'], 'csrf-upload');
        expect(
          captured.headers['content-type'],
          contains('multipart/form-data'),
        );
        expect(captured.body, contains('filename="local.js"'));
      },
    );

    test(
      'fetchRawLogContent follows signed link with the session cookie',
      () async {
        final requests = <http.Request>[];
        final client = ApiClient(
          baseUrl: 'http://music.test:8090',
          client: MockClient((request) async {
            requests.add(request);
            if (request.url.path == '/api/logs/raw-link') {
              return http.Response(
                jsonEncode(<String, dynamic>{
                  'action': 'view',
                  'url': '/api/logs?token=signed-token',
                  'expires_at': '2026-12-28T10:15:00+08:00',
                  'ttl_seconds': 900,
                }),
                200,
                headers: <String, String>{'content-type': 'application/json'},
              );
            }
            if (request.url.path == '/api/logs') {
              return http.Response(
                'line-1\nline-2\n',
                200,
                headers: <String, String>{
                  'content-type': 'text/plain; charset=utf-8',
                },
              );
            }
            return http.Response('{}', 404);
          }),
        );
        client.setSession(cookie: 'sess-raw', csrf: 'csrf-raw');
        final content = await client.fetchRawLogContent(action: 'view');
        expect(content.link.url, '/api/logs?token=signed-token');
        expect(content.text, 'line-1\nline-2\n');
        expect(requests.first.method, 'POST');
        expect(requests.first.headers['x-csrf-token'], 'csrf-raw');
        expect(requests.last.url.queryParameters['token'], 'signed-token');
        expect(requests.last.headers['cookie'], 'mhm_session=sess-raw');
      },
    );
  });
}
