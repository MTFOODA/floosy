import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../domain/entities/user_model.dart';

/// Remote data source for bank configurations and SMS patterns.
class BankRemoteDataSource {
  final SupabaseClient _supabaseClient;

  BankRemoteDataSource(this._supabaseClient);

  Future<List<Bank>> getBanks() async {
    final response = await _supabaseClient.from('banks').select().order('name');
    return (response as List).map((json) => Bank.fromJson(json)).toList();
  }

  Future<List<Bank>> getActiveBanks() async {
    final response = await _supabaseClient
        .from('banks')
        .select()
        .eq('is_active', true)
        .order('name');
    return (response as List).map((json) => Bank.fromJson(json)).toList();
  }
}
