import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:minihomemusic_client/models/admin_models.dart';
import 'package:minihomemusic_client/utils/voice_config.dart';

void main() {
  const devices = <VoicePluginDevice>[
    VoicePluginDevice(entityId: 'light.living_room', name: '客厅灯'),
    VoicePluginDevice(entityId: 'climate.bedroom', name: '主卧空调'),
  ];

  group('voice device aliases', () {
    test('parses entity-to-alias and alias-to-entity maps', () {
      expect(
        parseVoiceDeviceAliases(
          jsonEncode(<String, String>{'light.living_room': '大灯'}),
          devices,
        ),
        <String, String>{'light.living_room': '大灯'},
      );
      expect(
        parseVoiceDeviceAliases(
          jsonEncode(<String, dynamic>{
            '客厅灯': 'light.living_room',
            '空调': <String>['climate.bedroom'],
          }),
          devices,
        ),
        <String, String>{'light.living_room': '客厅灯', 'climate.bedroom': '空调'},
      );
      expect(parseVoiceDeviceAliases('{bad json', devices), isEmpty);
      expect(
        parseVoiceDeviceAliases(
          jsonEncode(<String, String>{'unknown.entity': '忽略'}),
          devices,
        ),
        isEmpty,
      );
    });
  });

  group('voice device groups', () {
    test('parses map and list forms, dedupes, serializes canonical map', () {
      final fromMap = parseVoiceDeviceGroups(
        jsonEncode(<String, dynamic>{
          '客厅灯组': <String>[
            'light.living_room',
            ' light.living_room ',
            'climate.bedroom',
          ],
          '空组': <String>[],
        }),
      );
      expect(fromMap, hasLength(1));
      expect(fromMap.first.name, '客厅灯组');
      expect(fromMap.first.entityIds, <String>[
        'light.living_room',
        'climate.bedroom',
      ]);

      final fromList = parseVoiceDeviceGroups(
        jsonEncode(<dynamic>[
          <String, dynamic>{
            'name': '卧室',
            'members': 'climate.bedroom,light.living_room',
          },
        ]),
      );
      expect(fromList.single.name, '卧室');
      expect(fromList.single.entityIds, <String>[
        'climate.bedroom',
        'light.living_room',
      ]);

      expect(
        jsonDecode(
          serializeVoiceDeviceGroups(<VoiceDeviceGroupDraft>[
            VoiceDeviceGroupDraft(
              name: ' 客厅灯组 ',
              entityIds: const <String>['light.living_room'],
            ),
            VoiceDeviceGroupDraft(
              name: '',
              entityIds: const <String>['climate.bedroom'],
            ),
          ]),
        ),
        <String, dynamic>{
          '客厅灯组': <String>['light.living_room'],
        },
      );
      expect(parseVoiceDeviceGroups('not-json'), isEmpty);
    });
  });

  group('voice scenes', () {
    test('parses, normalizes and serializes scenes', () {
      final scenes = parseVoiceScenes(
        jsonEncode(<String, dynamic>{
          '观影模式': <String>['关闭客厅灯', '打开电视'],
          '空场景': <String>[],
        }),
      );
      expect(scenes, hasLength(1));
      expect(scenes.single.name, '观影模式');
      expect(scenes.single.steps, <String>['关闭客厅灯', '打开电视']);

      final serialized = serializeVoiceScenes(<VoiceSceneDraft>[
        VoiceSceneDraft(
          name: '回家模式',
          steps: const <String>['打开客厅灯', '打开客厅灯', '打开空调'],
        ),
      ]);
      expect(jsonDecode(serialized), <String, dynamic>{
        '回家模式': <String>['打开客厅灯', '打开空调'],
      });
      expect(normalizeVoiceSceneSteps('a,b，c'), <String>['a', 'b', 'c']);
    });
  });

  group('access control', () {
    test('parses modes and device lists', () {
      expect(parseVoiceDeviceAccessMode(' whitelist '), 'whitelist');
      expect(parseVoiceDeviceAccessMode('allowlist'), 'whitelist');
      expect(parseVoiceDeviceAccessMode('blacklist'), 'blacklist');
      expect(parseVoiceDeviceAccessMode(''), 'all');
      expect(parseVoiceDeviceAccessMode('other'), 'all');

      expect(
        parseVoiceDeviceAccessList('["light.living_room","climate.bedroom"]'),
        <String>['light.living_room', 'climate.bedroom'],
      );
      expect(
        parseVoiceDeviceAccessList('light.living_room，climate.bedroom'),
        <String>['light.living_room', 'climate.bedroom'],
      );
      expect(parseVoiceDeviceAccessList(''), isEmpty);
    });
  });

  group('clock and time ranges', () {
    test('normalizes HH:MM and validates ranges', () {
      expect(normalizeClockTimeInput('9:05'), '09:05');
      expect(normalizeClockTimeInput('23:59'), '23:59');
      expect(normalizeClockTimeInput('24:00'), isNull);
      expect(normalizeClockTimeInput('12:60'), isNull);
      expect(normalizeClockTimeInput('abc'), isNull);
      expect(isValidClockTime('08:30'), isTrue);
      expect(isValidTimeRange('08:00', '22:00'), isTrue);
      expect(isValidTimeRange('08:00', '8:00'), isFalse);
      expect(isOvernightClockRange('22:00', '06:00'), isTrue);
      expect(isOvernightClockRange('08:00', '22:00'), isFalse);
      expect(formatClockTime(7, 3), '07:03');
    });
  });

  group('shared scenes', () {
    test('normalizes aliases and validates conflicts', () {
      expect(normalizeVoiceSharedSceneAliases('看电影，影院模式、看电影  '), <String>[
        '看电影',
        '影院模式',
      ]);
      const scenes = <VoicePluginSharedScene>[
        VoicePluginSharedScene(name: '观影模式', aliases: <String>['看电影']),
      ];
      final ok = collectVoiceSharedSceneAliases(
        '回家模式',
        <String>['回家'],
        '',
        scenes,
      );
      expect(ok.error, isNull);
      expect(ok.aliases, <String>['回家']);

      expect(
        collectVoiceSharedSceneAliases(
          '回家模式',
          <String>['看电影'],
          '',
          scenes,
        ).error,
        contains('重复'),
      );
      expect(
        collectVoiceSharedSceneAliases(
          '回家模式',
          <String>['回家模式'],
          '',
          scenes,
        ).error,
        contains('不能与情景模式名称相同'),
      );
      expect(
        collectVoiceSharedSceneAliases(
          '回家模式',
          <String>['a', 'a'],
          '',
          scenes,
        ).error,
        contains('别名重复'),
      );
      expect(
        collectVoiceSharedSceneAliases(
          '回家模式',
          List<String>.generate(20, (index) => '别名$index'),
          '别名20',
          scenes,
        ).error,
        contains('最多添加 20 个别名'),
      );
    });

    test('normalizes steps with time_range conditions', () {
      final steps = normalizeVoiceSharedSceneSteps(<dynamic>[
        <String, dynamic>{'command': '打开客厅灯'},
        <String, dynamic>{
          'command': '关闭窗帘',
          'condition': <String, dynamic>{
            'type': 'time_range',
            'start': '18:00',
            'end': '23:00',
          },
        },
        <String, dynamic>{
          'command': '忽略无效条件',
          'condition': <String, dynamic>{
            'type': 'other',
            'start': '1',
            'end': '2',
          },
        },
        <String, dynamic>{'command': '打开客厅灯'},
      ]);
      expect(steps, hasLength(3));
      expect(steps[1].command, '关闭窗帘');
      expect(steps[1].condition?.start, '18:00');
      expect(steps[2].condition, isNull);
    });

    test(
      'collects draft steps, appending pending input and catching errors',
      () {
        final valid = collectVoiceSharedSceneDraftSteps(
          const <VoicePluginSharedSceneStep>[
            VoicePluginSharedSceneStep(
              command: '打开客厅灯',
              condition: VoicePluginSharedSceneCondition(
                type: 'time_range',
                start: '8:00',
                end: '22:00',
              ),
            ),
          ],
          ' 打开空调 ',
          false,
        );
        expect(valid.error, isNull);
        expect(valid.steps, hasLength(2));
        expect(valid.steps!.first.condition?.start, '08:00');
        expect(valid.steps!.last.command, '打开空调');

        final empty = collectVoiceSharedSceneDraftSteps(
          const <VoicePluginSharedSceneStep>[
            VoicePluginSharedSceneStep(command: ' '),
          ],
          '',
          false,
        );
        expect(empty.error, contains('不能为空'));

        final badTime = collectVoiceSharedSceneDraftSteps(
          const <VoicePluginSharedSceneStep>[
            VoicePluginSharedSceneStep(
              command: '打开客厅灯',
              condition: VoicePluginSharedSceneCondition(
                type: 'time_range',
                start: '25:00',
                end: '22:00',
              ),
            ),
          ],
          '',
          false,
        );
        expect(badTime.error, contains('有效的前置条件时间段'));

        final sameTime = collectVoiceSharedSceneDraftSteps(
          const <VoicePluginSharedSceneStep>[
            VoicePluginSharedSceneStep(
              command: '打开客厅灯',
              condition: VoicePluginSharedSceneCondition(
                type: 'time_range',
                start: '08:00',
                end: '08:00',
              ),
            ),
          ],
          '',
          true,
        );
        expect(sameTime.error, contains('开始和结束时间不能相同'));
      },
    );

    test('helpers identify access-control plugins and vendors', () {
      const ha = VoicePluginInfo(
        id: 'builtin-home-assistant',
        name: 'Home Assistant',
      );
      const nex = VoicePluginInfo(id: 'builtin-nexhome', name: 'NEXHOME');
      const custom = VoicePluginInfo(id: 'vp-1', name: '自定义');
      expect(voicePluginHasAccessControl(ha), isTrue);
      expect(voicePluginHasAccessControl(nex), isTrue);
      expect(voicePluginHasAccessControl(custom), isFalse);
      expect(isNexhomeVoicePlugin(nex), isTrue);
      expect(voicePluginVendorName(ha), 'Home Assistant');
      expect(voicePluginVendorName(nex), 'NEXHOME');
      expect(sharedVoiceDeviceKey('p', 'e'), contains('\u0000'));
    });
  });
}
