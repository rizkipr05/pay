// routes/api/v1/wallet/exchange.dart
import 'dart:io';
import 'package:dart_frog/dart_frog.dart';
import '../../../../lib/services/wallet_service.dart';

Future<Response> onRequest(RequestContext context) async {
  if (context.request.method != HttpMethod.post) {
    return Response(statusCode: HttpStatus.methodNotAllowed);
  }

  try {
    final body = await context.request.json();
    final service = context.read<WalletService>();

    // Validasi Data
    if (body['user_id'] == null || body['type'] == null || body['symbol'] == null || body['amount'] == null) {
      return Response.json(statusCode: 400, body: {'message': 'Data exchange kurang'});
    }

    final result = await service.exchange(
      userId: int.parse(body['user_id'].toString()),
      type: body['type'].toString(),    // 'BUY' atau 'SELL'
      symbol: body['symbol'].toString(), // 'BTC', 'SOL'
      amountInput: double.parse(body['amount'].toString()), 
    );

    return Response.json(body: result);

  } catch (e) {
    print("Error Exchange: $e");
    return Response.json(statusCode: 500, body: {'error': e.toString().replaceAll('Exception: ', '')});
  }
}