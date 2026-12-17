import 'dart:async';
import 'dart:io';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import 'app_services.dart';
import 'auth_service.dart';
import 'calls/call_background.dart';
import 'calls/native_call_ui.dart';
import 'notification_presentation.dart';

/// What to do when a notification is tapped.
///
/// The push payload carries a `route` (set by the backend) and/or an `id` plus a
/// `kind`. The app resolves that to a screen after the user is signed in.
typedef PushRouter = void Function(Map<String, dynamic> data);

/// Top-level handler for messages that arrive while the app is terminated or in
/// the background.
///
/// It must be a top-level (or static) function: the FCM plugin isolates it.
/// It does minimal work, because it runs in a background isolate where the app's
/// services do not exist.
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  // Plain notifications are shown by the OS from the `notification` block.
  // Incoming calls are handled here: on Android this shows the phone's own
  // incoming-call screen (full screen when locked, a heads-up notification
  // with Answer / Decline otherwise) and rings until the call is answered,
  // declined or cancelled.
  debugPrint('Push received in background: ${message.messageId}');
  try {
    await handleCallPushInBackground(message);
  } catch (e) {
    debugPrint('Background call push failed: $e');
  }
}

/// Push notification client.
///
/// Covers the full lifecycle the app needs:
/// - ask for permission with context-appropriate copy,
/// - fetch the FCM token and hand it to the backend,
/// - keep the backend copy in sync when the token rotates,
/// - show a local notification for foreground messages (FCM does not do this
///   on Android when the app is open),
/// - route a tap to the right screen.
///
/// The Firebase config is a placeholder in this repo. Drop the real
/// `google-services.json` into `android/app/` (see docs/PUSH_NOTIFICATIONS.md)
/// and push starts working; without it the app still runs, with push disabled.
class PushService extends ChangeNotifier {
  PushService._();
  static final PushService instance = PushService._();

  /// Which app this is: 'RESIDENT', 'GUARD' or 'ADMIN'. Sent with the push
  /// token so the backend sends through this app's own Firebase project (the
  /// three apps are three projects; FCM refuses a token from another one).
  static String? appKind;

  static bool _backgroundHandlerRegistered = false;

  /// Call from `main()` before `runApp`: starts Firebase and registers the FCM
  /// background handler first thing, so a call push that starts the app while
  /// it is closed always finds the handler, however the rest of start-up goes.
  ///
  /// [options] is tried first (null = android/app/google-services.json); when
  /// that fails and [fallbackOptions] is given (the app's generated
  /// `DefaultFirebaseOptions.currentPlatform`), Firebase starts from those.
  static Future<void> bootstrap({
    String? app,
    FirebaseOptions? options,
    FirebaseOptions? fallbackOptions,
  }) async {
    if (app != null) appKind = app;
    try {
      if (Firebase.apps.isEmpty) {
        try {
          await Firebase.initializeApp(options: options);
        } catch (e) {
          if (fallbackOptions == null) rethrow;
          debugPrint(
            'Firebase native config not usable ($e); using firebase_options.dart',
          );
          await Firebase.initializeApp(options: fallbackOptions);
        }
      }
      _registerBackgroundHandler();
    } catch (e) {
      // init() tries again and records the error for the Settings screen.
      debugPrint('Firebase early start failed: $e');
    }
  }

  static void _registerBackgroundHandler() {
    if (_backgroundHandlerRegistered) return;
    _backgroundHandlerRegistered = true;
    FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
  }

  /// Firebase project of this app build (habitolivingai / habitolivinggaurd /
  /// habitolivingadmin), or null when Firebase did not start.
  static String? get firebaseProjectId {
    try {
      return Firebase.app().options.projectId;
    } catch (_) {
      return null;
    }
  }

  bool _available = false;
  bool _initialised = false;
  String? _token;
  String? _voipToken;
  PushRouter? _router;

  /// True when the Firebase plugin is initialised and a token is available.
  bool get isAvailable => _available;

  /// The current device token, or null when push is unavailable.
  String? get token => _token;

  /// Android notification channels.
  ///
  /// Android 8+ requires a channel per kind of alert, and the channel controls
  /// sound and importance. Emergencies get their own high-importance channel so
  /// they can break through.
  static const AndroidNotificationChannel _generalChannel =
      AndroidNotificationChannel(
        'habito_general',
        'General alerts',
        description: 'Visitors, deliveries, approvals and society notices.',
        importance: Importance.high,
      );

  static const AndroidNotificationChannel _emergencyChannel =
      AndroidNotificationChannel(
        'habito_emergency',
        'Emergency alerts',
        description:
            'Panic alerts and security incidents. These bypass quiet hours.',
        importance: Importance.max,
      );

  static const AndroidNotificationChannel _visitorChannel =
      AndroidNotificationChannel(
        'habito_visitor',
        'Visitors and deliveries',
        description: 'Gate arrivals and delivery updates.',
        importance: Importance.high,
      );

