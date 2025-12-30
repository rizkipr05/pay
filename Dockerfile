# Stage 1: Build
FROM dart:stable AS build

WORKDIR /app

# 1. Copy file konfigurasi dependency dulu
COPY pubspec.yaml ./
# Copy pubspec.lock jika ada (tapi nanti kita hapus biar aman)
COPY pubspec.lock* ./

# 2. HAPUS pubspec.lock bawaan laptop
# Ini langkah krusial agar server mendownload ulang versi Linux yang cocok
RUN rm -f pubspec.lock

# 3. Download dependencies (Fresh Install)
RUN dart pub get

# 4. Copy seluruh kodingan project
COPY . .

# 5. Pastikan dependency offline tersedia (Safety measure)
RUN dart pub get --offline

# 6. Install Dart Frog CLI & Lakukan Build
RUN dart pub global activate dart_frog_cli
RUN dart pub global run dart_frog_cli:dart_frog build

# 7. Masuk ke folder hasil build dan install dependencies-nya
# (Dart Frog menghasilkan project baru di folder /build, ini juga butuh pub get)
WORKDIR /app/build
RUN dart pub get

# --- Stage 2: Runtime (Menjalankan Aplikasi) ---
FROM dart:stable

WORKDIR /app

# Copy hasil build yang sudah matang dari Stage 1
COPY --from=build /app/build /app

# Setting Port
ENV PORT=8080
EXPOSE 8080

# Jalankan Server
CMD ["dart", "bin/server.dart"]