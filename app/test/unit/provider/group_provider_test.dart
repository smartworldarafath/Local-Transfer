import 'package:flutter_test/flutter_test.dart';
import 'package:localsend_app/provider/network/group_provider.dart';
import 'package:localsend_isolates/model/device.dart';

void main() {
  group('group_provider', () {
    test('generateGroupName returns non-empty name with #number suffix', () {
      final name = generateGroupName();
      expect(name, isNotEmpty);
      expect(name.contains('#'), isTrue);
    });

    test('maxGroupCapacity is 10', () {
      expect(maxGroupCapacity, 10);
    });

    test('deviceFromGroupJson uses fallbackIp when payload ip is missing or dash', () {
      final fromMissing = deviceFromGroupJson({
        'port': 53317,
        'https': true,
        'fingerprint': 'abc',
        'alias': 'iPad Pro',
        'deviceType': 'mobile',
      }, fallbackIp: '192.168.1.42');

      expect(fromMissing.ip, '192.168.1.42');
      expect(fromMissing.channels.length, 1);
      expect((fromMissing.channels.first as HttpChannel).host, '192.168.1.42');

      final fromDash = deviceFromGroupJson({
        'ip': '-',
        'port': 53317,
        'https': true,
        'fingerprint': 'abc',
        'alias': 'iPad Pro',
        'deviceType': 'mobile',
      }, fallbackIp: '192.168.1.43');

      expect(fromDash.ip, '192.168.1.43');
      expect((fromDash.channels.first as HttpChannel).host, '192.168.1.43');
    });

    test('deviceToGroupJson roundtrips cleanly', () {
      const device = Device(
        signalingId: null,
        ip: '192.168.0.10',
        version: '2.2',
        port: 53317,
        https: true,
        fingerprint: 'FINGERPRINT123',
        alias: 'iPad Pro',
        deviceModel: 'iPad',
        deviceType: DeviceType.mobile,
        download: false,
        channels: [HttpChannel(host: '192.168.0.10', port: 53317, https: true)],
      );

      final json = deviceToGroupJson(device);
      final parsed = deviceFromGroupJson(json);

      expect(parsed.ip, device.ip);
      expect(parsed.port, device.port);
      expect(parsed.https, device.https);
      expect(parsed.fingerprint, device.fingerprint);
      expect(parsed.alias, device.alias);
      expect(parsed.deviceModel, device.deviceModel);
      expect(parsed.deviceType, device.deviceType);
    });
  });
}
