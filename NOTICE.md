# NOTICE

## Upstream attribution

- `native/lvguo-core/` — vendored from https://github.com/Amor5207/lvguo-core (GPL-3.0)
  - Local modification: `core/Cargo.toml` crate-type is `staticlib` for iOS linking.
  - `Cargo.lock` is pruned to the core crate only (upstream's lock covers the whole workspace).
  - Upstream project: 绿果（红果短剧）跨端短剧核心引擎, © lvguo-core contributors, GPL-3.0.

This project links lvguo-core and is therefore licensed GPL-3.0 (see ./LICENSE).

## Design reference

- The UI follows the look and interaction of [HGTV](https://github.com/pan8664716/HGTV) (phone layout, neumorphic material, warm-white selection state).
  HGTV is closed source and ships APKs only; **no code, assets, name or icon from HGTV is used here**. Everything under `ios/` is written from scratch against public screenshots and its public README.

## Bundled fixtures

- `ios/Resources/Fixtures/` holds responses captured from the live core on 2026-11-29 and sanitized (no login or session credentials). It only carries public catalog metadata used for offline UI checks and parser tests.
