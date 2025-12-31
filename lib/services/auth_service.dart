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
    
    // 1. UPDATE QUERY SESUAI BACKUP.SQL
    // Tabel 'users' punya kolom: full_name, email, password_hash, role
    final result = await _db.connection.execute(
      Sql.named("SELECT id, full_name, email, password_hash, role FROM users WHERE email = @email"),
      parameters: {'email': email},
    );

    // 2. Cek Email
    if (result.isEmpty) {
      throw Exception("Email tidak terdaftar.");
    }

    final user = result.first.toColumnMap();

    // 3. CEK PASSWORD
    // Di backup.sql kolomnya 'password_hash' dan isinya '123456' (plain text)
    if (user['password_hash'].toString().trim() != password.trim()) {
      throw Exception("Password salah.");
    }

    // 4. Login Sukses
    return {
      'status': 'SUCCESS',
      'message': 'Login Berhasil',
      'data': {
        'id': user['id'],
        'full_name': user['full_name'], // Sesuai kolom DB
        'email': user['email'],
        'kyc_level': user['role'],      // Sesuai kolom DB
      }
    };
  }
}