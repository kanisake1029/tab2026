import 'package:flutter_test/flutter_test.dart';
import 'package:npb_pennant_app/services/bgm_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('BgmService formats titles, switches modes, shuffles without back-to-back repeat, and persists', () async {
    SharedPreferences.setMockInitialValues({});
    expect(BgmService.formatTitle('threshold_of_victory'), 'Threshold of Victory');
    expect(BgmService.formatTitle('the_master_override'), 'The Master Override');

    final bgm = BgmService.instance;
    await bgm.init(enableAudio: false);
    expect(bgm.tracks.length, greaterThanOrEqualTo(2));
    expect(bgm.mode, BgmMode.shuffle);

    await bgm.selectTrack('threshold_of_victory');
    expect(bgm.mode, BgmMode.single);
    expect(bgm.selectedTrackId, 'threshold_of_victory');
    expect(bgm.currentTrackId, 'threshold_of_victory');

    await bgm.setMode(BgmMode.shuffle);
    expect(bgm.mode, BgmMode.shuffle);
    final first = bgm.currentTrackId;
    await bgm.playNextShuffle();
    expect(bgm.currentTrackId, isNot(equals(first)));

    await bgm.setVolume(0.75);
    expect(bgm.volume, 0.75);

    await bgm.setMode(BgmMode.off);
    expect(bgm.mode, BgmMode.off);
    expect(bgm.currentTrackId, isNull);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('bgm_mode'), 'off');
    expect(prefs.getString('bgm_track'), 'threshold_of_victory');
    expect(prefs.getDouble('bgm_volume'), 0.75);
  });
}
