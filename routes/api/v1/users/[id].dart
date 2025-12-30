// routes/api/v1/users/[id].dart
import 'dart:io';
import 'package:dart_frog/dart_frog.dart';
import 'package:postgres/postgres.dart';
import '../../../../lib/database/postgres_client.dart';

Future<Response> onRequest(RequestContext context, String id) async {
  // Hanya boleh GET
  if (context.request.method != HttpMethod.get) {
    return Response(statusCode: HttpStatus.methodNotAllowed);
  }

  try {
    // 1. Ambil Koneksi Database
    final db = context.read<PostgresClient>();
    
    // 2. Validasi ID harus angka
    final userId = int.tryParse(id);
    if (userId == null) {
      return Response.json(statusCode: 400, body: {'message': 'ID User harus angka'});
    }

    // 3. Query Gabungan (JOIN) Users dan Wallet
    // Kita ambil Nama dari tabel 'users' dan Saldo dari tabel 'fiat_wallets'
    final result = await db.connection.execute(
      Sql.named('''
        SELECT u.full_name, w.balance 
        FROM users u
        JOIN fiat_wallets w ON u.id = w.user_id
        WHERE u.id = @uid
      '''),
      parameters: {'uid': userId},
    );

    if (result.isEmpty) {
      return Response.json(statusCode: 404, body: {'message': 'User tidak ditemukan'});
    }

    final row = result.first;
    
    // Konversi saldo aman
    final rawBalance = row[1];
    final double balance = (rawBalance is num) 
        ? rawBalance.toDouble() 
        : double.tryParse(rawBalance.toString()) ?? 0.0;

    // 4. Kirim Balasan ke Frontend
    return Response.json(body: {
      'status': 'SUCCESS',
      'data': {
        'id': userId,
        'name': row[0], // full_name
        'balance': balance, // Saldo Terbaru
      }
    });

  } catch (e) {
    return Response.json(
      statusCode: 500, 
      body: {'message': 'Server Error: $e'}
    );
  }
}