import 'dart:convert';
import 'package:http/http.dart' as http;

class EngageIdentitySignature {
  final int ts;
  final String sig;
  const EngageIdentitySignature({required this.ts, required this.sig});
}

class EngageNotificationPayload {
  final String? recipientUuid;
  final String? url;
  final String? targetUrl;
  final Map<String, String> rawData;

  const EngageNotificationPayload({
    this.recipientUuid,
    this.url,
    this.targetUrl,
    required this.rawData,
  });

  factory EngageNotificationPayload.fromData(Map<String, String> data) =>
      EngageNotificationPayload(
        recipientUuid: data['recipient_uuid'],
        url: data['url'],
        targetUrl: data['target_url'],
        rawData: data,
      );
}

class EngagePushClient {
  String? _siteKey;
  String _baseUrl = 'https://engage.purple.ai';
  String _kitVersion = 'flutter/1.0.0';
  final http.Client _http;
  final Map<String, String> _storage;
  void Function(EngageNotificationPayload)? _onOpened;

  EngagePushClient({http.Client? httpClient, Map<String, String>? storage})
      : _http = httpClient ?? http.Client(),
        _storage = storage ?? <String, String>{};

  void initialize(String siteKey, {String? baseUrl, String? kitVersion}) {
    _siteKey = siteKey;
    if (baseUrl != null) _baseUrl = baseUrl.replaceAll(RegExp(r'/+$'), '');
    if (kitVersion != null) _kitVersion = kitVersion;
  }

  void onNotificationOpened(void Function(EngageNotificationPayload) handler) {
    _onOpened = handler;
  }

  Future<String> registerDevice({
    required String platform,
    required String token,
    required bool notificationsEnabled,
    String timeZone = 'UTC',
    String? apnsEnvironment,
    bool force = false,
  }) async {
    final existing = _storage['device_uuid'];
    if (!force &&
        existing != null &&
        _storage['last_token'] == token &&
        _storage['last_enabled'] == (notificationsEnabled ? '1' : '0')) {
      return existing;
    }

    final body = <String, dynamic>{
      'platform': platform,
      'token': token,
      'notifications_enabled': notificationsEnabled,
      'time_zone': timeZone,
      if (apnsEnvironment != null) 'apns_environment': apnsEnvironment,
    };

    final res = await _send('PUT', 'devices', body: body, secret: _storage['device_secret']);
    final data = res['data'] as Map<String, dynamic>;
    final uuid = data['uuid'] as String;
    _storage['device_uuid'] = uuid;
    if (data['device_secret'] is String) {
      _storage['device_secret'] = data['device_secret'] as String;
    }
    _storage['last_token'] = token;
    _storage['last_enabled'] = notificationsEnabled ? '1' : '0';
    return uuid;
  }

  Future<void> login(String identifier, {EngageIdentitySignature? signature}) async {
    final uuid = _storage['device_uuid'];
    final secret = _storage['device_secret'];
    if (uuid == null || secret == null) throw StateError('Device not registered');
    final body = <String, dynamic>{
      'identifier': identifier,
      if (signature != null) 'ts': signature.ts,
      if (signature != null) 'sig': signature.sig,
    };
    await _send('POST', 'devices/$uuid/login', body: body, secret: secret);
  }

  Future<void> logout() async {
    final uuid = _storage['device_uuid'];
    final secret = _storage['device_secret'];
    if (uuid == null || secret == null) return;
    await _send('POST', 'devices/$uuid/logout', body: const <String, dynamic>{}, secret: secret);
  }

  Future<void> reportEvents(List<Map<String, String>> events) async {
    if (events.isEmpty) return;
    final uuid = _storage['device_uuid'];
    final secret = _storage['device_secret'];
    if (uuid == null || secret == null) return;
    await _send('POST', 'devices/$uuid/events', body: {'events': events.take(50).toList()}, secret: secret);
  }

  Future<void> handleNotificationOpened(Map<String, String> data) async {
    final payload = EngageNotificationPayload.fromData(data);
    if (payload.url != null) {
      try {
        await _http.get(Uri.parse(payload.url!));
      } catch (_) {}
    }
    _onOpened?.call(payload);
  }

  Future<Map<String, dynamic>> _send(
    String method,
    String path, {
    Map<String, dynamic>? body,
    String? secret,
  }) async {
    if (_siteKey == null) throw StateError('EngagePushClient not initialized');
    final uri = Uri.parse('$_baseUrl/api/push-kit/v1/sites/$_siteKey/$path');
    final headers = <String, String>{
      'Accept': 'application/json',
      'Content-Type': 'application/json',
      'X-Engage-Kit': _kitVersion,
      if (secret != null) 'X-Engage-Device-Secret': secret,
    };
    final req = http.Request(method, uri)..headers.addAll(headers);
    if (body != null) req.body = jsonEncode(body);
    final streamed = await _http.send(req);
    final resp = await http.Response.fromStream(streamed);
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw Exception('Engage Push HTTP ${resp.statusCode}');
    }
    return jsonDecode(resp.body) as Map<String, dynamic>;
  }
}
