import 'dart:io';
import 'package:dart_frog/dart_frog.dart';
import '../../../../lib/services/transaction_service.dart';

Future<Response> onRequest(RequestContext context) async {
  // 1. Cek Method
  if (context.request.method != HttpMethod.post) {
    return Response(statusCode: HttpStatus.methodNotAllowed);
  }

  try {
    // 2. Baca Body JSON
    final body = await context.request.json();
    final service = context.read<TransactionService>();

    // 3. VALIDASI KETAT (Cek mana yang hilang)
    final List<String> missingFields = [];
    if (body['user_id'] == null) missingFields.add('user_id');
    if (body['amount'] == null) missingFields.add('amount');
    if (body['merchant_id'] == null) missingFields.add('merchant_id');

    if (missingFields.isNotEmpty) {
      return Response.json(
        statusCode: 400, 
        body: {
          'status': 'FAILED',
          'message': 'Data kurang: ${missingFields.join(', ')}' // Backend akan kasih tau yg kurang
        }
      );
    }

    // 4. Eksekusi Pembayaran
    final result = await service.pay(
      userId: int.parse(body['user_id'].toString()),
      amount: double.parse(body['amount'].toString()),
      merchantId: int.parse(body['merchant_id'].toString()),
      merchantName: body['merchant_name']?.toString(), // Opsional (Boleh null)
      note: body['note']?.toString(),                 // Opsional
    );

    return Response.json(body: result);

  } catch (e) {
    print("🔥 Error Pay Endpoint: $e");
    return Response.json(
      statusCode: 500, 
      body: {'status': 'ERROR', 'message': e.toString()}
    );
  }
}