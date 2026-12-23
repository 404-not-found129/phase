/// The version of this build. A test holds it equal to pubspec.yaml.
const String appVersion = '1.2.0';
const int appBuild = 5;
const String appPackage = 'app.phasetuner';

/// Where this build looks for updates unless the rider sets another address.
/// Filled in at build time: --dart-define=UPDATE_FEED=...
const String builtInFeed = String.fromEnvironment('UPDATE_FEED');
