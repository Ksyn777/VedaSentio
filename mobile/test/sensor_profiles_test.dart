import 'package:flutter_test/flutter_test.dart';
import 'package:vedasentio_mobile/models/device.dart';
import 'package:vedasentio_mobile/models/sensor_event.dart';
import 'package:vedasentio_mobile/widgets/device_editor_dialog.dart';

SensorEvent event(String kind, Object value) => SensorEvent.fromJson({
  'id': 1, 'home_id': 'qa', 'device_id': 'sensor', 'event_type': kind,
  'value': value, 'device_timestamp': '', 'received_at': '',
});

void main() {
  test('registered prototype types have labels', () {
    for (final type in ['pir_sensor', 'temperature_sensor', 'humidity_sensor']) {
      expect(deviceTypes[type], isNotNull);
      final device = Device.fromJson({'device_type': type});
      expect(device.displayType, deviceTypes[type]);
    }
  });

  test('PIR labels distinguish motion from its absence', () {
    expect(event('motion_detected', true).displayType, 'Wykryto ruch');
    expect(event('motion_cleared', false).displayType, 'Brak wykrywanego ruchu');
  });

  test('numeric measurements keep units, never bool alarm values', () {
    expect(event('temperature_reading', 21.25).displayValue, '21.3 °C');
    expect(event('humidity_reading', 56.5).displayValue, '56.5 %');
    expect(event('humidity_reading', true).displayValue, 'Nieprawidłowy odczyt');
    expect(event('temperature_reading', '21').displayValue, 'Nieprawidłowy odczyt');
    expect(event('temperature_reading', double.nan).displayValue, 'Nieprawidłowy odczyt');
  });
}
