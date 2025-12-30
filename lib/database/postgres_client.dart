// lib/database/postgres_client.dart
import 'dart:io'; // <--- WAJIB ADA: Untuk baca Environment Variable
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

    // 1. AMBIL KONFIGURASI DARI ENVIRONMENT (Railway)
    // Jika tidak ada (sedang di laptop), pakai default 'localhost'
    final dbHost = Platform.environment['DB_HOST'] ?? 'localhost';
    final dbPort = int.tryParse(Platform.environment['DB_PORT'] ?? '5432') ?? 5432;
    final dbName = Platform.environment['DB_NAME'] ?? 'qryptopay_db';
    final dbUser = Platform.environment['DB_USER'] ?? 'postgres';
    final dbPass = Platform.environment['DB_PASSWORD'] ?? 'password'; 

    print("🔌 Menghubungkan ke Database ($dbHost)...");
    
    try {
      _connection = await Connection.open(
        Endpoint(
          host: dbHost,
          port: dbPort,
          database: dbName,
          username: dbUser,
          password: dbPass,
        ),
        settings: ConnectionSettings(
          // PENTING: Railway butuh SSL Mode 'disable' atau 'require' tergantung settingan
          // Kita set disable dulu agar aman untuk koneksi internal
          sslMode: SslMode.disable, 
        ),
      );

      _isInitialized = true;
      print("✅ Database Terhubung!");
    } catch (e) {
      print("❌ Gagal Konek Database: $e");
      // Jangan rethrow error agar server tidak langsung mati (bisa retry nanti)
    }
  }
}