  static const AndroidNotificationChannel _paymentChannel =
      AndroidNotificationChannel(
        'habito_payments',
        'Payments and billing',
        description: 'Invoice reminders, receipts and payment status.',
        importance: Importance.high,
      );

  static const AndroidNotificationChannel _chatChannel =
      AndroidNotificationChannel(
        'habito_chat',
        'Messages',
        description: 'Chat messages from staff and admins.',
        importance: Importance.high,
      );

  /// Incoming in-app calls. Must match CALL_CHANNEL in the backend's
  /// call.service.ts. Uses the phone's ringtone; Android fixes a channel's sound
  /// when the channel is first created, hence the versioned id.
  static const AndroidNotificationChannel
  _callChannel = AndroidNotificationChannel(
    'habito_calls_v1',
    'Incoming calls',
    description:
        'Rings when a resident, guard or society admin calls you in the app.',
    importance: Importance.max,
    playSound: true,
    enableVibration: true,
    sound: UriAndroidNotificationSound('content://settings/system/ringtone'),
  );

  /// Set by CallService: takes incoming-call pushes (tap or foreground) and
  /// returns true when it handled them.
  bool Function(Map<String, dynamic> data)? callPushHandler;

  final FlutterLocalNotificationsPlugin _local =
      FlutterLocalNotificationsPlugin();

  /// Initialises Firebase and the local notification plugin.
  ///
  /// Safe to call when the config is absent: it logs and leaves push disabled,
  /// so a checkout without credentials still builds and runs.
  Future<void> init({PushRouter? onMessage}) async {
    if (_initialised) return;
    _initialised = true;
    _router = onMessage;

    try {
      if (Firebase.apps.isEmpty) await Firebase.initializeApp();
      _available = true;
    } catch (e) {
      debugPrint('Firebase init failed (push disabled): $e');
      return;
    }

    // Without this, nothing of the app runs for a push while it is in the
    // background or closed, so incoming calls could not ring.
    _registerBackgroundHandler();

    final messaging = FirebaseMessaging.instance;

    // Foreground presentation: iOS needs permission to show heads-up banners.
    await messaging.setForegroundNotificationPresentationOptions(
      alert: true,
      badge: true,
      sound: true,
    );

    await _initLocalNotifications();
    await _registerListeners(messaging);
    NativeCallUi.instance.onVoipTokenChanged = () =>
        unawaited(_syncVoipToken());
  }

  Future<void> _initLocalNotifications() async {
    const androidSettings = AndroidInitializationSettings('ic_notification');
    const darwinSettings = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );
    const settings = InitializationSettings(
      android: androidSettings,
      iOS: darwinSettings,
    );

    await _local.initialize(
      settings,
      onDidReceiveNotificationResponse: (response) {
        final payload = response.payload;
        if (payload == null || payload.isEmpty) return;
        _handleTap(decodeNotification(payload));
      },
    );

