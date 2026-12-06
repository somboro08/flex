/// Firebase push is opt-in at build time.
///
/// The CI workflow sets `--dart-define=FCM_ENABLED=true` only when the
/// `GOOGLE_SERVICES_JSON` secret is present and `android/app/google-services.json`
/// has been generated. Without it, every push call is a no-op and the rest of
/// the app (including in-app notifications) works normally.
class FirebaseConfig {
  FirebaseConfig._();

  static const bool enabled = bool.fromEnvironment(
    'FCM_ENABLED',
    defaultValue: false,
  );
}
