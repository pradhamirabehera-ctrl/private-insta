/// Unit tests for the Instagram integration models.
///
/// Pure-Dart parsing tests (no network, no Meta credentials): they
/// pin the backend contract shapes in the task brief so a backend
/// change shows up here before it reaches a screen.
import 'package:flutter_test/flutter_test.dart';
import 'package:private_insta/features/instagram/instagram_models.dart';

void main() {
  group('InstagramConnection', () {
    test('parses a disconnected response', () {
      final status = InstagramConnection.fromJson({'connected': false});
      expect(status.connected, isFalse);
      expect(status.username, isNull);
      expect(status.needsReconnect, isFalse);
      expect(status.expiresSoon, isFalse);
    });

    test('parses a connected response', () {
      final status = InstagramConnection.fromJson({
        'connected': true,
        'username': 'mybusiness',
        'ig_user_id': '17841400008460056',
        'account_type': 'Business',
        'last_synced_at': '2026-12-07T13:00:00.000Z',
        'expires_at': '2027-02-05T13:00:00.000Z',
      });
      expect(status.connected, isTrue);
      expect(status.username, 'mybusiness');
      expect(status.igUserId, '17841400008460056');
      expect(status.accountType, 'Business');
      expect(status.lastSyncedAt, isNotNull);
      expect(status.expiresAt, isNotNull);
    });

    test('flags an expired token for reconnect', () {
      final status = InstagramConnection.fromJson({
        'connected': false,
        'error': 'Instagram token expired',
        'token_expired': true,
      });
      expect(status.needsReconnect, isTrue);
    });

    test('expiresSoon is true within 7 days of expiry', () {
      final soon = DateTime.now().add(const Duration(days: 3)).toIso8601String();
      final status = InstagramConnection.fromJson({
        'connected': true,
        'username': 'x',
        'expires_at': soon,
      });
      expect(status.expiresSoon, isTrue);

      final later = DateTime.now().add(const Duration(days: 30)).toIso8601String();
      final ok = InstagramConnection.fromJson({
        'connected': true,
        'username': 'x',
        'expires_at': later,
      });
      expect(ok.expiresSoon, isFalse);
    });
  });

  group('InstagramMedia', () {
    test('prefers thumbnail_url for the grid image', () {
      final video = InstagramMedia.fromJson({
        'id': '18000000000000001',
        'caption': 'Hello',
        'media_type': 'VIDEO',
        'media_url': 'https://example.com/v.mp4',
        'thumbnail_url': 'https://example.com/t.jpg',
        'timestamp': '2026-12-01T10:00:00+0000',
        'permalink': 'https://www.instagram.com/p/abc/',
      });
      expect(video.isVideo, isTrue);
      expect(video.displayUrl, 'https://example.com/t.jpg');

      final photo = InstagramMedia.fromJson({
        'id': '18000000000000002',
        'media_type': 'IMAGE',
        'media_url': 'https://example.com/p.jpg',
      });
      expect(photo.isVideo, isFalse);
      expect(photo.displayUrl, 'https://example.com/p.jpg');
      expect(photo.caption, '');
    });
  });

  group('InstagramEmbed', () {
    test('parses embed html and type', () {
      final embed = InstagramEmbed.fromJson({
        'html': '<blockquote>post</blockquote>',
        'type': 'rich',
      });
      expect(embed.html, contains('blockquote'));
      expect(embed.type, 'rich');
    });
  });
}
