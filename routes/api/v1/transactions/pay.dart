// routes/api/v1/transactions/pay.dart
import 'dart:async';
import 'dart:io';
import 'package:dart_frog/dart_frog.dart';
import 'package:postgres/postgres.dart';
import '../../../../lib/database/postgres_client.dart'; // <--- Pastikan Import ini ada

// --- KONFIGURASI DUMMY KURS ---
const double ETH_PRICE_IDR = 30000000.0; // 1 ETH = Rp 30 Juta

Future<Response> onRequest(RequestContext context) async {
  if (context.request.method != HttpMethod.post) {
    return Response(statusCode: HttpStatus.methodNotAllowed);
  }

  // PERBAIKAN 1: Ambil koneksi dari PostgresClient (sesuai middleware kita)
  final connection = context.read<PostgresClient>().connection;

  try {
    final body = await context.request.json();
    
    // PERBAIKAN 2: Parsing ID User
    // Kita ubah jadi String dulu, baru dipaksa jadi int agar aman
    final int userId = int.parse(body['userId'].toString()); 

    final int merchantId = int.parse(body['merchantId'].toString());
    final double amountToPay = double.parse(body['amount'].toString()); 
    
    // PERBAIKAN 3: Parsing Note
    // Gunakan ?.toString() untuk jaga-jaga kalau null
    final String note = body['note']?.toString() ?? ''; 

    String paymentSource = "FIAT"; 
    String autoConvertMessage = "";

    // --- MULAI TRANSAKSI DATABASE ---
    await connection.runTx((ctx) async {
      
      // 1. CEK MERCHANT
      final checkMerchant = await ctx.execute(
        Sql.named('SELECT id FROM merchants WHERE id = @mid'),
        parameters: {'mid': merchantId},
      );
      if (checkMerchant.isEmpty) {
        await ctx.execute(
          Sql.named('INSERT INTO merchants (id, name, city) VALUES (@mid, @name, @city)'),
          parameters: {'mid': merchantId, 'name': 'Merchant $merchantId', 'city': 'Unknown'},
        );
      }

      // 2. CEK SALDO FIAT USER
      final fiatCheck = await ctx.execute(
        Sql.named('SELECT id, balance FROM fiat_wallets WHERE user_id = @uid'),
        parameters: {'uid': userId},
      );

      if (fiatCheck.isEmpty) throw Exception('Fiat Wallet tidak ditemukan!');
      
      final walletId = fiatCheck.first[0];
      // Pastikan parsing balance aman
      final rawBalance = fiatCheck.first[1];
      double currentFiatBalance = (rawBalance is num) 
          ? rawBalance.toDouble() 
          : double.parse(rawBalance.toString());

      // 3. LOGIKA SMART BALANCE (AUTO CONVERT)
      if (currentFiatBalance < amountToPay) {
        
        double shortage = amountToPay - currentFiatBalance; 
        
        print("Saldo Fiat Kurang Rp $shortage. Mencari Crypto...");

        // A. Cek Saldo Crypto (ETH)
        final cryptoCheck = await ctx.execute(
          Sql.named("SELECT id, balance FROM crypto_wallets WHERE user_id = @uid AND symbol = 'ETH'"),
          parameters: {'uid': userId},
        );

        if (cryptoCheck.isEmpty) {
          throw Exception('Saldo Fiat Kurang & Tidak punya Aset Crypto!');
        }

        final cryptoWalletId = cryptoCheck.first[0];
        
        final rawEth = cryptoCheck.first[1];
        double currentEthBalance = (rawEth is num) 
          ? rawEth.toDouble() 
          : double.parse(rawEth.toString());

        // B. Hitung Nilai ETH User dalam Rupiah
        double ethValueInIdr = currentEthBalance * ETH_PRICE_IDR;

        // C. Cek Cukup?
        if (ethValueInIdr < shortage) {
           throw Exception('Saldo Total (Fiat + Crypto) Masih Tidak Cukup!');
        }

        // D. LAKUKAN KONVERSI
        double ethToSell = shortage / ETH_PRICE_IDR;

        // Kurangi ETH
        await ctx.execute(
          Sql.named('UPDATE crypto_wallets SET balance = balance - @sell WHERE id = @cid'),
          parameters: {'sell': ethToSell, 'cid': cryptoWalletId},
        );

        // Tambah FIAT
        await ctx.execute(
          Sql.named('UPDATE fiat_wallets SET balance = balance + @topup WHERE id = @wid'),
          parameters: {'topup': shortage, 'wid': walletId},
        );

        currentFiatBalance += shortage; 
        paymentSource = "HYBRID (FIAT + ETH)";
        autoConvertMessage = "Auto-converted ${ethToSell.toStringAsFixed(6)} ETH";
        
        print("Auto-Convert Sukses! Menjual $ethToSell ETH");
      }

      // 4. PEMBAYARAN FINAL
      await ctx.execute(
        Sql.named('UPDATE fiat_wallets SET balance = balance - @amt WHERE id = @wid'),
        parameters: {
          'amt': amountToPay,
          'wid': walletId,
        },
      );

      // 5. CATAT HISTORY
      await ctx.execute(
        Sql.named('INSERT INTO payments (user_id, merchant_id, amount, note, status, created_at) VALUES (@uid, @mid, @amt, @note, @stat, NOW())'),
        parameters: {
          'uid': userId,
          'mid': merchantId,
          'amt': amountToPay,
          'note': "$note | Source: $paymentSource. $autoConvertMessage",
          'stat': 'SUCCESS'
        },
      );
    });

    return Response.json(body: {
      'message': 'Payment Success',
      'source': paymentSource,
      'amount_paid': amountToPay,
      'info': autoConvertMessage
    });

  } catch (e) {
    print("Error Payment: $e");
    return Response.json(
      statusCode: 400,
      body: {'message': e.toString().replaceAll('Exception: ', '')},
    );
  }
}