// routes/api/v1/transactions/pay.dart

import 'dart:io';
import 'package:dart_frog/dart_frog.dart';
import '../../../../lib/services/transaction_service.dart';

Future<Response> onRequest(RequestContext context) async {
  // 1. Validasi Method: Hanya POST
  if (context.request.method != HttpMethod.post) {
    return Response(statusCode: HttpStatus.methodNotAllowed);
  }

  try {
    final body = await context.request.json();
    final service = context.read<TransactionService>();

    // 2. Normalisasi Input (Baca camelCase ATAU snake_case)
    // Ini teknik agar backend tidak error walau frontend kirim 'userId' atau 'user_id'
    final uid = body['userId'] ?? body['user_id'];
    final mid = body['merchantId'] ?? body['merchant_id'];
    final amt = body['amount'];

    // 3. Validasi Data Wajib
    if (uid == null || amt == null || mid == null) {
      return Response.json(
        statusCode: 400, 
        body: {'status': 'FAILED', 'message': 'Data userId, amount, atau merchantId kurang lengkap'}
      );
    }

    // 4. Ambil Data Tambahan (Split Payment)
    final dynamic _rawIsSplit = body['isSplit'] ?? body['is_split'];
    final bool isSplit = _rawIsSplit == null
        ? false
        : (_rawIsSplit is bool
            ? _rawIsSplit
            : _rawIsSplit.toString().toLowerCase() == 'true');
    final String? cryptoAsset = body['cryptoAsset']?.toString() ?? body['crypto_asset']?.toString();
    
    // PENTING: Frontend mengirim 'fiatAmount', bukan 'fiat_used'
    final rawFiatAmount = body['fiatAmount'] ?? body['fiat_amount'] ?? body['fiat_used']; 

    // 5. Panggil Service
    final result = await service.pay(
        userId: int.parse(uid.toString()),        
        amount: double.parse(amt.toString()),      
        merchantId: int.parse(mid.toString()), 
        
        merchantName: body['merchantName']?.toString() ?? body['merchant_name']?.toString(),      
        note: body['note']?.toString(),                       
        
        // Teruskan parameter Split Payment
        isSplit: isSplit, 
        cryptoAsset: cryptoAsset,
        
        // Parse fiatAmount dengan aman
        fiatAmount: rawFiatAmount != null 
            ? double.parse(rawFiatAmount.toString()) 
            : null
    );

    return Response.json(body: result);

  } catch (e) {
    print("🔥 Error Pay Endpoint: $e");
    return Response.json(
      statusCode: 500, 
      body: {'status': 'ERROR', 'message': e.toString().replaceAll('Exception: ', '')}
    );
  }
}