class Device {
  const Device({
    required this.homeId,
    required this.id,
    required this.deviceType,
    required this.name,
    required this.isActive,
    required this.lastSeenAt,
    required this.isOnline,
    required this.createdAt,
    this.room = '',
    this.lifecycle = '',
    this.revision,
    this.revocationPending = false,
  });

  final String homeId;
  final String id;
  final String deviceType;
  final String name;
  final bool isActive;
  final String? lastSeenAt;
  final bool isOnline;
  final String createdAt;
  final String room;
  final String lifecycle;
  final int? revision;
  final bool revocationPending;

  factory Device.fromJson(Map<String, dynamic> json) {
    return Device(
      homeId: json['home_id'] as String? ?? '',
      id: json['id'] as String? ?? '',
      deviceType: json['device_type'] as String? ?? '',
      name: json['name'] as String? ?? '',
      isActive: json['is_active'] as bool? ?? false,
      lastSeenAt: json['last_seen_at'] as String?,
      isOnline: json['is_online'] as bool? ?? false,
      createdAt: json['created_at'] as String? ?? '',
      room: json['room'] as String? ?? '',
      lifecycle: json['lifecycle'] as String? ?? '',
      revision: json['revision'] is int ? json['revision'] as int : null,
      revocationPending: json['revocation_pending'] == true,
    );
  }

  String get displayType {
    return switch (deviceType) {
      'sos_button' => 'Przycisk SOS',
      'door_contact' => 'Czujnik drzwi',
      'smoke_detector' => 'Czujnik dymu',
      'co_detector' => 'Czujnik CO',
      'gas_detector' => 'Czujnik gazu',
      'flood_sensor' => 'Czujnik zalania',
      'pir_sensor' => 'Czujnik ruchu PIR',
      'temperature_sensor' => 'Czujnik temperatury',
      'humidity_sensor' => 'Czujnik wilgotności',
      _ => deviceType.isEmpty ? 'Urządzenie' : deviceType,
    };
  }
}
