import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:habitoliving_shared/services/api_client.dart';
import 'package:habitoliving_shared/services/errors.dart';
import 'package:habitoliving_shared/services/notification_presentation.dart';

void main() {
  const labels = {
    'VISITOR': 'Visitors',
    'DELIVERY': 'Deliveries',
    'PAYMENT': 'Payments',
    'CHAT': 'Messages',
    'EMERGENCY': 'Emergency',
    'COMPLAINT': 'Complaints',
    'MARKETPLACE': 'Marketplace',
    'BOOKING': 'Bookings',
    'ANNOUNCEMENT': 'Society notices',
    'APPROVAL': 'Approvals',
    'CALL': 'Calls',
    'SYSTEM': 'Society updates',
  };

  for (final entry in labels.entries) {
    test('Alert label for ${entry.key}', () {
      final data = {'type': entry.key.toLowerCase(), 'kind': 'detail'};
      expect(notificationLabel(notificationTopic(data)), entry.value);
    });
  }

  test('Alert taps preserve reserved characters and older payloads', () {
    const data = {
      'kind': 'chat',
      'route': '/chat?id=7&name=A+B',
      'body': 'A & B = C',
    };
    expect(decodeNotification(encodeNotification(data)), data);
    expect(notificationTopic(data), 'CHAT');
    expect(decodeNotification('type=CHAT&route=/chat'), {
      'type': 'CHAT',
      'route': '/chat',
    });
    expect(decodeNotification('{broken'), isEmpty);
    expect(notificationLabel(notificationTopic({})), 'Society updates');
  });

  test('Hide technical failures while keeping useful validation guidance', () {
    for (final detail in [
      'https://service.example.invalid/api/v1/items',
      'Failed at service.example.invalid:3000',
      'Traceback (most recent call last)',
      'at Request.handler (src/index.js:42)',
      'E11000 duplicate key',
      'PlatformException(error)',
      'Authorization: Bearer sample',
      'Failure at 192.0.2.12',
    ]) {
      expect(friendlyError(ApiException(detail)), kGenericErrorMessage);
    }
    expect(friendlyError(TimeoutException('test')), kTimeoutErrorMessage);
    expect(friendlyError(Exception('SocketException')), kNetworkErrorMessage);
    expect(
      friendlyError(ApiException('Enter your full name.')),
      'Enter your full name.',
    );
  });
}
