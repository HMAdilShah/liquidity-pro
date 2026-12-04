Future<void> requestSignalPermission() async {}

Future<String> enableBackgroundAlerts() async => 'unsupported';

String alertPermission() => 'unsupported';

void pingAlertWorker() {}

void configureReadyAlerts(Set<String> enabled, bool weekendSession) {}

void playReadySound([String name = 'chime']) {}

void showSignalNotice(String title, String body) {}
