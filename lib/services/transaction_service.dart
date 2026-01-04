import 'dart:convert'; // Wajib untuk jsonEncode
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
  // 1. FUNGSI PAY (SMART AUTO-CALCULATE LOGIC)
  // ====================================================================
  Future<Map<String, dynamic>> pay({
    required int userId,
    required double amount,        // Tagihan Merchant (Rp 100.000)
    required int merchantId,
    String? merchantName,
    String? note,
    bool isSplit = false,          // Sinyal Auto Convert
    String? cryptoAsset,           // Aset yang mau dijual (BTC)
    double? fiatAmount,            // (Opsional) Nominal Rupiah dari Frontend
  }) async {
    // START TRANSACTION (ACID)
    return await _db.connection.runTx<Map<String, dynamic>>((session) async {
      
      // 1. Validasi & Lock User Fiat Wallet
      final fiatRes = await session.execute(
        Sql.named('SELECT id, balance FROM fiat_wallets WHERE user_id = @uid FOR UPDATE'),
        parameters: {'uid': userId}
      );
      if (fiatRes.isEmpty) throw Exception("Wallet Fiat tidak ditemukan");

      final fiatId = fiatRes.first[0];
      // Simpan saldo awal di variabel lokal
      double currentFiat = double.parse(fiatRes.first[1].toString());

      // ===============================================================
      // 2. LOGIC KONVERSI PINTAR (AUTO CALCULATE DEFICIT)
      // ===============================================================
      
      // Hitung Kekurangan: Tagihan - SaldoSekarang
      // Contoh: 100.000 - 0 = 100.000 (Defisit)
      double deficit = amount - currentFiat;

      // Logic Baru:
      // Jalan jika Mode Split ON, Ada Aset Crypto, DAN (Ada Defisit ATAU Frontend minta convert manual)
      if (isSplit && cryptoAsset != null && (deficit > 0 || (fiatAmount != null && fiatAmount > 0))) {
        
        // Tentukan berapa yang harus diconvert
        // Prioritas: Gunakan hitungan Defisit agar pas.
        // Jika deficit > 0, kita pakai deficit. Jika tidak, pakai input frontend.
        double amountToConvert = deficit > 0 ? deficit : (fiatAmount ?? 0.0);

        if (amountToConvert > 0) {
            // A. Ambil Harga & Validasi Aset
            double price = cryptoPrices[cryptoAsset.toUpperCase()] ?? 0.0;
            if (price == 0) throw Exception("Harga $cryptoAsset error.");
            
            // Hitung butuh berapa koin? (Rupiah / Harga)
            double cryptoToDeduct = amountToConvert / price;

            // B. Lock Crypto Wallet User
            final cryptoRes = await session.execute(
              Sql.named("SELECT id, balance FROM crypto_wallets WHERE user_id = @uid AND symbol = @sym FOR UPDATE"),
              parameters: {'uid': userId, 'sym': cryptoAsset}
            );
            if (cryptoRes.isEmpty) throw Exception("Wallet $cryptoAsset kosong.");
            
            final cryptoId = cryptoRes.first[0];
            final currentCrypto = double.parse(cryptoRes.first[1].toString());

            // Cek Saldo Koin
            if (currentCrypto < cryptoToDeduct) {
              throw Exception("Saldo $cryptoAsset Kurang. Butuh: $cryptoToDeduct $cryptoAsset");
            }

            // C. EKSEKUSI JUAL CRYPTO (Potong Koin)
            await session.execute(
              Sql.named('UPDATE crypto_wallets SET balance = balance - @amt::numeric WHERE id = @cid'),
              parameters: {'amt': cryptoToDeduct, 'cid': cryptoId}
            );

            // D. EKSEKUSI TAMBAH FIAT (Topup Virtual)
            await session.execute(
              Sql.named('UPDATE fiat_wallets SET balance = balance + @amt::numeric WHERE id = @fid'),
              parameters: {'amt': amountToConvert, 'fid': fiatId}
            );

            // E. UPDATE VARIABEL LOKAL
            // Saldo Variable diupdate: 0 + 100.000 = 100.000
            currentFiat += amountToConvert; 

            // F. Catat Log Konversi (IN)
            final metaConvert = jsonEncode({
              'pair': '$cryptoAsset/IDR',
              'rate': price,
              'action': 'AUTO_CONVERT',
              'description': 'Auto convert $amountToConvert IDR'
            });
            await session.execute(
              Sql.named('''
                INSERT INTO transactions (
                  user_id, wallet_id, wallet_type, amount, type, flow, status, metadata, created_at
                ) VALUES (
                  @uid, @fid, 'FIAT', @amt::numeric, 'EXCHANGE', 'IN', 'SUCCESS', @meta, NOW()
                )
              '''),
              parameters: {'uid': userId, 'fid': fiatId, 'amt': amountToConvert, 'meta': metaConvert}
            );
        }
      }

      // ===============================================================
      // 3. LOGIC PEMBAYARAN (Bayar Tagihan)
      // ===============================================================
      
      // Cek Saldo Total (Harusnya sekarang sudah cukup)
      if (currentFiat < amount) {
        throw Exception("Saldo Kurang. Total Saldo: $currentFiat, Tagihan: $amount");
      }

      // A. Potong Saldo Fiat User
      await session.execute(
        Sql.named('UPDATE fiat_wallets SET balance = balance - @amt::numeric WHERE id = @fid'),
        parameters: {'amt': amount, 'fid': fiatId}
      );

      // B. Upsert Merchant
      final merchantCheck = await session.execute(
        Sql.named('SELECT id FROM merchants WHERE id = @mid'),
        parameters: {'mid': merchantId}
      );
      if (merchantCheck.isEmpty) {
        await session.execute(
          Sql.named('INSERT INTO merchants (id, name, city) VALUES (@mid, @name, @city)'),
          parameters: {'mid': merchantId, 'name': merchantName ?? 'Merchant', 'city': 'Unknown'}
        );
      }

      // C. Catat Log Pembayaran (OUT)
      final metaPayment = jsonEncode({
        'merchant_id': merchantId,
        'merchant_name': merchantName ?? 'Unknown Merchant',
        'note': note ?? '',
        'description': 'Payment via Fiat'
      });

      await session.execute(
        Sql.named('''
          INSERT INTO transactions (
            user_id, wallet_id, wallet_type, amount, type, flow, status, metadata, created_at
          ) VALUES (
            @uid, @fid, 'FIAT', @amt::numeric, 'PAYMENT', 'OUT', 'SUCCESS', @meta, NOW()
          )
        '''),
        parameters: {'uid': userId, 'fid': fiatId, 'amt': amount, 'meta': metaPayment}
      );

      // 4. Return Data Sukses
      return {
        'status': 'SUCCESS',
        'message': 'Payment Berhasil',
        'data': {
            'transaction_ref': "TRX-${DateTime.now().millisecondsSinceEpoch}",
            'amount_paid': amount,
            'remaining_fiat_balance': currentFiat - amount
        }
      };
    });
  }

  // ====================================================================
  // 2. FUNGSI WITHDRAW
  // ====================================================================
  Future<Map<String, dynamic>> withdraw({
    required int userId,
    required double amount,
    required String bankName,
    required String accountNumber,
  }) async {
    return await _db.connection.runTx<Map<String, dynamic>>((session) async {
      final walletRes = await session.execute(
        Sql.named('SELECT id, balance FROM fiat_wallets WHERE user_id = @uid FOR UPDATE'),
        parameters: {'uid': userId},
      );

      if (walletRes.isEmpty) throw Exception("Wallet tidak ditemukan");
      final walletId = walletRes.first[0];
      final currentBalance = double.parse(walletRes.first[1].toString());

      if (currentBalance < amount) throw Exception('Saldo tidak cukup!');

      await session.execute(
        Sql.named('UPDATE fiat_wallets SET balance = balance - @amt::numeric WHERE id = @wid'),
        parameters: {'amt': amount, 'wid': walletId},
      );

      final metadata = jsonEncode({
        'bank_name': bankName,
        'account_number': accountNumber,
        'description': 'Withdrawal via API'
      });

      await session.execute(
        Sql.named('''
          INSERT INTO transactions (
            user_id, wallet_id, wallet_type, amount, type, flow, status, metadata, created_at
          ) VALUES (
            @uid, @wid, 'FIAT', @amt::numeric, 'WITHDRAWAL', 'OUT', 'SUCCESS', @meta, NOW()
          )
        '''),
        parameters: {'uid': userId, 'wid': walletId, 'amt': amount, 'meta': metadata},
      );

      return {
        "status": "SUCCESS",
        "message": "Penarikan Berhasil",
        "remaining_balance": currentBalance - amount,
        "detail": "Transfer ke $bankName"
      };
    });
  }

  // ====================================================================
  // 3. FUNGSI EXCHANGE (JUAL CRYPTO KE FIAT - Manual)
  // ====================================================================
  Future<Map<String, dynamic>> exchange({
    required int userId,
    required String symbol, 
    required double amount, 
  }) async {
    return await _db.connection.runTx<Map<String, dynamic>>((session) async {
      double pricePerCoin = cryptoPrices[symbol.toUpperCase()] ?? 0.0;
      if (pricePerCoin == 0) throw Exception("Aset $symbol tidak didukung.");

      double totalFiat = amount * pricePerCoin; 

      final cryptoRes = await session.execute(
        Sql.named("SELECT id, balance FROM crypto_wallets WHERE user_id = @uid AND symbol = @sym FOR UPDATE"),
        parameters: {'uid': userId, 'sym': symbol}
      );

      if (cryptoRes.isEmpty) throw Exception("Wallet $symbol tidak ditemukan.");
      final cryptoId = cryptoRes.first[0];
      final cryptoBalance = double.parse(cryptoRes.first[1].toString());

      if (cryptoBalance < amount) throw Exception("Saldo $symbol tidak cukup.");

      await session.execute(
        Sql.named('UPDATE crypto_wallets SET balance = balance - @amt::numeric WHERE id = @cid'),
        parameters: {'amt': amount, 'cid': cryptoId}
      );

      final fiatRes = await session.execute(
        Sql.named("SELECT id FROM fiat_wallets WHERE user_id = @uid FOR UPDATE"),
        parameters: {'uid': userId}
      );
      
      if (fiatRes.isEmpty) throw Exception("Wallet Fiat tidak ditemukan.");
      final fiatId = fiatRes.first[0];

      await session.execute(
        Sql.named('UPDATE fiat_wallets SET balance = balance + @amt::numeric WHERE id = @fid'),
        parameters: {'amt': totalFiat, 'fid': fiatId}
      );

      final String refId = "EXC-${DateTime.now().millisecondsSinceEpoch}";

      // Crypto Out
      final metaCrypto = jsonEncode({
        'pair': '${symbol.toUpperCase()}/IDR',
        'rate': pricePerCoin,
        'action': 'SELL',
        'ref_id': refId,
        'description': 'Sold $amount $symbol'
      });
      await session.execute(
        Sql.named('''
          INSERT INTO transactions (
            user_id, wallet_id, wallet_type, amount, type, flow, status, metadata, created_at
          ) VALUES (
            @uid, @cid, 'CRYPTO', @amt::numeric, 'EXCHANGE', 'OUT', 'SUCCESS', @meta, NOW()
          )
        '''),
        parameters: {'uid': userId, 'cid': cryptoId, 'amt': amount, 'meta': metaCrypto},
      );

      // Fiat In
      final metaFiat = jsonEncode({
        'pair': '${symbol.toUpperCase()}/IDR',
        'rate': pricePerCoin,
        'action': 'RECEIVE',
        'ref_id': refId,
        'description': 'Received IDR from selling $symbol'
      });
      await session.execute(
        Sql.named('''
          INSERT INTO transactions (
            user_id, wallet_id, wallet_type, amount, type, flow, status, metadata, created_at
          ) VALUES (
            @uid, @fid, 'FIAT', @fiatAmt::numeric, 'EXCHANGE', 'IN', 'SUCCESS', @meta, NOW()
          )
        '''),
        parameters: {'uid': userId, 'fid': fiatId, 'fiatAmt': totalFiat, 'meta': metaFiat},
      );

      return {
        "status": "SUCCESS",
        "message": "Berhasil menjual $amount $symbol",
        "received_idr": totalFiat,
        "new_crypto_balance": cryptoBalance - amount
      };
    });
  }

  // ====================================================================
  // 4. FUNGSI BUY (BELI CRYPTO PAKAI FIAT)
  // ====================================================================
  Future<Map<String, dynamic>> buyCrypto({
    required int userId,
    required String symbol, 
    required double fiatAmount, 
  }) async {
    return await _db.connection.runTx<Map<String, dynamic>>((session) async {
      
      double pricePerCoin = cryptoPrices[symbol.toUpperCase()] ?? 0.0;
      if (pricePerCoin == 0) throw Exception("Aset $symbol tidak didukung.");

      double cryptoReceived = fiatAmount / pricePerCoin; 

      // Cek Fiat
      final fiatRes = await session.execute(
        Sql.named("SELECT id, balance FROM fiat_wallets WHERE user_id = @uid FOR UPDATE"),
        parameters: {'uid': userId}
      );
      if (fiatRes.isEmpty) throw Exception("Wallet Fiat tidak ditemukan.");
      final fiatId = fiatRes.first[0];
      final currentFiat = double.parse(fiatRes.first[1].toString());

      if (currentFiat < fiatAmount) {
         throw Exception("Saldo Rupiah tidak cukup.");
      }

      await session.execute(
        Sql.named('UPDATE fiat_wallets SET balance = balance - @amt::numeric WHERE id = @fid'),
        parameters: {'amt': fiatAmount, 'fid': fiatId}
      );

      // Cek Crypto Wallet
      final cryptoRes = await session.execute(
        Sql.named("SELECT id FROM crypto_wallets WHERE user_id = @uid AND symbol = @sym FOR UPDATE"),
        parameters: {'uid': userId, 'sym': symbol}
      );

      int cryptoId;
      if (cryptoRes.isEmpty) {
        await session.execute(
           Sql.named("INSERT INTO crypto_wallets (user_id, symbol, balance) VALUES (@uid, @sym, 0)"),
           parameters: {'uid': userId, 'sym': symbol}
        );
        final newWallet = await session.execute(
           Sql.named("SELECT id FROM crypto_wallets WHERE user_id = @uid AND symbol = @sym"),
           parameters: {'uid': userId, 'sym': symbol}
        );
        cryptoId = newWallet.first[0] as int;
      } else {
        cryptoId = cryptoRes.first[0] as int;
      }

      await session.execute(
        Sql.named('UPDATE crypto_wallets SET balance = balance + @amt::numeric WHERE id = @cid'),
        parameters: {'amt': cryptoReceived, 'cid': cryptoId}
      );

      // Log Fiat Out
      final String refId = "BUY-${DateTime.now().millisecondsSinceEpoch}";
      final metaFiat = jsonEncode({
        'pair': '${symbol.toUpperCase()}/IDR',
        'rate': pricePerCoin,
        'action': 'BUY',
        'ref_id': refId,
        'description': 'Membeli $cryptoReceived $symbol'
      });
      await session.execute(
        Sql.named('''
          INSERT INTO transactions (
            user_id, wallet_id, wallet_type, amount, type, flow, status, metadata, created_at
          ) VALUES (
            @uid, @fid, 'FIAT', @amt::numeric, 'EXCHANGE', 'OUT', 'SUCCESS', @meta, NOW()
          )
        '''),
        parameters: {'uid': userId, 'fid': fiatId, 'amt': fiatAmount, 'meta': metaFiat},
      );

      // Log Crypto In
      final metaCrypto = jsonEncode({
        'pair': '${symbol.toUpperCase()}/IDR',
        'rate': pricePerCoin,
        'action': 'RECEIVE',
        'ref_id': refId,
        'description': 'Menerima $symbol dari Pembelian'
      });
      await session.execute(
        Sql.named('''
          INSERT INTO transactions (
            user_id, wallet_id, wallet_type, amount, type, flow, status, metadata, created_at
          ) VALUES (
            @uid, @cid, 'CRYPTO', @amt::numeric, 'EXCHANGE', 'IN', 'SUCCESS', @meta, NOW()
          )
        '''),
        parameters: {'uid': userId, 'cid': cryptoId, 'amt': cryptoReceived, 'meta': metaCrypto},
      );

      return {
        "status": "SUCCESS",
        "message": "Berhasil membeli $cryptoReceived $symbol",
        "spent_idr": fiatAmount,
        "new_crypto_balance": cryptoReceived
      };
    });
  }

  // ====================================================================
  // 5. FUNGSI GET HISTORY (SMART MAPPING)
  // ====================================================================
  Future<List<Map<String, dynamic>>> getHistory(int userId) async {
    try {
      final sql = '''
        SELECT * FROM (
            SELECT id::text, amount, type, wallet_type, status, created_at, metadata
            FROM transactions 
            WHERE user_id = @uid
            UNION ALL
            SELECT id::text, amount, 'PAYMENT', 'FIAT', status, created_at, 
            json_build_object('merchant_name', description, 'note', note, 'is_legacy', true)::jsonb 
            FROM payments WHERE user_id = @uid
            UNION ALL
            SELECT id::text, amount, 'WITHDRAWAL', 'FIAT', status, created_at, 
            json_build_object('bank_name', 'Bank Lain', 'account_number', '-', 'note', 'Legacy Withdrawal', 'is_legacy', true)::jsonb
            FROM withdrawals WHERE user_id = @uid
        ) as combined_history
        ORDER BY created_at DESC;
      ''';

      final result = await _db.connection.execute(
        Sql.named(sql),
        parameters: {'uid': userId}, 
      );

      return result.map((row) {
        final id = row[0].toString();
        final double amount = double.tryParse(row[1].toString()) ?? 0.0;
        final type = row[2].toString(); 
        final walletType = row[3]?.toString() ?? 'FIAT';
        final status = row[4]?.toString() ?? 'PENDING';
        final dateRaw = row[5] as DateTime;

        Map<String, dynamic> meta = {};
        final rawMeta = row[6];
        if (rawMeta != null) {
          if (rawMeta is String) {
            try { meta = jsonDecode(rawMeta) as Map<String, dynamic>; } catch (_) {}
          } else if (rawMeta is Map) {
            meta = Map<String, dynamic>.from(rawMeta);
          }
        }

        String title = "Transaksi";
        String description = "-";
        String note = meta['note']?.toString() ?? '-';

        if (type == 'PAYMENT') {
          title = meta['merchant_name']?.toString() ?? 'Merchant Payment';
          description = "Payment via $walletType";
          if (meta['is_split'] == true) description += " (Split)";
        } else if (type == 'WITHDRAWAL') {
          title = "Withdraw / Transfer";
          if (meta['is_legacy'] == true) {
             description = "Riwayat Lama";
          } else {
             description = "${meta['bank_name']?.toString() ?? '-'} - ${meta['account_number']?.toString() ?? '-'}";
          }
        } else if (type == 'TOPUP') {
          title = "Top Up";
          description = meta['provider']?.toString() ?? 'System';
          
        } else if (type == 'EXCHANGE') {
          final pair = meta['pair']?.toString() ?? '';
          
          if (meta['action'] == 'SELL') {
             title = "Jual Crypto";
             description = "Jual ${row[1]} ke IDR"; 
          } else if (meta['action'] == 'BUY') {
             title = "Beli Crypto";
             description = meta['description']?.toString() ?? "Beli $pair";
          } else {
             title = "Exchange";
             description = "Terima IDR dari $pair";
          }
        }

        return {
          'id': id,
          'amount': amount,
          'status': status,
          'type': type,
          'date': "${dateRaw.day}/${dateRaw.month}/${dateRaw.year} ${dateRaw.hour.toString().padLeft(2,'0')}:${dateRaw.minute.toString().padLeft(2,'0')}",
          'title': title,
          'description': description,
          'note': note,
          'source': walletType,
        };
      }).toList();
      
    } catch (e) {
      print("ERROR GET HISTORY: $e");
      throw Exception("Gagal memuat riwayat: $e");
    }
  }
}