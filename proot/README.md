# proot-rs

A separate program that runs the Linux inside Atölye on Android without root. Atölye starts it as its own process.
Atölye's code is MIT; this folder is **GPL-3.0-or-later** ([LICENSE](LICENSE)).

- Origin: the `proot/` folder of https://github.com/localdesktop/localdesktop, commit `66713c9cfe4749a73b289d036cdc66d62b8c1299`.
- Our changes are marked with `Atölye:` in the code (a fast file path, file ownership).
- Build: `proot/derle.sh` → `uygulama/android/app/src/main/jniLibs/arm64-v8a/`. Test: `proot/dene/dene.sh`.
