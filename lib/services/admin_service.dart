// lib/services/admin_service.dart
import 'package:postgres/postgres.dart';
import '../database/postgres_client.dart';

class AdminService {
  final PostgresClient _db;

  AdminService(this._db);

  Future<Map<String, dynamic>> getDashboardStats() async {
    try {
      final conn = _db.connection; 

      // 1. Hitung Total User
      final totalUsersRes = await conn.execute(Sql.named('SELECT COUNT(*) FROM users'));
      final totalUsers = totalUsersRes.first[0] as int;

      // 2. Hitung Total Transaksi
      final totalTxRes = await conn.execute(Sql.named('SELECT COUNT(*) FROM payments'));
      final totalTx = totalTxRes.first[0] as int;

      // 3. Hitung Volume Transaksi (Total Uang)
      // Gunakan COALESCE(SUM(...), 0) agar kalau tidak ada data, hasilnya 0 (bukan null)
      final volumeRes = await conn.execute(
        Sql.named("SELECT COALESCE(SUM(amount), 0) FROM payments WHERE status = 'SUCCESS'")
      );
      
      final rawVolume = volumeRes.first[0]; 
      
      // Parsing aman (karena database kadang balikin String, int, atau double)
      double volume = 0.0;
      if (rawVolume is num) {
        volume = rawVolume.toDouble();
      } else if (rawVolume is String) {
        volume = double.tryParse(rawVolume) ?? 0.0;
      }

      return {
        'total_users': totalUsers,
        'total_transactions': totalTx,
        'transaction_volume': volume,
      };
    } catch (e) {
      print("❌ ERROR di AdminService: $e");
      rethrow; // Lempar error ke dashboard.dart biar ditangkap di sana
    }
  }
}