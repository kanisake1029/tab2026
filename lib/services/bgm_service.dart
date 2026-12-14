import 'dart:async';
import 'dart:math';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum BgmMode { off, single, shuffle }

class BgmTrack {
  final String id;
  final String title;
  final String assetPath; // audioplayers の AssetSource 用（`assets/` を除いたパス）

  const BgmTrack({required this.id, required this.title, required this.assetPath});
}

/// アプリ全体の BGM 再生・設定管理
///  - `assets/bgm/` 配下の音声ファイル（.mp4/.m4a/.mp3/.wav/.ogg）を自動検出し、ファイル名ベースで一覧化
///  - OFF / 1曲リピート / シャッフル再生、音量調整、バックグラウンド一時停止に対応
class BgmService extends ChangeNotifier with WidgetsBindingObserver {
  BgmService._();
  static final BgmService instance = BgmService._();

  static const _kModeKey = 'bgm_mode';
  static const _kTrackKey = 'bgm_track';
  static const _kVolumeKey = 'bgm_volume';

  static const _audioExts = ['.mp4', '.m4a', '.mp3', '.wav', '.ogg'];
  static const _smallWords = {'of', 'the', 'a', 'an', 'in', 'on', 'at', 'to', 'for', 'and', 'or', 'by'};

  static const List<BgmTrack> _fallbackTracks = [
    BgmTrack(id: 'the_master_override', title: 'The Master Override', assetPath: 'bgm/the_master_override.mp4'),
    BgmTrack(id: 'threshold_of_victory', title: 'Threshold of Victory', assetPath: 'bgm/threshold_of_victory.mp4'),
    BgmTrack(id: 'track_01', title: 'Track 01', assetPath: 'bgm/track_01.mp3'),
    BgmTrack(id: 'track_02', title: 'Track 02', assetPath: 'bgm/track_02.mp3'),
    BgmTrack(id: 'track_03', title: 'Track 03', assetPath: 'bgm/track_03.mp3'),
    BgmTrack(id: 'track_04', title: 'Track 04', assetPath: 'bgm/track_04.mp3'),
    BgmTrack(id: 'track_05', title: 'Track 05', assetPath: 'bgm/track_05.mp3'),
    BgmTrack(id: 'track_06', title: 'Track 06', assetPath: 'bgm/track_06.mp3'),
  ];

  final Random _rng = Random();
  AudioPlayer? _player;
  StreamSubscription<void>? _completeSub;
  bool _initialized = false;
  bool _pausedByLifecycle = false;

  List<BgmTrack> _tracks = List<BgmTrack>.from(_fallbackTracks);
  BgmMode _mode = BgmMode.shuffle;
  String _selectedTrackId = _fallbackTracks.first.id;
  String? _currentTrackId;
  double _volume = 0.5;

  List<BgmTrack> get tracks => List.unmodifiable(_tracks);
  BgmMode get mode => _mode;
  String get selectedTrackId => _selectedTrackId;
  String? get currentTrackId => _currentTrackId;
  double get volume => _volume;

  BgmTrack? trackById(String? id) {
    if (id == null) return null;
    for (final t in _tracks) {
      if (t.id == id) return t;
    }
    return null;
  }

  /// ファイル名（拡張子なし）を読みやすいタイトルへ整形（例：`threshold_of_victory` -> `Threshold of Victory`）
  static String formatTitle(String stem) {
    final parts = stem.split(RegExp(r'[_\-\s]+')).where((s) => s.isNotEmpty).toList();
    if (parts.isEmpty) return stem;
    return [
      for (var i = 0; i < parts.length; i++)
        (i > 0 && _smallWords.contains(parts[i].toLowerCase()))
            ? parts[i].toLowerCase()
            : '${parts[i][0].toUpperCase()}${parts[i].substring(1).toLowerCase()}',
    ].join(' ');
  }

  /// 初期化：アセット一覧と保存済み設定を読み込み、必要なら再生開始
  Future<void> init({bool enableAudio = true}) async {
    if (_initialized) return;
    _initialized = true;

    await _loadTracksFromManifest();

    try {
      final prefs = await SharedPreferences.getInstance();
      final m = prefs.getString(_kModeKey);
      _mode = switch (m) {
        'off' => BgmMode.off,
        'single' => BgmMode.single,
        'shuffle' => BgmMode.shuffle,
        _ => BgmMode.shuffle,
      };
      final savedTrack = prefs.getString(_kTrackKey);
      if (savedTrack != null && _tracks.any((t) => t.id == savedTrack)) {
        _selectedTrackId = savedTrack;
      } else if (_tracks.isNotEmpty) {
        _selectedTrackId = _tracks.first.id;
      }
      _volume = (prefs.getDouble(_kVolumeKey) ?? 0.5).clamp(0.0, 1.0);
    } catch (_) {}

    if (enableAudio) {
      WidgetsBinding.instance.addObserver(this);
      await _initPlayer();
      if (_mode != BgmMode.off) {
        await _applyPlayback();
      }
    }
    notifyListeners();
  }

