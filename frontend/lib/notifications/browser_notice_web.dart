import 'dart:js_interop';

import 'package:web/web.dart';

@JS()
extension type LiquidityAlerts._(JSObject _) implements JSObject {
  external JSPromise<JSString> enable();
  external JSString permission();
  external void ping();
  external void configure(JSString enabled, JSBoolean weekendSession, [JSString? sound]);
  external void dismiss(JSString ids);
  external void sound(JSString name);
  external void notify(JSString title, JSString body, JSString tag);
  external void setDismissHandler(JSFunction? fn);
}

@JS('liquidityAlerts')
external LiquidityAlerts? get liquidityAlerts;

Future<void> requestSignalPermission() async {
  if (Notification.permission == 'granted' || Notification.permission == 'denied') return;
  await Notification.requestPermission().toDart;
}

Future<String> enableBackgroundAlerts() async {
  final bridge = liquidityAlerts;
  if (bridge == null) {
    await requestSignalPermission();
    return Notification.permission;
  }
  return (await bridge.enable().toDart).toDart;
}

String alertPermission() {
  final bridge = liquidityAlerts;
  if (bridge == null) return Notification.permission;
  return bridge.permission().toDart;
}

void pingAlertWorker() {
  liquidityAlerts?.ping();
}

void configureReadyAlerts(Set<String> enabled, bool weekendSession, [String sound = 'siren']) {
  liquidityAlerts?.configure(enabled.join(',').toJS, weekendSession.toJS, sound.toJS);
}

void syncAlertDismissals(Set<String> ids) {
  liquidityAlerts?.dismiss(ids.join(',').toJS);
}

void playReadySound([String name = 'siren']) {
  liquidityAlerts?.sound(name.toJS);
}

void showSignalNotice(String title, String body, [String tag = 'liquiditypro-ready']) {
  // Do not ping the worker here — Home already pings on a timer, and the SW owns sirens.
  liquidityAlerts?.notify(title.toJS, body.toJS, tag.toJS);
}

void listenAlertDismissals(void Function(String id) handler) {
  liquidityAlerts?.setDismissHandler(((JSString id) {
    handler(id.toDart);
  }).toJS);
}
