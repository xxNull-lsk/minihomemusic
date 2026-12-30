import 'package:flutter_test/flutter_test.dart';
import 'package:minihomemusic_client/utils/format.dart';

void main() {
  test('hideMediaFileExtension hides container extensions for display', () {
    expect(
      hideMediaFileExtension('会开花的云-姚晓棠&弦子.mp4'),
      '会开花的云-姚晓棠&弦子',
    );
    expect(
      hideMediaFileExtension('在线搜歌/平凡的一天-毛不易.MP3'),
      '在线搜歌/平凡的一天-毛不易',
    );
    expect(hideMediaFileExtension('song'), 'song');
    expect(hideMediaFileExtension('artist.song'), 'artist.song');
    expect(hideMediaFileExtension(''), '');
  });
}
