import 'dart:io'; // Tambahkan ini untuk Platform.environment
import 'package:postgres/postgres.dart';

class PostgresClient {
  static final PostgresClient _instance = PostgresClient._internal();
  
  late final Connection _connection;
  bool _isInitialized = false;

  factory PostgresClient() {
    return _instance;
  }

  PostgresClient._internal();

  Connection get connection {
    if (!_isInitialized) {
      throw Exception("Database belum diinisialisasi! Panggil init() dulu.");
    }
    return _connection;
  }

  Future<void> init() async {
    if (_isInitialized) return;

    // AMBIL KONFIGURASI DARI ENVIRONMENT (Atau pakai default localhost jika null)
    final dbHost = Platform.environment['DB_HOST'] ?? 'localhost';
    final dbPort = int.tryParse(Platform.environment['DB_PORT'] ?? '5432') ?? 5432;
    final dbName = Platform.environment['DB_NAME'] ?? 'qryptopay_db';
    final dbUser = Platform.environment['DB_USER'] ?? 'postgres';
    final dbPass = Platform.environment['DB_PASSWORD'] ?? 'password'; // Password lokalmu

    print("🔌 Menghubungkan ke Database ($dbHost)...");
    
    _connection = await Connection.open(
      Endpoint(
        host: dbHost,
        port: dbPort,
        database: dbName,
        username: dbUser,
        password: dbPass,
      ),
      settings: ConnectionSettings(
        sslMode: SslMode.disable, // Di Railway biasanya butuh disable atau require, coba disable dulu
      ),
    );

    _isInitialized = true;
    print("✅ Database Terhubung!");
  }
}