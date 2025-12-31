// routes/api/v1/admin/users.dart
import 'dart:io';
import 'package:dart_frog/dart_frog.dart';
import 'package:postgres/postgres.dart';
import '../../../../lib/database/postgres_client.dart';

Future<Response> onRequest(RequestContext context) async {
  // 1. Hanya method GET
  if (context.request.method != HttpMethod.get) {
    return Response(statusCode: HttpStatus.methodNotAllowed);
  }

  final db = context.read<PostgresClient>();

  try {
    // 2. Query Ambil Semua User
    // Kita gunakan kolom 'username' sesuai database Railway kamu
    final result = await db.connection.execute(
      Sql.named('SELECT id, username, email, role, kyc_level FROM users ORDER BY id ASC'),
    );

    final List<Map<String, dynamic>> users = result.map((row) {
      return {
        'id': row[0],
        'name': row[1] ?? 'No Name',
        'email': row[2],
        'role': row[3],
        'status': row[4] ?? 'UNVERIFIED',
      };
    }).toList();

    return Response.json(body: {
      'status': 'SUCCESS', 
      'data': users
    });

  } catch (e) {
    print("❌ Error Get Users: $e");
    return Response.json(statusCode: 500, body: {'error': e.toString()});
  }
}