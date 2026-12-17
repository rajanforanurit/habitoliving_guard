import 'dart:convert';

/// Regular messages use type. Specialized gate and call events use kind.
String notificationTopic(Map<String, dynamic> data) {
  final type = data['type']?.toString().trim() ?? '';
  return (type.isEmpty ? data['kind']?.toString() ?? '' : type).toUpperCase();
}

String notificationLabel(String topic) => switch (topic) {
  'EMERGENCY' || 'PANIC' => 'Emergency',
  'VISITOR' || 'GATE_PASS' => 'Visitors',
  'DELIVERY' => 'Deliveries',
  'APPROVAL' => 'Approvals',
  'COMPLAINT' => 'Complaints',
  'MARKETPLACE' => 'Marketplace',
  'BOOKING' || 'AMENITY' => 'Bookings',
  'ANNOUNCEMENT' => 'Society notices',
  'PAYMENT' => 'Payments',
  'CHAT' => 'Messages',
  'CALL' => 'Calls',
  _ => 'Society updates',
};

String encodeNotification(Map<String, dynamic> data) => jsonEncode(data);

Map<String, dynamic> decodeNotification(String payload) {
  if (payload.startsWith('{')) {
    try {
      final value = jsonDecode(payload);
      if (value is Map<String, dynamic>) return value;
    } on FormatException {
      return {};
    }
    return {};
  }
  // Notifications already in the system tray use the previous key=value format.
  final fields = <String, dynamic>{};
  for (final part in payload.split('&')) {
    final separator = part.indexOf('=');
    if (separator > 0) {
      fields[part.substring(0, separator)] = part.substring(separator + 1);
    }
  }
  return fields;
}
