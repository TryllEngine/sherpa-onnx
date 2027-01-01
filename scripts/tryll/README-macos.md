# Build the macOS arm64 package by hand

Use this when the `build-macos-arm64` job of `.github/workflows/tryll-release.yaml`
cannot run (GitHub had no hosted Mac runner for the v2.0.3 releases).

The script does the same steps as the CI job. If any check fails, it stops.
Use the script exactly as written: do not copy its steps into another folder.
It also checks what a hand build can get wrong:
- the sherpa library may only have the `@loader_path` rpath;
- it may not contain local paths such as `/Users/<you>/...` (the script maps
  the checkout path away with `-ffile-prefix-map`);
- the tarball may not contain macOS `._*` files.

## What this branch is

Upstream master at `56450b58e` (2027-01-02), 2.0.4 plus TinyASR support, which no
upstream release has yet. Tryll adds only its release workflow and this folder; the
v2.0.3 branch's ONNX Runtime pin and Windows `/MD` fix are no longer needed.

Never replace an asset that tryll-mono pins: a rebuild needs a new tag. Use step 0
only for an asset that nothing pins yet.

0. Delete a bad asset that nothing pins yet:

   ```bash
   gh release delete-asset v2.0.4-tryll.1 \
     sherpa-onnx-v2.0.4-tryll.1-osx-arm64-shared.tar.bz2 \
     --repo TryllEngine/sherpa-onnx --yes
   ```

## What you need

- An Apple Silicon Mac (arm64). The package targets macOS 14 or newer.
- Xcode command line tools, `cmake` (3.15 or newer), `git`, `curl`.
- `gh` (GitHub CLI), logged in with write access to `TryllEngine/sherpa-onnx`.
  You need it only for step 4.

## Steps

1. Get the sources.

   ```bash
   git clone https://github.com/TryllEngine/sherpa-onnx.git ~/sherpa-onnx-tryll
   cd ~/sherpa-onnx-tryll
   git fetch origin --tags
   git checkout tryll/v2.0.4
   ```

   The branch is the `v2.0.4-tryll.1` tag plus only `scripts/tryll/`. The
   script checks this.

2. Build.

   ```bash
   scripts/tryll/tryll-build-macos-arm64.sh v2.0.4-tryll.1
   ```

   Run it as shown, not with `sh` or `zsh`.

   It downloads Microsoft's ONNX Runtime 1.32.0 and checks its SHA-256.
   It builds, runs the eSpeak licence gate, and checks the dylibs:
   - both are arm64 only;
   - both have `minos` 14.0 or lower;
   - the C API loads only system libraries and `@rpath/libonnxruntime.1.32.0.dylib`;
   - the C API has an `@loader_path` rpath.

   A full build takes a few minutes.

3. Check the output. In the repo root you now have:
   - `sherpa-onnx-v2.0.4-tryll.1-osx-arm64-shared.tar.bz2`
   - `sherpa-onnx-v2.0.4-tryll.1-osx-arm64-shared.tar.bz2.sha256`

   The tarball holds `lib/libsherpa-onnx-c-api.dylib`,
   `lib/libonnxruntime.1.32.0.dylib`, `include/sherpa-onnx/...`, `LICENSE` and
   `licenses/onnxruntime-*`.
   Check that the list has no `._*` entries:

   ```bash
   tar tjvf sherpa-onnx-v2.0.4-tryll.1-osx-arm64-shared.tar.bz2
   ```

4. Upload the tarball to the release. Upload it only once: tryll-mono pins it by
   SHA-256. Never replace an uploaded asset; for a rebuild, use a new tag.

   ```bash
   gh release upload v2.0.4-tryll.1 \
     sherpa-onnx-v2.0.4-tryll.1-osx-arm64-shared.tar.bz2 \
     --repo TryllEngine/sherpa-onnx
   ```

   Do not pass `--clobber`.

5. Check the upload. Download the asset again and check it against the `.sha256`
   file. It must print `...: OK`.

   ```bash
   mkdir -p /tmp/tryll-check && rm -f /tmp/tryll-check/*
   gh release download v2.0.4-tryll.1 --repo TryllEngine/sherpa-onnx \
     --pattern 'sherpa-onnx-v2.0.4-tryll.1-osx-arm64-shared.tar.bz2' --dir /tmp/tryll-check
   (cd /tmp/tryll-check && shasum -a 256 -c "$OLDPWD/sherpa-onnx-v2.0.4-tryll.1-osx-arm64-shared.tar.bz2.sha256")
   ```

## Then, in tryll-mono

Follow `docs/dev/how-to-update-dependencies.md`, "macOS artefacts".
