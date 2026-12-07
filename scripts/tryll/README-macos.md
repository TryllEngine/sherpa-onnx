# Build the macOS arm64 package by hand

Use this when the `build-macos-arm64` job of `.github/workflows/tryll-release.yaml`
cannot run. For `v2.0.3-tryll.1` and `v2.0.3-tryll.2`, GitHub never gave the job
a hosted Mac runner ("capacity constraints"; three attempts on 2026-12-03). Both
releases have their Windows packages. The macOS package is missing.

The script does the same steps as the CI job. If any check fails, it stops.
Use the script exactly as written: do not copy its steps into another folder.
It also checks what a hand build can get wrong:
- the sherpa library may only have the `@loader_path` rpath;
- it may not contain local paths such as `/Users/<you>/...` (the script maps
  the checkout path away with `-ffile-prefix-map`);
- the tarball may not contain macOS `._*` files.

## Status (2026-12-07): done

`v2.0.3-tryll.2` has its macOS asset (sha256
`f4015ce9d4698a3810104a78c59e26caa5dca70b03fea1fc0805090b79587da7`), built with this
script and pinned in tryll-mono. Never replace it now: a rebuild needs a new tag.

The first hand-built asset (sha256 `f5de9d88...`) was not made with this script.
It had an rpath to an agent temp folder, the builder's `/Users/<name>/...` source
paths and `._*` files; it was deleted before anything pinned it, with step 0
below. Use step 0 only for an asset that nothing pins yet.

0. Delete a bad asset that nothing pins yet:

   ```bash
   gh release delete-asset v2.0.3-tryll.2 \
     sherpa-onnx-v2.0.3-tryll.2-osx-arm64-shared.tar.bz2 \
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
   git checkout tryll/v2.0.3
   ```

   The branch is the `v2.0.3-tryll.2` tag plus only `scripts/tryll/`. The
   script checks this.

2. Build.

   ```bash
   scripts/tryll/tryll-build-macos-arm64.sh v2.0.3-tryll.2
   ```

   Run it as shown, not with `sh` or `zsh`.

   It downloads Microsoft's ONNX Runtime 1.24.4 from NuGet and checks its SHA-512.
   It builds, runs the eSpeak licence gate, and checks the dylibs:
   - both are arm64 only;
   - both have `minos` 14.0 or lower;
   - the C API loads only system libraries and `@rpath/libonnxruntime.1.24.4.dylib`;
   - the C API has an `@loader_path` rpath.

   A full build takes about 10-20 minutes.

3. Check the output. In the repo root you now have:
   - `sherpa-onnx-v2.0.3-tryll.2-osx-arm64-shared.tar.bz2`
   - `sherpa-onnx-v2.0.3-tryll.2-osx-arm64-shared.tar.bz2.sha256`

   The tarball holds `lib/libsherpa-onnx-c-api.dylib`,
   `lib/libonnxruntime.1.24.4.dylib`, `include/sherpa-onnx/...`, `LICENSE` and
   `licenses/onnxruntime-*`. That is the same layout as `v1.13.2-tryll.2`.
   Check that the list has no `._*` entries:

   ```bash
   tar tjvf sherpa-onnx-v2.0.3-tryll.2-osx-arm64-shared.tar.bz2
   ```

4. Upload the tarball to the release. Upload it only once: tryll-mono pins it by
   SHA-256. Never replace an uploaded asset; for a rebuild, use a new tag.

   ```bash
   gh release upload v2.0.3-tryll.2 \
     sherpa-onnx-v2.0.3-tryll.2-osx-arm64-shared.tar.bz2 \
     --repo TryllEngine/sherpa-onnx
   ```

   Do not pass `--clobber`.

5. Check the upload. Download the asset again and check it against the `.sha256`
   file. It must print `...: OK`.

   ```bash
   mkdir -p /tmp/tryll-check && rm -f /tmp/tryll-check/*
   gh release download v2.0.3-tryll.2 --repo TryllEngine/sherpa-onnx \
     --pattern 'sherpa-onnx-v2.0.3-tryll.2-osx-arm64-shared.tar.bz2' --dir /tmp/tryll-check
   (cd /tmp/tryll-check && shasum -a 256 -c "$OLDPWD/sherpa-onnx-v2.0.3-tryll.2-osx-arm64-shared.tar.bz2.sha256")
   ```

## Then, in tryll-mono (branch `sherpa-onnx-v2.0.3`)

In `tryll/cmake/TryllDependencyVersions.json`, move both Sherpa pins to
`v2.0.3-tryll.2`, so that one tag serves both platforms.

- `sherpa_onnx`: Windows. Update `tag`, `cpu.url`, `cpu.filename`, `cpu.sha256`
  and `cpu.extracted_dir_name`. Update `cuda.url`, `cuda.filename` and
  `cuda.extracted_dir_name` too (that entry stays `rejected`). The Windows CPU
  SHA-256 of `v2.0.3-tryll.2` is
  `75fbc0754fa26f92ada299b78445e9f97f874b87911d39a876765a63595f7a42`.
- `platforms.macos-arm64.sherpa_onnx`: macOS. Update `tag`, `cpu.url`,
  `cpu.filename`, `cpu.sha256` (from step 5) and `cpu.extracted_dir_name`.
- Keep every ONNX Runtime value at 1.24.4.

Then:

1. Run `python ci/scripts/test_dependency_manifest.py`.
2. Build with the `macos` preset, and run the speech tests (STT, TTS, VAD).
3. Next to `tryll_server`, check:
   - `libsherpa-onnx-c-api.dylib` and `libonnxruntime.1.24.4.dylib` are there;
   - the unversioned `libonnxruntime.dylib` is not;
   - the server log shows `[ORT] ... runtime_version='1.24.4' expected='1.24.4'`.
