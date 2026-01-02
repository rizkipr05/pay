import 'dart:io';
import 'package:dart_frog/dart_frog.dart';
import '../../../../lib/services/transaction_service.dart';

Future<Response> onRequest(RequestContext context) async {
  // 1. Cek Method harus POST
  if (context.request.method != HttpMethod.post) {
    return Response(statusCode: HttpStatus.methodNotAllowed);
  }

  try {
    // 2. Baca Body JSON
    final body = await context.request.json();
    final service = context.read<TransactionService>();

    // 3. Validasi Data Wajib (Agar tidak null pointer)
    if (body['user_id'] == null || body['amount'] == null || body['merchant_id'] == null) {
      return Response.json(
        statusCode: 400, 
        body: {'status': 'FAILED', 'message': 'Data User ID, Amount, atau Merchant ID kurang'}
      );
    }

    // 4. Panggil Service Pay
    // Menggunakan .toString() lalu .parse() adalah SOLUSI ANTI ERROR tipe data
    final result = await service.pay(
      userId: int.parse(body['user_id'].toString()),
      amount: double.parse(body['amount'].toString()),
      merchantId: int.parse(body['merchant_id'].toString()),
      merchantName: body['merchant_name']?.toString(), // Opsional
      note: body['note']?.toString(),                   // Opsional
      
      // Parameter Baru (Split Payment):
      isSplit: body['is_split'] == true,                // Pastikan boolean
      cryptoAsset: body['crypto_asset']?.toString(),    // Opsional (untuk split)
    );

    // 5. Kembalikan Response Sukses
    return Response.json(body: result);

  } catch (e) {
    // 6. Tangkap Error
    print("🔥 Error Pay Endpoint: $e");
    
    // Hapus 'Exception: ' supaya pesan error lebih bersih saat tampil di HP
    final errorMessage = e.toString().replaceAll('Exception: ', '');
    
    return Response.json(
      statusCode: 500, 
      body: {'status': 'ERROR', 'message': errorMessage}
    );
  }
}