// routes/api/v1/balance/index.dart
import 'dart:io';
import 'package:dart_frog/dart_frog.dart';
import 'package:postgres/postgres.dart';
import '../../../../lib/database/postgres_client.dart';

Future<Response> onRequest(RequestContext context) async {
  if (context.request.method != HttpMethod.get) {
    return Response(statusCode: HttpStatus.methodNotAllowed);
  }

  // 1. AMBIL DATABASE CLIENT
  final db = context.read<PostgresClient>();
  
  // 2. Ambil User ID dari Header (Simulasi Auth)
  // Nanti ini diganti token beneran, skrg hardcode dulu atau ambil dari header
  final userIdStr = context.request.headers['x-user-id'];
  if (userIdStr == null) {
    return Response.json(statusCode: 401, body: {'message': 'Unauthorized: Butuh Header x-user-id'});
  }
  final userId = int.parse(userIdStr);

  try {
    // 3. QUERY Saldo via db.connection
    final result = await db.connection.execute(
      Sql.named('SELECT balance, currency_code FROM fiat_wallets WHERE user_id = @uid'),
      parameters: {'uid': userId},
    );

    if (result.isEmpty) {
      return Response.json(body: {'balance': 0, 'currency': 'IDR'});
    }

    final row = result.first;
    return Response.json(body: {
      'balance': row[0],
      'currency': row[1],
    });

  } catch (e) {
    return Response.json(statusCode: 500, body: {'error': e.toString()});
  }
}