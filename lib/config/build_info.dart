/// Build metadata injected by CI (`--dart-define=BUILD_SHA=...`).
///
/// It lets a tester confirm which APK is actually installed, without relying
/// on the version number (which does not change on every CI build).
class BuildInfo {
  BuildInfo._();

  static const String sha = String.fromEnvironment(
    'BUILD_SHA',
    defaultValue: 'local',
  );

  static String get shortSha {
    if (sha.isEmpty || sha == 'local') return 'local';
    return sha.length <= 7 ? sha : sha.substring(0, 7);
  }
}
