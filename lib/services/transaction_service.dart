// lib/services/transaction_service.dart
import 'package:postgres/postgres.dart';
import '../database/postgres_client.dart';

class TransactionService {
  final PostgresClient _db;

  TransactionService(this._db);

  // HARGA DUMMY (Nanti bisa diganti API Realtime)
  final Map<String, double> cryptoPrices = {
    'BTC': 1500000000.0, 
    'ETH': 40000000.0,   
    'SOL': 500000.0,     
  };

  // ====================================================================
  // 1. FUNGSI PAY (SMART SPLIT PAYMENT)
  // ====================================================================
  Future<Map<String, dynamic>> pay({
    required int userId,
    required double amount,
    required int merchantId,
    String? merchantName,
    String? note,
    // Parameter Baru Sesuai Flow
    bool isSplit = false, 
    String? cryptoAsset,
  }) async {
    return await _db.connection.runTx<Map<String, dynamic>>((session) async {
      
      // A. HANDLING MERCHANT (Upsert / Auto Create)
      final merchantCheck = await session.execute(
        Sql.named('SELECT id, name FROM merchants WHERE id = @mid'),
        parameters: {'mid': merchantId},
      );
      final String actualMerchantName = merchantName ?? 'Merchant $merchantId';

      if (merchantCheck.isEmpty) {
        // Toko Baru -> Insert
        await session.execute(
          Sql.named('INSERT INTO merchants (id, name, city) VALUES (@mid, @name, @city)'),
          parameters: {'mid': merchantId, 'name': actualMerchantName, 'city': 'Unknown'},
        );
      } else {
        // Toko Lama -> Update Nama jika berubah (Opsional)
        final currentDbName = merchantCheck.first[1] as String;
        if (merchantName != null && currentDbName != merchantName) {
           await session.execute(
            Sql.named('UPDATE merchants SET name = @name WHERE id = @mid'),
            parameters: {'name': merchantName, 'mid': merchantId},
          );
        }
      }

      // B. AMBIL SALDO FIAT USER
      final walletRes = await session.execute(
        Sql.named('SELECT id, balance FROM fiat_wallets WHERE user_id = @uid FOR UPDATE'),
        parameters: {'uid': userId},
      );
      
      if (walletRes.isEmpty) throw Exception("Wallet Fiat tidak ditemukan");

      final fiatId = walletRes.first[0];
      // Parsing Aman (Fix Error String vs Num)
      final rawFiat = walletRes.first[1];
      final double currentFiat = (rawFiat is num) ? rawFiat.toDouble() : double.tryParse(rawFiat.toString()) ?? 0.0;

      String sourceDetail = "FIAT";

      // C. LOGIKA PEMBAYARAN (FLOW 1 vs FLOW 2)
      if (!isSplit) {
        // --- FLOW 1: NORMAL (FIAT ONLY) ---
        if (currentFiat < amount) {
          throw Exception("Saldo Fiat Kurang. Silakan gunakan opsi Split Payment.");
        }
        // Potong Fiat Saja
        await session.execute(
          Sql.named('UPDATE fiat_wallets SET balance = balance - @amt WHERE id = @fid'),
          parameters: {'amt': amount, 'fid': fiatId},
        );
      } else {
        // --- FLOW 2: SPLIT PAYMENT (FIAT + CRYPTO) ---
        if (cryptoAsset == null) throw Exception("Aset Crypto belum dipilih untuk split payment.");
        
        // 1. Hitung kekurangan
        double fiatToDeduct = currentFiat; // Habiskan semua fiat yg ada
        double shortage = amount - currentFiat; // Sisa tagihan
        
        if (shortage <= 0) {
          // Jaga-jaga kalau ternyata saldonya cukup tapi user pilih split, pakai fiat aja
          fiatToDeduct = amount;
          shortage = 0;
        }

        // 2. Potong Fiat sampai 0 (atau sesuai tagihan)
        await session.execute(
          Sql.named('UPDATE fiat_wallets SET balance = balance - @amt WHERE id = @fid'),
          parameters: {'amt': fiatToDeduct, 'fid': fiatId},
        );

        // 3. Jika masih kurang, ambil dari Crypto
        if (shortage > 0) {
          // Hitung Konversi Crypto
          double? price = cryptoPrices[cryptoAsset];
          if (price == null) throw Exception("Harga $cryptoAsset tidak ditemukan.");
          
          double cryptoNeeded = shortage / price;

          // Cek Saldo Crypto
          final cryptoRes = await session.execute(
            Sql.named("SELECT id, balance FROM crypto_wallets WHERE user_id = @uid AND symbol = @sym FOR UPDATE"),
            parameters: {'uid': userId, 'sym': cryptoAsset},
          );
          
          if (cryptoRes.isEmpty) throw Exception("Wallet $cryptoAsset tidak ditemukan.");

          final cryptoId = cryptoRes.first[0];
          final rawCrypto = cryptoRes.first[1];
          final double currentCrypto = (rawCrypto is num) ? rawCrypto.toDouble() : double.tryParse(rawCrypto.toString()) ?? 0.0;

          if (currentCrypto < cryptoNeeded) {
             throw Exception("Saldo $cryptoAsset tidak cukup! (Butuh: ${cryptoNeeded.toStringAsFixed(6)}, Punya: $currentCrypto)");
          }

          // Potong Crypto
          await session.execute(
            Sql.named('UPDATE crypto_wallets SET balance = balance - @amt WHERE id = @cid'),
            parameters: {'amt': cryptoNeeded, 'cid': cryptoId},
          );
          
          sourceDetail = "SPLIT (FIAT + ${cryptoNeeded.toStringAsFixed(6)} $cryptoAsset)";
        }
      }

      // D. CATAT HISTORY (Payments Table)
      await session.execute(
        Sql.named('''
          INSERT INTO payments (user_id, merchant_id, amount, status, description, created_at, note, source_type)
          VALUES (@uid, @mid, @amt, 'SUCCESS', @desc, NOW(), @nt, @src)
        '''),
        parameters: {
          'uid': userId,
          'mid': merchantId,
          'amt': amount,
          'desc': 'Payment to $actualMerchantName',
          'nt': note ?? '-',
          'src': sourceDetail
        },
      );

      return {
        'status': 'SUCCESS',
        'message': 'Pembayaran Berhasil',
        'detail': sourceDetail,
        'remaining_balance': 0.0 // Karena logic split biasanya bikin saldo fiat jadi 0
      };
    });
  }

