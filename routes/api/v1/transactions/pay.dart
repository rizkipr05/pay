// routes/api/v1/transactions/pay.dart
import 'dart:io';
import 'package:dart_frog/dart_frog.dart';
import '../../../../lib/services/transaction_service.dart';

Future<Response> onRequest(RequestContext context) async {
  // 1. Validasi Method HTTP
  if (context.request.method != HttpMethod.post) {
    return Response(statusCode: HttpStatus.methodNotAllowed);
  }

  try {
    final body = await context.request.json();
    final service = context.read<TransactionService>();

    // 2. Validasi Data Wajib
    if (body['user_id'] == null || body['amount'] == null || body['merchant_id'] == null) {
      return Response.json(
        statusCode: 400, 
        body: {'status': 'FAILED', 'message': 'Data Transaksi Kurang Lengkap (user_id/amount/merchant_id)'}
      );
    }

    // 3. ✅ Parsing Aman & Panggil Service
    final result = await service.pay(
        userId: int.parse(body['user_id'].toString()),        
        amount: double.parse(body['amount'].toString()),      
        merchantId: int.parse(body['merchant_id'].toString()), 
        
        // Data Opsional
        merchantName: body['merchant_name']?.toString(),      
        note: body['note']?.toString(),                       
        
        // Logika Split Payment
        isSplit: body['is_split'] == true, 
        cryptoAsset: body['crypto_asset']?.toString(),
        
        // 🔥 Kirim 'fiat_used' ke parameter 'fiatAmount' di service
        fiatAmount: body['fiat_used'] != null 
            ? double.parse(body['fiat_used'].toString()) 
            : null // Biarkan null jika tidak ada, nanti service handle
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