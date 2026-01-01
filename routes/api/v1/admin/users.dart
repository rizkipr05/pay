// routes/api/v1/admin/users.dart
import 'dart:io';
import 'package:dart_frog/dart_frog.dart';
import 'package:postgres/postgres.dart';
import '../../../../lib/database/postgres_client.dart';

Future<Response> onRequest(RequestContext context) async {
  if (context.request.method != HttpMethod.get) {
    return Response(statusCode: HttpStatus.methodNotAllowed);
  }

  final db = context.read<PostgresClient>();

  try {
    // PERBAIKAN: Hapus 'kyc_level' dari query karena kolomnya tidak ada di DB
    final result = await db.connection.execute(
      Sql.named('SELECT id, username, email, role FROM users ORDER BY id ASC'),
    );

    final List<Map<String, dynamic>> users = result.map((row) {
      return {
        'id': row[0],
        'name': row[1] ?? 'No Name',
        'email': row[2],
        'role': row[3],
        // Karena kolom kyc_level tidak ada, kita hardcode jadi 'ACTIVE' atau 'UNVERIFIED'
        'status': 'ACTIVE', 
      };
    }).toList();

    return Response.json(body: {
      'status': 'SUCCESS', 
      'data': users
    });

  } catch (e) {
    print("❌ Error Get Users: $e");
    return Response.json(
      statusCode: 500, 
      body: {'status': 'ERROR', 'error': e.toString()}
    );
  }
}