import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';
import 'package:engage_push/engage_push.dart';

void main() {
  test('registers, logs in, and handles tap', () async {
    final requests = <http.Request>[];
    final mock = MockClient((req) async {
      requests.add(req);
      if (req.url.path.endsWith('/devices')) {
        return http.Response(jsonEncode({'data': {'uuid': 'dev-fl-1', 'device_secret': 'sec-fl-1'}}), 200);
      }
      return http.Response(jsonEncode({'data': {'accepted': true}}), 200);
    });

    final client = EngagePushClient(httpClient: mock);
    client.initialize('site-fl', baseUrl: 'https://engage.test');

    final uuid = await client.registerDevice(platform: 'android', token: 'fcm-1', notificationsEnabled: true);
    expect(uuid, 'dev-fl-1');

    await client.login('ann@example.org', signature: const EngageIdentitySignature(ts: 1700000000, sig: 'abc'));
    expect(requests.last.headers['X-Engage-Device-Secret'], 'sec-fl-1');
    expect(requests.last.headers['X-Engage-Kit'], 'flutter/1.0.0');

    String? target;
    client.onNotificationOpened((p) => target = p.targetUrl);
    await client.handleNotificationOpened({'recipient_uuid': 'r1', 'url': 'https://engage.test/l/fl', 'target_url': 'https://shop.test'});
    expect(target, 'https://shop.test');
    expect(requests.last.url.toString(), 'https://engage.test/l/fl');
  });
}
