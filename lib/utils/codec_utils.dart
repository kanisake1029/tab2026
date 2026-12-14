import 'dart:convert';
import 'dart:io' show gzip;

/// 可逆圧縮ユーティリティ（全ペナントデータを一切欠損させずに圧縮・復元する）
class LosslessCodec {
  static const String _gzPrefix = 'gz:';

  /// 文字列を UTF-8 + Gzip + Base64 で可逆圧縮する。
  /// すでに圧縮済み、短い文字列、または圧縮後の方が大きくなる場合は元の文字列をそのまま返す。
  static String encodeText(String raw, {int minBytes = 512}) {
    if (raw.length < minBytes || raw.startsWith(_gzPrefix)) return raw;
    final compressed = gzip.encode(utf8.encode(raw));
    final encoded = '$_gzPrefix${base64Encode(compressed)}';
    return encoded.length < raw.length ? encoded : raw;
  }

  /// [encodeText] で圧縮された文字列を復元する。非圧縮（既存データ）はそのまま返す。
  static String decodeText(String stored) {
    if (!stored.startsWith(_gzPrefix)) return stored;
    return utf8.decode(gzip.decode(base64Decode(stored.substring(_gzPrefix.length))));
  }

  /// すでに可逆圧縮形式か
  static bool isCompressed(String stored) => stored.startsWith(_gzPrefix);

  /// バイナリを Gzip 圧縮する（バックアップファイル用・Base64オーバーヘッドなし）
  static List<int> encodeBytes(List<int> raw) => gzip.encode(raw);

  /// Gzip 圧縮されたバイナリを復元する（非圧縮ならそのまま返す）
  static List<int> decodeBytes(List<int> data) {
    if (data.length >= 2 && data[0] == 0x1f && data[1] == 0x8b) {
      return gzip.decode(data);
    }
    return data;
  }
}
