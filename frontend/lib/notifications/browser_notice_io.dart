Future<void> requestSignalPermission() async {}

Future<String> enableBackgroundAlerts() async => 'unsupported';

String alertPermission() => 'unsupported';

void pingAlertWorker() {}

void configureReadyAlerts(Set<String> enabled, bool weekendSession, [String sound = 'siren']) {}

void syncAlertDismissals(Set<String> ids) {}

void playReadySound([String name = 'siren']) {}

void stopReadySound() {}

void showSignalNotice(String title, String body, [String tag = 'liquiditypro-ready']) {}

void listenAlertDismissals(void Function(String id) handler) {}

Map<String, dynamic>? workerWatchStatus() => null;
