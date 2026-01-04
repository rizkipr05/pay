// routes/api/v1/wallet/buy.dart

import 'dart:io';
import 'package:dart_frog/dart_frog.dart';
import '../../../../lib/services/transaction_service.dart';

Future<Response> onRequest(RequestContext context) async {
  if (context.request.method != HttpMethod.post) {
    return Response(statusCode: HttpStatus.methodNotAllowed);
  }

  try {
    final body = await context.request.json();
    final service = context.read<TransactionService>();

    final uid = body['userId'] ?? body['user_id'];
    final symbol = body['symbol'];
    final amount = body['amount']; // INI ADALAH RUPIAH

    if (uid == null || symbol == null || amount == null) {
      return Response.json(
        statusCode: 400, 
        body: {'message': 'Data tidak lengkap. Wajib: userId, symbol, amount (Rupiah)'}
      );
    }

    final result = await service.buyCrypto(
      userId: int.parse(uid.toString()),
      symbol: symbol.toString(),
      fiatAmount: double.parse(amount.toString()),
    );

    return Response.json(body: result);

  } catch (e) {
    return Response.json(
      statusCode: 400, 
      body: {'status': 'FAILED', 'message': e.toString().replaceAll('Exception: ', '')}
    );
  }
}