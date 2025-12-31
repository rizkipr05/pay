// routes/api/v1/transactions/withdraw.dart
import 'dart:io';
import 'package:dart_frog/dart_frog.dart';
import '../../../../lib/services/transaction_service.dart';

Future<Response> onRequest(RequestContext context) async {
  // Hanya terima POST
  if (context.request.method != HttpMethod.post) {
    return Response(statusCode: HttpStatus.methodNotAllowed);
  }

  try {
    final body = await context.request.json();
    final service = context.read<TransactionService>();

    // Validasi Input
    if (body['amount'] == null || body['bank'] == null || body['account'] == null) {
      return Response.json(statusCode: 400, body: {'message': 'Data tidak lengkap'});
    }

    final userId = int.parse(body['userId'].toString());
    final amount = double.parse(body['amount'].toString());
    final bank = body['bank'].toString();
    final account = body['account'].toString();

    // Panggil Service
    final result = await service.withdraw(
      userId: userId,
      amount: amount,
      bankName: bank,
      accountNumber: account,
    );

    return Response.json(body: result);

  } catch (e) {
    print("🔥 Error Withdraw: $e");
    return Response.json(
      statusCode: 400, 
      body: {'status': 'FAILED', 'message': e.toString().replaceAll('Exception: ', '')}
    );
  }
}