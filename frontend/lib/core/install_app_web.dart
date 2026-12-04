import 'dart:js_interop';

@JS()
extension type LiquidityInstaller._(JSObject _) implements JSObject {
  external JSPromise<JSString> install();
}

@JS('liquidityInstaller')
external LiquidityInstaller? get liquidityInstaller;

Future<String> installOnMac() async {
  final installer = liquidityInstaller;
  if (installer == null) return 'In Safari, choose File → Add to Dock. In Chrome, use the install icon in the address bar.';
  return (await installer.install().toDart).toDart;
}
