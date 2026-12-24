import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/config/supabase_config.dart';

class SupabaseService {
  const SupabaseService._();

  static SupabaseClient get client => SupabaseConfig.client;

  // Shortcuts for BoMI's architecture (Auth, DB, Storage, Edge Functions)
  static GoTrueClient get auth => client.auth;
  static SupabaseStorageClient get storage => client.storage;
  static FunctionsClient get functions => client.functions;

  static User? get currentUser => auth.currentUser;
  static bool get isAuthenticated => currentUser != null;
}
