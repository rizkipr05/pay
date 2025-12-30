// routes/_middleware.dart
import 'package:dart_frog/dart_frog.dart';
import '../lib/database/postgres_client.dart';
import '../lib/services/auth_service.dart';
import '../lib/services/transaction_service.dart';
import '../lib/services/admin_service.dart'; // 1. Pastikan Import ini ADA

// --- GLOBAL INSTANCES (Singleton) ---
final _dbClient = PostgresClient();
final _authService = AuthService(_dbClient);
final _trxService = TransactionService(_dbClient);
final _adminService = AdminService(_dbClient); // 2. Pastikan Service ini DIBUAT

Handler middleware(Handler handler) {
  // Pastikan DB init saat server start
  _dbClient.init();

  return handler
      .use(requestLogger())
      
      // --- INJECT SERVICES KE DALAM CONTEXT ---
      .use(provider<PostgresClient>((_) => _dbClient))
      .use(provider<AuthService>((_) => _authService))
      .use(provider<TransactionService>((_) => _trxService))
      
      // 3. PENTING: BARIS INI YANG KURANG 👇
      .use(provider<AdminService>((_) => _adminService)) 

      // --- CORS HANDLER ---
      .use((handler) {
        return (context) async {
          if (context.request.method == HttpMethod.options) {
            return Response(statusCode: 200, headers: _corsHeaders);
          }
          final response = await handler(context);
          return response.copyWith(headers: {...response.headers, ..._corsHeaders});
        };
      });
}

const _corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Methods': 'GET, POST, PUT, DELETE, OPTIONS',
  'Access-Control-Allow-Headers': 'Origin, Content-Type, x-admin-key, x-user-id',
};