import 'dart:io';
import 'package:dart_frog/dart_frog.dart';
import '../../../../lib/services/transaction_service.dart';

Future<Response> onRequest(RequestContext context) async {
  // 1. Cek Method (Harus POST)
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
        body: {'status': 'FAILED', 'message': 'Data Transaksi Kurang Lengkap'}
      );
    }

    // ✅ BAGIAN INI YANG MEMPERBAIKI ERROR KAMU:
    // Kita gunakan .toString() lalu .parse()
    // Ini aman 100%, meskipun Flutter mengirim data sebagai String ("100")
    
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
    print("🔥 Error Pay Endpoint: $e");
    
    // Bersihkan pesan error agar enak dibaca di HP
    final cleanMessage = e.toString().replaceAll('Exception: ', '');

    return Response.json(
      statusCode: 500, 
      body: {'status': 'ERROR', 'message': cleanMessage}
    );
  }
}