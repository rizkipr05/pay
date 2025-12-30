import 'package:dart_frog/dart_frog.dart';
import '../../../../lib/services/payment_service.dart';

Future<Response> onRequest(RequestContext context) async {
  // Hanya terima POST
  if (context.request.method != HttpMethod.post) {
    return Response(statusCode: 405, body: 'Method Not Allowed');
  }

  try {
    final payload = await context.request.json();
    if (payload is! Map<String, dynamic>) {
      return Response(statusCode: 400, body: 'Bad Request: payload harus JSON object.');
    }

    final rawAmount = payload['amount'];
    if (rawAmount == null) {
      return Response(statusCode: 400, body: 'Bad Request: "amount" diperlukan.');
    }

    final amount = (rawAmount is num) ? rawAmount.toDouble() : double.tryParse(rawAmount.toString());
    if (amount == null || amount <= 0) {
      return Response(statusCode: 400, body: 'Bad Request: "amount" harus angka > 0.');
    }

    final service = PaymentService();
    final result = service.processQrisPayment('user1', amount);

    return Response.json(statusCode: 200, body: result);
  } catch (e) {
    return Response(statusCode: 400, body: 'Bad Request: Kirim data amount yang benar.');
  }
}