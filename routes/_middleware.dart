// routes/_middleware.dart
import 'package:dart_frog/dart_frog.dart';
// HAPUS BARIS INI -> import 'package:shelf_cors/shelf_cors.dart' ... 

import '../lib/database/postgres_client.dart';
import '../lib/services/auth_service.dart';
import '../lib/services/transaction_service.dart';
import '../lib/services/admin_service.dart';
import '../lib/services/wallet_service.dart';

// Inisialisasi Service (Singleton)
final _dbClient = PostgresClient();
final _authService = AuthService(_dbClient);
final _trxService = TransactionService(_dbClient);
final _adminService = AdminService(_dbClient);
final _walletService = WalletService(_dbClient);

Handler middleware(Handler handler) {
  // 1. Definisikan Header CORS secara global
  const corsHeaders = {
    'Access-Control-Allow-Origin': '*',
    'Access-Control-Allow-Methods': 'GET, POST, PUT, DELETE, OPTIONS, PATCH',
    'Access-Control-Allow-Headers': 'Origin, Content-Type, x-admin-key, x-user-id, Authorization',
    'Access-Control-Max-Age': '86400',
  };

  // 2. Bungkus Handler Utama
  final pipeline = handler
      .use(requestLogger())
      .use(provider<PostgresClient>((_) => _dbClient))
      .use(provider<AuthService>((_) => _authService))
      .use(provider<TransactionService>((_) => _trxService))
      .use(provider<AdminService>((_) => _adminService))
      .use(provider<WalletService>((_) => _walletService));

  return (context) async {
    // A. HANDLE PREFLIGHT (OPTIONS)
    if (context.request.method == HttpMethod.options) {
      return Response(statusCode: 200, headers: corsHeaders);
    }

    try {
      // B. JALANKAN REQUEST ASLI
      final response = await pipeline(context);
      
      // C. TEMPEL HEADER CORS KE RESPONSE SUKSES
      return response.copyWith(
        headers: {...response.headers, ...corsHeaders}
      );

    } catch (e, stacktrace) {
      // D. JIKA ERROR, TETAP TEMPEL HEADER CORS
      print("🔥 ERROR SERVER: $e");
      print(stacktrace);
      
      return Response.json(
        statusCode: 500,
        body: {'status': 'ERROR', 'message': e.toString()},
        headers: corsHeaders, 
      );
    }
  };
}
