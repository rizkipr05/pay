// routes/_middleware.dart
import 'package:dart_frog/dart_frog.dart';
import '../lib/database/postgres_client.dart';
import '../lib/services/auth_service.dart';
import '../lib/services/transaction_service.dart';
import '../lib/services/admin_service.dart';

// Inisialisasi Service (Singleton)
final _dbClient = PostgresClient();
final _authService = AuthService(_dbClient);
final _trxService = TransactionService(_dbClient);
final _adminService = AdminService(_dbClient);

Handler middleware(Handler handler) {
  // 1. Susun Pipeline Handler (Urutan dari bawah ke atas)
  final pipeline = handler
      .use(requestLogger())
      // Inject semua service
      .use(provider<PostgresClient>((_) => _dbClient))
      .use(provider<AuthService>((_) => _authService))
      .use(provider<TransactionService>((_) => _trxService))
      .use(provider<AdminService>((_) => _adminService));

  // 2. Wrap dengan CORS & Error Handling (Paling Luar)
  return (context) async {
    // A. Handle Preflight CORS (OPTIONS)
    if (context.request.method == HttpMethod.options) {
      return Response(statusCode: 200, headers: _corsHeaders);
    }

    try {
      // B. Jalankan Handler Utama (Pipeline)
      final response = await pipeline(context);
      
      // C. Tambahkan Header CORS ke response sukses
      return response.copyWith(headers: {...response.headers, ..._corsHeaders});

    } catch (e, stacktrace) {
      // D. TANGKAP ERROR (Agar server tidak mati/crash)
      print("🔥 CRITICAL ERROR di Middleware: $e");
      print(stacktrace);
      
      return Response.json(
        statusCode: 500, 
        body: {'status': 'ERROR', 'message': e.toString()},
        headers: _corsHeaders
      );
    }
  };
}

const _corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Methods': 'GET, POST, PUT, DELETE, OPTIONS',
  'Access-Control-Allow-Headers': 'Origin, Content-Type, x-admin-key, x-user-id',
};