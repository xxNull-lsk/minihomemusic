import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:minihomemusic_client/services/local_core.dart';
import 'package:path/path.dart' as p;

void main() {
  final libraryPath = Platform.environment['MHM_CORE_LIB'] ?? '';
  final canRun = libraryPath.isNotEmpty && File(libraryPath).existsSync();

  test(
    'embedded Go core starts, serves health and stops',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('mhm-local-core-');
      addTearDown(() => tempDir.delete(recursive: true));
      final service = LocalCoreService(libraryPath: libraryPath);
      final port = await service.start(
        LocalCoreOptions(
          configPath: p.join(tempDir.path, 'conf', 'setting.json'),
          dataDir: tempDir.path,
          version: 'test-version',
          localUsername: 'admin',
          localPassword: 'password12345',
        ),
      );
      expect(port, greaterThan(0));
      final health = await http.get(
        Uri.parse('http://127.0.0.1:$port/api/health'),
      );
      expect(health.statusCode, 200);
      expect(health.body, contains('"status":"ok"'));
      expect(service.logs(), contains('/api/health'));
      await service.stop();
      await expectLater(
        http
            .get(Uri.parse('http://127.0.0.1:$port/api/health'))
            .timeout(const Duration(seconds: 2)),
        throwsA(isA<SocketException>()),
      );
    },
    skip: canRun ? false : 'MHM_CORE_LIB not set to a built libmhmcore library',
  );
}
