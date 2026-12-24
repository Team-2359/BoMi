import 'package:supabase_flutter/supabase_flutter.dart';

class SupabaseConfig {
  static const String _url = String.fromEnvironment('SUPABASE_URL');
  static const String _publishableKey = String.fromEnvironment(
    'SUPABASE_PUBLISHABLE_KEY',
  );

  static Future<void> initialize() async {
    if (_url.isEmpty || _publishableKey.isEmpty) {
      throw StateError(
        'Missing Supabase configuration. '
        'Run Flutter with --dart-define-from-file=env.json',
      );
    }

    await Supabase.initialize(
      url: _url,
      publishableKey: _publishableKey,
    );
  }

  static SupabaseClient get client => Supabase.instance.client;
}
