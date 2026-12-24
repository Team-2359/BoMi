import 'package:flutter/foundation.dart';

import 'services/supabase_services.dart';

Future<void> testSupabaseConnection() async {
  try {
    final response = await SupabaseService.client
        .from('branches')
        .select()
        .limit(1);

    debugPrint('Supabase connected successfully! Sample: $response');
  } catch (e) {
    debugPrint('Supabase connection failed: $e');
  }
}
