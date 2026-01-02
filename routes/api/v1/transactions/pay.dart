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

    // 2. Validasi Data Wajib (Mencegah error Null)
    if (body['user_id'] == null || body['amount'] == null || body['merchant_id'] == null) {
      return Response.json(
        statusCode: 400, 
        body: {'status': 'FAILED', 'message': 'Data Transaksi Tidak Lengkap'}
      );
    }

    // 3. Eksekusi Pembayaran dengan Parsing Aman
    // ✅ PERBAIKAN UTAMA ADA DI SINI:
    final result = await service.pay(
        userId: int.parse(body['user_id'].toString()),       // Aman meskipun dikirim string
        amount: double.parse(body['amount'].toString()),     // Aman untuk desimal
        merchantId: int.parse(body['merchant_id'].toString()), // Aman untuk ID
        
        merchantName: body['merchant_name']?.toString(),     // Opsional
        note: body['note']?.toString(),                      // Opsional
        
        // Parameter Split Payment (Sesuai kode kamu)
        isSplit: body['is_split'] == true, 
        cryptoAsset: body['crypto_asset']?.toString(),
    );

    return Response.json(body: result);

  } catch (e) {
    print("🔥 Error Pay Endpoint: $e");
    
    // Tips: Hapus tulisan "Exception:" agar pesan di HP lebih enak dibaca user
    final cleanMessage = e.toString().replaceAll('Exception: ', '');

    return Response.json(
      statusCode: 500, 
      body: {'status': 'ERROR', 'message': cleanMessage}
    );
  }
}