  // ====================================================================
  // 2. FUNGSI WITHDRAW (LENGKAP)
  // ====================================================================
// ====================================================================
  // 2. FUNGSI WITHDRAW (Update Parameter bankName & accountNumber)
  // ====================================================================
  Future<Map<String, dynamic>> withdraw({
    required int userId,
    required double amount,
    // 👇 PASTIKAN 2 BARIS INI ADA:
    required String bankName,       
    required String accountNumber,
  }) async {
    const double SOL_PRICE = 500000.0; // Dummy Price

    return await _db.connection.runTx<Map<String, dynamic>>((session) async {
      // 1. Ambil Saldo Fiat User
      final fiatRes = await session.execute(
        Sql.named('SELECT id, balance FROM fiat_wallets WHERE user_id = @uid FOR UPDATE'),
        parameters: {'uid': userId},
      );

      if (fiatRes.isEmpty) throw Exception("Wallet Fiat tidak ditemukan!");

      final fiatId = fiatRes.first[0];
      final double currentFiat = (fiatRes.first[1] as num).toDouble();
      String sourceInfo = "FIAT";

      // 2. Logic Auto Convert (Jika saldo kurang)
      if (currentFiat < amount) {
        double shortage = amount - currentFiat;
        final cryptoRes = await session.execute(
          Sql.named("SELECT id, balance FROM crypto_wallets WHERE user_id = @uid AND symbol = 'SOL' FOR UPDATE"),
          parameters: {'uid': userId},
        );

        if (cryptoRes.isEmpty) throw Exception("Saldo Rupiah kurang & Tidak punya SOL!");
        final cryptoId = cryptoRes.first[0];
        final double currentSol = (cryptoRes.first[1] as num).toDouble();
        double solNeeded = shortage / SOL_PRICE;
        
        if (currentSol < solNeeded) throw Exception("Saldo Total tidak cukup!");

        // Potong Crypto & Tambah ke Fiat
        await session.execute(
          Sql.named('UPDATE crypto_wallets SET balance = balance - @sol WHERE id = @cid'),
          parameters: {'sol': solNeeded, 'cid': cryptoId},
        );
        await session.execute(
          Sql.named('UPDATE fiat_wallets SET balance = balance + @idr WHERE id = @fid'),
          parameters: {'idr': shortage, 'fid': fiatId},
        );
        sourceInfo = "HYBRID (FIAT + ${solNeeded.toStringAsFixed(4)} SOL)";
      }

      // 3. Potong Saldo Fiat Utama (Withdraw)
      await session.execute(
        Sql.named('UPDATE fiat_wallets SET balance = balance - @amt WHERE id = @fid'),
        parameters: {'amt': amount, 'fid': fiatId},
      );

      // 4. Catat History (Gunakan bankName & accountNumber disini)
      await session.execute(
        Sql.named('''
          INSERT INTO payments (user_id, amount, status, description, created_at, note, source_type)
          VALUES (@uid, @amt, 'SUCCESS', 'WITHDRAWAL', NOW(), @nt, @src)
        '''),
        parameters: {
          'uid': userId,
          'amt': amount,
          // 👇 Di sini bankName & accountNumber dipakai
          'nt': 'Withdraw ke $bankName - $accountNumber', 
          'src': sourceInfo
        },
      );

      return {
        'status': 'SUCCESS',
        'message': 'Penarikan Berhasil',
        'detail': sourceInfo
      };
    });
  }

  // ====================================================================
  // 3. FUNGSI GET HISTORY (LENGKAP)
  // ====================================================================
  Future<List<Map<String, dynamic>>> getHistory(int userId) async {
    final result = await _db.connection.execute(
      Sql.named('''
        SELECT 
          p.id, 
          p.amount, 
          p.status, 
          p.created_at, 
          p.note,
          p.description,
          COALESCE(m.name, 'Withdraw / Transfer') as title 
        FROM payments p
        LEFT JOIN merchants m ON p.merchant_id = m.id
        WHERE p.user_id = @uid
        ORDER BY p.created_at DESC
      '''),
      parameters: {'uid': userId},
    );

    return result.map((row) {
      final rawAmount = row[1];
      final double amount = (rawAmount is num) 
          ? rawAmount.toDouble() 
          : double.tryParse(rawAmount.toString()) ?? 0.0;
      
      final dateRaw = row[3] as DateTime;
      final dateStr = "${dateRaw.day}/${dateRaw.month}/${dateRaw.year} ${dateRaw.hour}:${dateRaw.minute}";

      return {
        'id': row[0],
        'amount': amount,
        'status': row[2],
        'date': dateStr,
        'note': row[4] ?? '-',
        'source': row[5] ?? 'FIAT',
        'title': row[6], 
      };
    }).toList();
  }
}