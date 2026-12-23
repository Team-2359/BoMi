import 'package:flutter/foundation.dart';
import 'services/supabase_service.dart';

Future<void> testSupabaseConnection() async {
  try {
    final response = await SupabaseService.client
        .from('YOUR_EXISTING_TABLE')
        .select()
        .limit(1);

    debugPrint('Supabase connected successfully! Sample: $response');
  } catch (e) {
    debugPrint('Supabase connection failed: $e');
  }
}
