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
    final db = context.read<PostgresClient>();
    
    final userId = int.tryParse(id);
    if (userId == null) {
      return Response.json(statusCode: 400, body: {'message': 'ID User harus angka'});
    }

    // --- PERBAIKAN QUERY DISINI ---
    // 1. Ganti 'u.full_name' jadi 'u.username'
    // 2. JOIN dengan fiat_wallets (sekarang tabelnya sudah ada!)
    final result = await db.connection.execute(
      Sql.named('''
        SELECT u.username, w.balance 
        FROM users u
        LEFT JOIN fiat_wallets w ON u.id = w.user_id
        WHERE u.id = @uid
      '''),
      parameters: {'uid': userId},
    );

    if (result.isEmpty) {
      return Response.json(statusCode: 404, body: {'message': 'User tidak ditemukan'});
    }

    final row = result.first;
    
    // Konversi saldo aman (Handle jika null)
    final rawBalance = row[1];
    final double balance = (rawBalance is num) 
        ? rawBalance.toDouble() 
        : double.tryParse(rawBalance?.toString() ?? '0') ?? 0.0;

    // --- RETURN DATA ---
    return Response.json(body: {
      'status': 'SUCCESS',
      'data': {
        'id': userId,
        'name': row[0], // Ini mengambil kolom 'username'
        'balance': balance,
      }
    });

  } catch (e) {
    print("🔥 Error User Detail: $e"); 
    return Response.json(
      statusCode: 500, 
      body: {'message': 'Server Error: $e'}
    );
  }
}