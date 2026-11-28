import 'dart:convert';
import 'dart:io';

class HostedConfig {
  const HostedConfig({required this.id, required this.url});

  final String id;
  final String url;
}

class ConfigHost {
  const ConfigHost({required this.workerUrl, required this.uploadToken});

  final String workerUrl;
  final String uploadToken;

  Uri get _base {
    final uri = Uri.tryParse(workerUrl.trim());
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
      throw const FormatException('Config worker must be an HTTPS URL');
    }
    return uri.replace(path: uri.path.replaceFirst(RegExp(r'/$'), ''));
  }

  Future<HostedConfig> upload(String name, String yaml) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      final request = await client.postUrl(
        _base.replace(path: '${_base.path}/v1/configs'),
      );
      request.headers
        ..contentType = ContentType.json
        ..set(HttpHeaders.authorizationHeader, 'Bearer $uploadToken');
      request.write(jsonEncode({'name': name, 'yaml': yaml}));
      final response = await request.close().timeout(
        const Duration(seconds: 20),
      );
      final body = await response.transform(utf8.decoder).join();
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException(_workerError(body, response.statusCode));
      }
      final json = jsonDecode(body);
      if (json is! Map<String, Object?>) {
        throw const FormatException('Invalid worker response');
      }
      final url = json['url'] as String? ?? '';
      final id = json['id'] as String? ?? '';
      if (id.isEmpty || url.isEmpty) {
        throw const FormatException('Worker did not return a config URL');
      }
      return HostedConfig(id: id, url: url);
    } finally {
      client.close(force: true);
    }
  }

  Future<void> delete(String id) async {
    final client = HttpClient();
    try {
      final request = await client.deleteUrl(
        _base.replace(path: '${_base.path}/v1/configs/$id'),
      );
      request.headers.set(
        HttpHeaders.authorizationHeader,
        'Bearer $uploadToken',
      );
      final response = await request.close();
      await response.drain<void>();
    } finally {
      client.close(force: true);
    }
  }

  static String _workerError(String body, int status) {
    try {
      final json = jsonDecode(body);
      if (json is Map && json['error'] is String) {
        return json['error'] as String;
      }
    } on FormatException {
      // Ignore malformed worker errors and return the status below.
    }
    return 'Config worker returned HTTP $status';
  }
}
