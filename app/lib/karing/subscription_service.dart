import 'dart:convert';
import 'dart:io';

import 'proxy_uri.dart';

class SubscriptionService {
  static const maxBytes = 2 * 1024 * 1024;

  static Future<List<Uri>> fetchNodeUris(String url) async {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || !['http', 'https'].contains(uri.scheme)) {
      throw const FormatException('Subscription URL must use HTTP or HTTPS');
    }
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      final request = await client.getUrl(uri);
      request.followRedirects = true;
      request.maxRedirects = 5;
      final response = await request.close().timeout(
        const Duration(seconds: 20),
      );
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException(
          'Subscription returned HTTP ${response.statusCode}',
        );
      }
      final bytes = <int>[];
      await for (final chunk in response.timeout(const Duration(seconds: 30))) {
        bytes.addAll(chunk);
        if (bytes.length > maxBytes) {
          throw const FormatException('Subscription is larger than 2 MB');
        }
      }
      return parseSubscription(utf8.decode(bytes));
    } finally {
      client.close(force: true);
    }
  }

  static List<Uri> parseSubscription(String text) {
    final value = text.trim();
    if (value.startsWith('proxies:') || value.startsWith('{')) {
      throw const FormatException(
        'Full Clash or JSON subscriptions are not supported yet; import node links instead',
      );
    }
    try {
      return _uriLines(value);
    } on FormatException {
      final normalized = value.replaceAll('-', '+').replaceAll('_', '/');
      final padded = normalized.padRight((normalized.length + 3) ~/ 4 * 4, '=');
      return _uriLines(utf8.decode(base64.decode(padded)));
    }
  }

  static List<Uri> _uriLines(String text) {
    final uris = <Uri>[];
    for (final line in const LineSplitter().convert(text)) {
      final value = line.trim();
      if (value.isEmpty || value.startsWith('#')) continue;
      ProxyUriParser.parse(value);
      uris.add(Uri.parse(value));
    }
    if (uris.isEmpty) {
      throw const FormatException('No supported node links found');
    }
    return uris;
  }
}
