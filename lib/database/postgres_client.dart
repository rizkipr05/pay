import 'dart:io';
import 'package:postgres/postgres.dart';

class PostgresClient {
  static final PostgresClient _instance = PostgresClient._internal();
  
  // Variabel ini harus diisi SEGERA di constructor
  late final Pool _pool; 

  factory PostgresClient() {
    return _instance;
  }

  // --- CONSTRUCTOR (Jalan saat pertama kali server nyala) ---
  PostgresClient._internal() {
    final dbHost = Platform.environment['DB_HOST'] ?? 'postgres.railway.internal';
    final dbPort = int.tryParse(Platform.environment['DB_PORT'] ?? '5432') ?? 5432;
    final dbName = Platform.environment['DB_NAME'] ?? 'qryptopay_db';
    final dbUser = Platform.environment['DB_USER'] ?? 'postgres';
    final dbPass = Platform.environment['DB_PASS'] ?? 'password';

    print("🏊 Membuat Pool Database ke $dbHost...");

    try {
      // ✅ FIX: Inisialisasi _pool DISINI, bukan di function lain
      _pool = Pool.withEndpoints(
        [
          Endpoint(
            host: dbHost,
            port: dbPort,
            database: dbName,
            username: dbUser,
            password: dbPass,
          ),
        ],
        settings: PoolSettings(
          maxConnectionCount: 5, 
        ),
      );
    } catch (e) {
      print("🔥 Gagal buat Pool: $e");
      rethrow;
    }
  }

  Pool get connection => _pool;

  // Function init kita kosongkan (agar kompatibel dengan middleware lama)
  Future<void> init() async {
    print("✅ Database sudah siap (Synchronous)");
  }

  // Helper untuk kodingan lama
  Future<Result> query(String sql, {Map<String, dynamic>? params}) async {
    return _pool.execute(Sql.named(sql), parameters: params);
  }
}