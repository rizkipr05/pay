// lib/database/postgres_client.dart
import 'dart:io';
import 'package:postgres/postgres.dart';

class PostgresClient {
  // Singleton Pattern
  static final PostgresClient _instance = PostgresClient._internal();
  
  // Variabel Pool (Jantung koneksi)
  late final Pool _pool; 

  factory PostgresClient() {
    return _instance;
  }

  // --- CONSTRUCTOR UTAMA (Logic dijalankan di sini) ---
  PostgresClient._internal() {
    // 1. Ambil Konfigurasi (Environment Variables)
    final dbHost = Platform.environment['DB_HOST'] ?? 'localhost';
    final dbPort = int.tryParse(Platform.environment['DB_PORT'] ?? '5432') ?? 5432;
    final dbName = Platform.environment['DB_NAME'] ?? 'qryptopay_db';
    final dbUser = Platform.environment['DB_USER'] ?? 'postgres';
    final dbPass = Platform.environment['DB_PASSWORD'] ?? 'password';

    print("🏊 Membuat Database Pool ke $dbHost:$dbPort...");

    try {
      // 2. ISI VARIABEL _pool DI SINI (JANGAN DI INIT)
      // Pool.withEndpoints itu langsung jalan, tidak butuh 'await'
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
          maxConnectionCount: 5, // Maksimal 5 koneksi
          // sslMode: SslMode.disable, // Hapus ini kalau error, defaultnya sudah aman
        ),
      );
      
      print("✅ Pool Berhasil Dibuat!");
      
    } catch (e) {
      print("🔥 FATAL ERROR saat membuat Pool: $e");
      // Kita rethrow biar server sadar kalau DB mati
      rethrow;
    }
  }

  // Getter Connection
  Pool get connection => _pool;

  // Method INIT Kosong (Hanya formalitas biar middleware lama tidak error)
  Future<void> init() async {
    // Tidak melakukan apa-apa karena _pool sudah diisi di constructor di atas
  }

  // Helper Query (Biar kode lama db.query tetap jalan)
  Future<Result> query(String sql, {Map<String, dynamic>? params}) async {
    return _pool.execute(Sql.named(sql), parameters: params);
  }
}