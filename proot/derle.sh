#!/bin/bash
# proot-rs'i (Local Desktop, GPL-3.0) telefona göre derleyip uygulamaya koyar. NDK ve Rust gerekir. rustup yoksa
# (Arch'ın rust paketi) Android kitaplığı, RUST_KAYNAK'taki rust-src'den (aynı sürüm) derlenir.
set -euo pipefail
K="$(cd "$(dirname "$0")" && pwd)"
NDK="${ANDROID_NDK_HOME:-$(ls -d "$HOME"/Android/Sdk/ndk/* | sort -V | tail -1)}"
H=aarch64-linux-android
export CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER="$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin/${H}29-clang"
EK=()
if [ ! -d "$(rustc --print sysroot)/lib/rustlib/$H" ]; then
  export RUSTC_BOOTSTRAP=1 __CARGO_TESTS_ONLY_SRC_ROOT="${RUST_KAYNAK:?rust-src klasörünü ver}"
  EK=(-Zbuild-std=std,panic_abort)
fi
# Derleyenin klasör yolları programda kalmasın
export RUSTFLAGS="${RUSTFLAGS:-} --remap-path-prefix=$HOME=/home/derleme"
cd "$K"
cargo build --release --locked --target $H --jobs 4 "${EK[@]}"
C="$K/../uygulama/android/app/src/main/jniLibs/arm64-v8a"; mkdir -p "$C"
install -m 755 target/$H/release/proot-rs "$C/libproot_rs.so"
install -m 755 target/$H/release/proot-rs-loader "$C/libproot_rs_loader.so"
file "$C"/*.so
