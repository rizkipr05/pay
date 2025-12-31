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
    
    // 1. UPDATE QUERY SQL
    // Sesuaikan dengan nama tabel di Railway: username, password, role
    final result = await _db.connection.execute(
      Sql.named("SELECT id, username, email, password, role FROM users WHERE email = @email"),
      parameters: {'email': email},
    );

    // 2. Cek apakah email ditemukan
    if (result.isEmpty) {
      throw Exception("Email tidak terdaftar.");
    }

    // 3. Ambil data user
    final user = result.first.toColumnMap();

    // 4. CEK PASSWORD (PLAIN TEXT)
    // Kita bandingkan kolom 'password' (bukan password_hash)
    if (user['password'].toString().trim() != password.trim()) {
      throw Exception("Password salah.");
    }

    // 5. Login Sukses
    return {
      'status': 'SUCCESS',
      'message': 'Login Berhasil',
      'data': {
        'id': user['id'],
        'full_name': user['username'], // Mapping: username db -> full_name json
        'email': user['email'],
        'kyc_level': user['role'],     // Mapping: role db -> kyc_level json
      }
    };
  }
}