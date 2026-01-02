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

    if (body['user_id'] == null || body['amount'] == null || body['merchant_id'] == null) {
      return Response.json(statusCode: 400, body: {'status': 'FAILED', 'message': 'Data Transaksi Kurang Lengkap'});
    }

    // ✅ Parsing Aman (.toString() lalu .parse) mencegah error "String is not subtype of num"
    final result = await service.pay(
        userId: int.parse(body['user_id'].toString()),       
        amount: double.parse(body['amount'].toString()),     
        merchantId: int.parse(body['merchant_id'].toString()), 
        merchantName: body['merchant_name']?.toString(),     
        note: body['note']?.toString(),                      
        isSplit: body['is_split'] == true, 
        cryptoAsset: body['crypto_asset']?.toString(),
    );

    return Response.json(body: result);

  } catch (e) {
    print("🔥 Error Pay: $e");
    return Response.json(
      statusCode: 500, 
      body: {'status': 'ERROR', 'message': e.toString().replaceAll('Exception: ', '')}
    );
  }
}