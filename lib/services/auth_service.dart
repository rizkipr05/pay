// lib/services/auth_service.dart
import 'package:postgres/postgres.dart'; // 1. Pastikan import ini ada
import '../database/postgres_client.dart';

class AuthService {
  final PostgresClient _db;

  AuthService(this._db);

  Future<Map<String, dynamic>> login({
    required String email,
    required String password,
  }) async {
    
    // 2. GANTI _db.query MENJADI _db.connection.execute
    // Kita akses koneksi langsung agar lebih stabil
    final result = await _db.connection.execute(
      Sql.named("SELECT id, full_name, email, password_hash, kyc_level FROM users WHERE email = @email"),
      parameters: {'email': email},
    );

    // 3. Cek apakah hasil kosong
    if (result.isEmpty) {
      throw Exception("Email tidak terdaftar.");
    }

    // 4. Ambil baris pertama & Ubah jadi Map agar mudah dibaca
    final user = result.first.toColumnMap();

    // 5. Cek Password
    if (user['password_hash'].toString().trim() != password.trim()) {
      throw Exception("Password salah.");
    }

    return {
      'status': 'SUCCESS',
      'message': 'Login Berhasil',
      'data': {
        'id': user['id'], // INI SUDAH JADI INT (Angka 1)
        'full_name': user['full_name'],
        'email': user['email'],
        'kyc_level': user['kyc_level'],
      }
    };
  }
}