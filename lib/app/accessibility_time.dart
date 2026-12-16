import 'package:flutter/services.dart';

/// How long something stays on the screen: [time], or longer when "Czas na działanie" in the accessibility settings asks
/// for more (`AccessibilityTime.kt`, Android 10+). [controls] — something to press, as the bar with "Cofnij"; without —
/// text to read. [time] when the phone cannot say. Taken from Grobing's external_link.dart.
Future<Duration> recommendedTimeout(
  Duration time, {
  bool controls = true,
}) async {
  try {
    // Read as any value: a channel that answers something else must not throw a cast error.
    final Object? ms = await _channel.invokeMethod<Object?>(
      'recommendedTimeout',
      {'ms': time.inMilliseconds, 'controls': controls},
    );
    return ms is int && ms > time.inMilliseconds
        ? Duration(milliseconds: ms)
        : time;
  } on PlatformException {
    return time;
  } on MissingPluginException {
    return time;
  }
}

const MethodChannel _channel = MethodChannel(
  'com.friendsheet.journal/accessibility',
);