    final android = _local
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    await android?.createNotificationChannel(_generalChannel);
    await android?.createNotificationChannel(_emergencyChannel);
    await android?.createNotificationChannel(_callChannel);
    await android?.createNotificationChannel(_visitorChannel);
    await android?.createNotificationChannel(_paymentChannel);
    await android?.createNotificationChannel(_chatChannel);
  }

  Future<void> _registerListeners(FirebaseMessaging messaging) async {
    // A message arrived while the app is open: show it ourselves.
    FirebaseMessaging.onMessage.listen(_onForegroundMessage);

    // The user tapped a background/terminated notification.
    FirebaseMessaging.onMessageOpenedApp.listen((message) {
      _handleTap(message.data);
    });

    // The app was launched from a terminated state by a tap.
    final initial = await messaging.getInitialMessage();
    if (initial != null) {
      // Wait a frame so the navigator is ready.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _handleTap(initial.data);
      });
    }

    // Token rotation: push the new token to the backend.
    messaging.onTokenRefresh.listen((token) {
      _token = token;
      unawaited(_syncToken(token));
    });
  }

  Future<void> _onForegroundMessage(RemoteMessage message) async {
    final data = message.data;
    // Calls are shown and rung by CallService (in-app screen or the phone's
    // call screen), never as a plain notification.
    if (isCallPush(data)) {
      callPushHandler?.call(data);
      return;
    }
    final title =
        message.notification?.title ??
        (data['title'] as String?) ??
        'Habito Living';
    final body = message.notification?.body ?? (data['body'] as String?) ?? '';
    await _showLocal(title: title, body: body, data: data);
  }

  /// Requests permission and returns the token.
  ///
  /// Call this after sign-in, when the user has a reason to want alerts. On iOS
  /// the system prompt is only shown once, so the caller should gate this behind
  /// an explanation screen on first launch.
  Future<String?> enable({bool requestPermission = true}) async {
    if (!_available) return null;
    final messaging = FirebaseMessaging.instance;

    if (requestPermission) {
      final settings = await messaging.requestPermission(
        alert: true,
        badge: true,
        sound: true,
        provisional: false,
      );
      final granted =
          settings.authorizationStatus == AuthorizationStatus.authorized ||
          settings.authorizationStatus == AuthorizationStatus.provisional;
      if (!granted) return null;
    }

    // iOS shows a provisional prompt first; this asks for the real one.
    if (Platform.isIOS) {
      await messaging.setForegroundNotificationPresentationOptions(
        alert: true,
        badge: true,
        sound: true,
      );
    }

    final token = await messaging.getToken();
    _token = token;
    if (token != null) await _syncToken(token);
    notifyListeners();
    return token;
  }

  /// Registers the current token with the backend, if Firebase is available.
  Future<void> registerCurrentToken() async {
    if (!_available) return;
    final messaging = FirebaseMessaging.instance;
    final token = _token ?? await messaging.getToken();
    if (token == null) return;
    _token = token;
    await _syncToken(token);
  }

  Future<void> _syncToken(String token) async {
    if (AppServices.instance.auth.status.value != AuthStatus.authenticated) {
      return;
    }
    try {
      await AppServices.instance.pushTokens.register(
        token: token,
        platform: Platform.isIOS ? 'IOS' : 'ANDROID',
        deviceName: Platform.localHostname,
        fcmProjectId: firebaseProjectId,
        app: appKind,
      );
      debugPrint('Push token registered');
    } catch (e) {
      debugPrint('Push token registration failed: $e');
    }
    await _syncVoipToken();
  }

  /// iOS: registers the VoIP (PushKit) token. The backend sends incoming
  /// calls to it as VoIP pushes, which wake even a closed app and ring
  /// through CallKit. Registered with platform `IOS_VOIP`.
  Future<void> _syncVoipToken() async {
    if (!Platform.isIOS || _token == null) return;
    if (AppServices.instance.auth.status.value != AuthStatus.authenticated) {
      return;
    }
    final voip = await NativeCallUi.instance.voipToken();
    if (voip == null) return;
    try {
      await AppServices.instance.pushTokens.register(
        token: voip,
        platform: 'IOS_VOIP',
        deviceName: Platform.localHostname,
      );
      _voipToken = voip;
      debugPrint('VoIP push token registered');
    } catch (e) {
      debugPrint('VoIP push token registration failed: $e');
    }
  }

  /// Removes the token on logout so the device stops receiving alerts.
  Future<void> disable() async {
    notifyListeners();
    if (!_available || _token == null) return;
    try {
      await AppServices.instance.pushTokens.remove(_token!);
    } catch (e) {
      debugPrint('Push token removal failed: $e');
    }
    _token = null;
    final voip = _voipToken;
    if (voip != null) {
      try {
        await AppServices.instance.pushTokens.remove(voip);
      } catch (e) {
        debugPrint('VoIP push token removal failed: $e');
      }
      _voipToken = null;
    }
  }

  Future<void> _showLocal({
    required String title,
    required String body,
    required Map<String, dynamic> data,
  }) async {
    final topic = notificationTopic(data);
    final selected = _channelFor(topic);
    final androidDetails = AndroidNotificationDetails(
      selected.id,
      selected.name,
      channelDescription: selected.description,
      importance: _importance(selected.importance),
      priority: _priority(selected.importance),
      icon: 'ic_notification',
      color: selected == _emergencyChannel
          ? const Color(0xFFB42318)
          : const Color(0xFF00695C),
      subText: notificationLabel(topic),
      visibility: NotificationVisibility.private,
      styleInformation: BigTextStyleInformation(body, contentTitle: title),
    );
    const darwinDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: true,
    );

    await _local.show(
      data.hashCode,
      title,
      body,
      NotificationDetails(android: androidDetails, iOS: darwinDetails),
      payload: encodeNotification(data),
    );
  }

  static Importance _importance(Importance importance) => importance;

  static Priority _priority(Importance importance) => switch (importance) {
    Importance.max => Priority.max,
    Importance.high => Priority.high,
    _ => Priority.defaultPriority,
  };

  static AndroidNotificationChannel _channelFor(String topic) {
    return switch (topic) {
      'EMERGENCY' || 'PANIC' => _emergencyChannel,
      'VISITOR' || 'DELIVERY' || 'GATE_PASS' => _visitorChannel,
      'PAYMENT' => _paymentChannel,
      'CHAT' => _chatChannel,
      _ => _generalChannel,
    };
  }

  void _handleTap(Map<String, dynamic> data) {
    final callHandler = callPushHandler;
    if (callHandler != null && callHandler(data)) return;
    final router = _router;
    if (router == null) return;
    router(data);
  }
}
