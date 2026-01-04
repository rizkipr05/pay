// routes/api/v1/users/[id].dart
import 'dart:io';
import 'package:dart_frog/dart_frog.dart';
import 'package:postgres/postgres.dart';
import '../../../../lib/database/postgres_client.dart';

Future<Response> onRequest(RequestContext context, String id) async {
  // 1. Validasi Method: Hanya boleh GET
  if (context.request.method != HttpMethod.get) {
    return Response(statusCode: HttpStatus.methodNotAllowed);
  }

  try {
    final db = context.read<PostgresClient>();
    
    // 2. Validasi ID User
    final userId = int.tryParse(id);
    if (userId == null) {
      return Response.json(statusCode: 400, body: {'message': 'ID User harus angka'});
    }

    // 3. QUERY SAKTI (User + Fiat + Crypto BTC)
    // Kita gunakan LEFT JOIN agar jika wallet belum ada, user tetap ketemu (nilainya null)
    final result = await db.connection.execute(
      Sql.named('''
        SELECT 
            u.username, 
            COALESCE(f.balance, 0) as fiat_balance,
            COALESCE(c.balance, 0) as btc_balance
        FROM users u
        LEFT JOIN fiat_wallets f ON u.id = f.user_id
        LEFT JOIN crypto_wallets c ON u.id = c.user_id AND c.symbol = 'BTC'
        WHERE u.id = @uid
      '''),
      parameters: {'uid': userId},
    );

    if (result.isEmpty) {
      return Response.json(statusCode: 404, body: {'message': 'User tidak ditemukan'});
    }

    final row = result.first;
    
    // 4. Safe Parsing (Mengamankan Tipe Data Angka)
    // Ambil nama (username)
    final name = row[0]?.toString() ?? 'User';

    // Ambil Saldo Fiat (Rupiah)
    final rawFiat = row[1];
    final double balance = (rawFiat is num) 
        ? rawFiat.toDouble() 
        : double.tryParse(rawFiat?.toString() ?? '0') ?? 0.0;

    // Ambil Saldo BTC (Kripto)
    final rawBtc = row[2];
    final double btcBalance = (rawBtc is num) 
        ? rawBtc.toDouble() 
        : double.tryParse(rawBtc?.toString() ?? '0') ?? 0.0;

    // 5. RETURN DATA SESUAI REQUEST FRONTEND
    return Response.json(body: {
      'status': 'SUCCESS',
      'data': {
        'id': userId,
        'name': name,
        'balance': balance,      // Saldo Rupiah
        'btc_balance': btcBalance // Saldo Bitcoin (Wajib ada untuk fitur Exchange)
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