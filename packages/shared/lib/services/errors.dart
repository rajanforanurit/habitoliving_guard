import 'dart:async';

import '../models/json.dart';
import 'api_client.dart';
import 'media_service.dart';

String friendlyError(Object? error, {String fallback = kGenericErrorMessage}) {
  if (error == null) return fallback;
  if (error is ApiException) return cleanErrorText(error.message) ?? fallback;
  if (error is MediaException) return cleanErrorText(error.message) ?? fallback;
  if (error is TimeoutException) return kTimeoutErrorMessage;
  if (error is ModelParseException) {
    return 'We couldn\'t load this right now. Please try again.';
  }
  final text = error is String ? error : error.toString();
  if (looksLikeNetworkError(text)) return kNetworkErrorMessage;
  if (error is String) return cleanErrorText(text) ?? fallback;
  return fallback;
}
