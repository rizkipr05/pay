# 1. Gunakan Image Dart Resmi
FROM dart:stable AS build

# 2. Set folder kerja di dalam server
WORKDIR /app

# 3. Copy semua file codingan kamu ke server
COPY . .

# 4. Install Dependencies
RUN dart pub get

# 5. Install Dart Frog CLI & Build Project
# (Ini langkah mengubah kodingan mentah jadi server siap pakai)
RUN dart pub global activate dart_frog_cli
RUN dart pub global run dart_frog_cli:dart_frog build

# 6. Masuk ke folder hasil build dan install dependencies-nya
WORKDIR /app/build
RUN dart pub get

# --- Stage 2: Menjalankan Server ---
FROM dart:stable

WORKDIR /app

# Copy hasil build yang sudah jadi tadi
COPY --from=build /app/build /app

# Beri tahu Railway kita pakai port 8080
EXPOSE 8080

# Perintah untuk menyalakan server
CMD ["dart", "bin/server.dart"]