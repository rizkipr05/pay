// lib/services/auth_service.dart
import 'package:postgres/postgres.dart';
import '../database/postgres_client.dart';

class AuthService {
  final PostgresClient _db;

  AuthService(this._db);

  Future<Map<String, dynamic>> login({
    required String email,
    required String password,
  }) async {
    
    // 1. QUERY PERBAIKAN (PENTING!)
    // Kita panggil 'username' (sesuai DB Railway)
    // Kita panggil 'password' (sesuai DB Railway)
    // Kita panggil 'role' (sesuai DB Railway)
    final result = await _db.connection.execute(
      Sql.named("SELECT id, username, email, password, role FROM users WHERE email = @email"),
      parameters: {'email': email},
    );

    // 2. Cek apakah email ditemukan
    if (result.isEmpty) {
      throw Exception("Email tidak terdaftar.");
    }

    final user = result.first.toColumnMap();

    // 3. CEK PASSWORD
    // Kita bandingkan kolom 'password' dari DB dengan input user
    if (user['password'].toString().trim() != password.trim()) {
      throw Exception("Password salah.");
    }

    // 4. MAPPING DATA (RAHASIA SUKSESNYA DI SINI)
    // Frontend HP minta 'full_name', jadi kita isi dengan data 'username' dari DB
    return {
      'status': 'SUCCESS',
      'message': 'Login Berhasil',
      'data': {
        'id': user['id'],
        'full_name': user['username'], // <-- Ini kuncinya! DB(username) -> HP(full_name)
        'email': user['email'],
        'kyc_level': user['role'],     // <-- Mapping role jadi kyc_level
      }
    };
  }
}