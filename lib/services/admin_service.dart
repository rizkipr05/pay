// lib/services/admin_service.dart
import 'package:postgres/postgres.dart';
import '../database/postgres_client.dart';

class AdminService {
  final PostgresClient _db;

  AdminService(this._db);

  /// Helper untuk mengubah apapun (BigInt/String/Int) menjadi int aman
  int _safeInt(dynamic value) {
    if (value == null) return 0;
    if (value is int) return value;
    if (value is BigInt) return value.toInt();
    return int.tryParse(value.toString()) ?? 0;
  }

  /// Helper untuk mengubah apapun menjadi double
  double _safeDouble(dynamic value) {
    if (value == null) return 0.0;
    if (value is double) return value;
    if (value is int) return value.toDouble();
    if (value is BigInt) return value.toDouble();
    return double.tryParse(value.toString()) ?? 0.0;
  }

  Future<Map<String, dynamic>> getDashboardStats() async {
    print("📊 START: Mengambil Stats Dashboard...");
    
    // Default values (jika DB kosong/error)
    int totalUsers = 0;
    int totalTrx = 0;
    double volume = 0;

    try {
      // 1. Cek User
      try {
        final resUser = await _db.connection.execute(Sql.named('SELECT COUNT(*) FROM users'));
        if (resUser.isNotEmpty) {
           // Debug: Print tipe data asli biar tau kenapa crash
           print("DEBUG USER DATA: ${resUser.first[0]} (Type: ${resUser.first[0].runtimeType})");
           totalUsers = _safeInt(resUser.first[0]);
        }
      } catch (e) {
        print("⚠️ Gagal hitung users (Mungkin tabel belum ada): $e");
      }

      // 2. Cek Transaksi
      try {
        final resTrx = await _db.connection.execute(Sql.named('SELECT COUNT(*) FROM transactions'));
        if (resTrx.isNotEmpty) {
           totalTrx = _safeInt(resTrx.first[0]);
        }
      } catch (e) {
         print("⚠️ Gagal hitung transaksi: $e");
      }

      // 3. Cek Volume
      try {
        final resVol = await _db.connection.execute(
          Sql.named('SELECT COALESCE(SUM(amount), 0) FROM transactions')
        );
        if (resVol.isNotEmpty) {
           volume = _safeDouble(resVol.first[0]);
        }
      } catch (e) {
         print("⚠️ Gagal hitung volume: $e");
      }

      print("✅ DONE: Users=$totalUsers, Trx=$totalTrx, Vol=$volume");

      return {
        'status': 'SUCCESS',
        'total_users': totalUsers,
        'total_transactions': totalTrx,
        'transaction_volume': volume,
        'last_updated': DateTime.now().toIso8601String(),
      };

    } catch (e, stack) {
      // Tangkap Error Utama agar TIDAK 500 ke Frontend
      print("🔥 FATAL ERROR di AdminService: $e");
      print(stack);
      
      // Return data kosong daripada bikin frontend crash
      return {
        'status': 'PARTIAL_ERROR',
        'error_msg': e.toString(),
        'total_users': 0,        // <--- INI PENYEBABNYA
        'total_transactions': 0, // Backend sengaja kirim 0 kalau Error
        'transaction_volume': 0
      };
    }
  }
}