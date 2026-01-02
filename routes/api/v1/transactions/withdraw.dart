// routes/api/v1/transactions/withdraw.dart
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

    if (body['amount'] == null || body['bank'] == null || body['account'] == null) {
      return Response.json(statusCode: 400, body: {'message': 'Data tidak lengkap'});
    }

    // ✅ Support kedua format key: userId (biasa dari Flutter) atau user_id
    final uid = body['userId'] ?? body['user_id'];
    if (uid == null) throw Exception("User ID tidak ditemukan");

    final result = await service.withdraw(
      userId: int.parse(uid.toString()),
      amount: double.parse(body['amount'].toString()),
      bankName: body['bank'].toString(),
      accountNumber: body['account'].toString(),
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