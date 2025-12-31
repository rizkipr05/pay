// lib/services/admin_service.dart
import 'package:postgres/postgres.dart'; // <--- WAJIB ADA (Untuk Sql.named)
import '../database/postgres_client.dart';

class AdminService {
  final PostgresClient _db;

  AdminService(this._db);

  Future<Map<String, dynamic>> getDashboardStats() async {
    try {
      print("📊 AdminService: Mengambil data dashboard...");

      // 1. Hitung Total Users
      // Kita pakai _db.connection (itu adalah Pool) lalu .execute
      final resultUsers = await _db.connection.execute(
        Sql.named('SELECT COUNT(*) FROM users'),
      );
      final totalUsers = resultUsers.first[0] as int;

      // 2. Hitung Total Transaksi
      // (Pastikan tabel transactions ada, kalau belum ada kita anggap 0)
      int totalTrx = 0;
      double volume = 0;
      
      try {
        final resultTrx = await _db.connection.execute(
          Sql.named('SELECT COUNT(*) FROM transactions'),
        );
        totalTrx = resultTrx.first[0] as int;

        // 3. Hitung Volume (Total uang)
        final resultVol = await _db.connection.execute(
           Sql.named('SELECT COALESCE(SUM(amount), 0) FROM transactions'),
        );
        // Handle konversi tipe data numeric Postgres ke Dart
        volume = double.tryParse(resultVol.first[0].toString()) ?? 0.0;
        
      } catch (e) {
        // Kalau tabel transactions belum ada, biarkan 0 (jangan crash)
        print("⚠️ Tabel transactions mungkin belum ada: $e");
      }

      print("✅ Data didapat: Users=$totalUsers, Trx=$totalTrx");

      return {
        'total_users': totalUsers,
        'total_transactions': totalTrx,
        'transaction_volume': volume,
        'server_time': DateTime.now().toIso8601String(),
      };

    } catch (e) {
      print("🔥 Error di AdminService: $e");
      // Lempar error ke dashboard.dart agar ditangkap try-catch di sana
      throw Exception("Gagal query database: $e");
    }
  }
}