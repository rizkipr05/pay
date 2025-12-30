// lib/database/postgres_client.dart
import 'dart:io';
import 'package:postgres/postgres.dart';

class PostgresClient {
  static final PostgresClient _instance = PostgresClient._internal();
  
  // Gunakan Pool untuk manajemen koneksi otomatis
  late final Pool _pool; 

  factory PostgresClient() {
    return _instance;
  }

  PostgresClient._internal() {
    // 1. Ambil Settingan Environment
    final dbHost = Platform.environment['DB_HOST'] ?? 'localhost';
    final dbPort = int.tryParse(Platform.environment['DB_PORT'] ?? '5432') ?? 5432;
    final dbName = Platform.environment['DB_NAME'] ?? 'qryptopay_db';
    final dbUser = Platform.environment['DB_USER'] ?? 'postgres';
    final dbPass = Platform.environment['DB_PASSWORD'] ?? 'password';

    print("🏊 Menyiapkan Database Pool ke ($dbHost)...");

    // 2. Buat Pool (PERBAIKAN: Gunakan .withEndpoints dan List [])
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
        maxConnectionCount: 5, // Batasi maksimal 5 koneksi
      ),
    );
  }

  // Getter Connection (mengembalikan Pool)
  Pool get connection => _pool;

  // Method INIT kosong (Biar middleware lama tidak error saat panggil ini)
  Future<void> init() async {
    print("✅ Database Pool Siap (Auto-Connect)!");
  }

  // PERBAIKAN PENTING:
  // Kita tambahkan helper 'query' agar file 'transactions.dart' kamu yang lama 
  // (yang memanggil db.query) TETAP BISA JALAN dan tidak crash.
  Future<Result> query(String sql, {Map<String, dynamic>? params}) async {
    return _pool.execute(Sql.named(sql), parameters: params);
  }
}