  Future<void> _loadTracksFromManifest() async {
    try {
      final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
      final paths = manifest
          .listAssets()
          .where((p) => p.startsWith('assets/bgm/') && _audioExts.any((ext) => p.toLowerCase().endsWith(ext)))
          .toList()
        ..sort();
      if (paths.isEmpty) return;
      final loaded = <BgmTrack>[];
      for (final fullPath in paths) {
        final relPath = fullPath.substring('assets/'.length);
        final fileName = fullPath.split('/').last;
        final dot = fileName.lastIndexOf('.');
        final stem = dot > 0 ? fileName.substring(0, dot) : fileName;
        loaded.add(BgmTrack(id: stem, title: formatTitle(stem), assetPath: relPath));
      }
      if (loaded.isNotEmpty) _tracks = loaded;
    } catch (_) {
      // テスト環境等で AssetManifest が読めない場合はフォールバックを使用
    }
  }

  Future<void> _initPlayer() async {
    try {
      final p = AudioPlayer(playerId: 'npb_pennant_bgm');
      await p.setVolume(_volume);
      _completeSub = p.onPlayerComplete.listen((_) {
        if (_mode == BgmMode.shuffle && !_pausedByLifecycle) {
          unawaited(playNextShuffle());
        }
      });
      _player = p;
    } catch (e) {
      debugPrint('BGM init skipped: $e');
      _player = null;
    }
  }

  Future<void> setMode(BgmMode mode) async {
    if (_mode == mode) return;
    _mode = mode;
    if (mode == BgmMode.off) _pausedByLifecycle = false;
    await _savePrefs();
    await _applyPlayback();
    notifyListeners();
  }

  Future<void> selectTrack(String trackId) async {
    if (!_tracks.any((t) => t.id == trackId)) return;
    _selectedTrackId = trackId;
    _pausedByLifecycle = false;
    if (_mode != BgmMode.single) {
      _mode = BgmMode.single;
    }
    await _savePrefs();
    await _applyPlayback(forceRestart: true);
    notifyListeners();
  }

  Future<void> setVolume(double v) async {
    final next = v.clamp(0.0, 1.0);
    _volume = next;
    try {
      await _player?.setVolume(next);
    } catch (_) {}
    await _savePrefs();
    notifyListeners();
  }

  Future<void> playNextShuffle() async {
    if (_tracks.isEmpty) return;
    final candidates = _tracks.length > 1
        ? _tracks.where((t) => t.id != _currentTrackId).toList()
        : _tracks;
    final next = candidates[_rng.nextInt(candidates.length)];
    await _playTrack(next, loop: false);
    notifyListeners();
  }

  Future<void> _applyPlayback({bool forceRestart = false}) async {
    if (_tracks.isEmpty || _mode == BgmMode.off) {
      _currentTrackId = null;
      try {
        await _player?.stop();
      } catch (_) {}
      return;
    }
    if (_mode == BgmMode.single) {
      final target = trackById(_selectedTrackId) ?? _tracks.first;
      if (!forceRestart && _currentTrackId == target.id) {
        try {
          await _player?.setReleaseMode(ReleaseMode.loop);
        } catch (_) {}
        return;
      }
      await _playTrack(target, loop: true);
      return;
    }
    // BgmMode.shuffle
    final next = _tracks[_rng.nextInt(_tracks.length)];
    await _playTrack(next, loop: false);
  }

  Future<void> _playTrack(BgmTrack track, {required bool loop}) async {
    _currentTrackId = track.id;
    final p = _player;
    if (p == null) return;
    try {
      await p.stop();
      await p.setReleaseMode(loop ? ReleaseMode.loop : ReleaseMode.release);
      await p.setVolume(_volume);
      await p.play(AssetSource(track.assetPath));
    } catch (e) {
      debugPrint('BGM play failed (${track.assetPath}): $e');
    }
  }

  Future<void> _savePrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kModeKey, _mode.name);
      await prefs.setString(_kTrackKey, _selectedTrackId);
      await prefs.setDouble(_kVolumeKey, _volume);
    } catch (_) {}
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final p = _player;
    if (p == null || _mode == BgmMode.off) return;
    if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive || state == AppLifecycleState.hidden) {
      _pausedByLifecycle = true;
      unawaited(p.pause().catchError((_) {}));
    } else if (state == AppLifecycleState.resumed && _pausedByLifecycle) {
      _pausedByLifecycle = false;
      unawaited(p.resume().catchError((_) {}));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_completeSub?.cancel());
    unawaited(_player?.dispose());
    super.dispose();
  }
}
