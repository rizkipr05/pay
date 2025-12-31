// routes/api/v1/transactions/history.dart
import 'dart:io';
import 'package:dart_frog/dart_frog.dart';
import '../../../../lib/services/transaction_service.dart';

Future<Response> onRequest(RequestContext context) async {
  // Hanya terima GET
  if (context.request.method != HttpMethod.get) {
    return Response(statusCode: HttpStatus.methodNotAllowed);
  }

  // Ambil User ID dari Header (dikirim oleh Frontend nanti)
  final userIdStr = context.request.headers['x-user-id'];
  if (userIdStr == null) {
    return Response.json(statusCode: 400, body: {'message': 'Header x-user-id wajib ada'});
  }

  try {
    final service = context.read<TransactionService>();
    final history = await service.getHistory(int.parse(userIdStr));

    return Response.json(body: {
      'status': 'SUCCESS',
      'data': history
    });

  } catch (e) {
    return Response.json(statusCode: 500, body: {'error': e.toString()});
  }
}