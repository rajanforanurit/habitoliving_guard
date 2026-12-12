import 'package:firebase_core/firebase_core.dart' show FirebaseOptions;
import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'firebase_options.dart';
import 'package:habitoliving_shared/services/app_services.dart';
import 'package:habitoliving_shared/services/push_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Firebase and the FCM background handler come first, before anything that
  // could fail or wait: when a call push starts the closed app, FCM runs the
  // handler registered here to show the incoming call. Firebase starts from
  // android/app/google-services.json as before, or from firebase_options.dart
  // when that file is missing, so push is never left disabled.
  await PushService.bootstrap(app: 'GUARD', fallbackOptions: _firebaseOptions());
  await AppServices.instance.init();
  runApp(const HabitoApp());
}

FirebaseOptions? _firebaseOptions() {
  try {
    return DefaultFirebaseOptions.currentPlatform;
  } catch (_) {
    return null; // platform without generated options
  }
}
