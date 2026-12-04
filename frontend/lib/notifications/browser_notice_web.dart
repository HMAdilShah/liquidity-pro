import 'dart:js_interop';

import 'package:web/web.dart';

Future<void> requestSignalPermission() async {
  if (Notification.permission == 'granted') return;
  if (Notification.permission == 'denied') return;
  await Notification.requestPermission().toDart;
}

void showSignalNotice(String title, String body) {
  if (Notification.permission != 'granted') return;
  Notification(title, NotificationOptions(body: body));
}
