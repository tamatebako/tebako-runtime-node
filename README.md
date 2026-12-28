# tebako-runtime-node

Node.js (official prebuilt distributions) as a tebako **runtime** — the
hermetic `node` engine: the release ships the pair per platform, the
tebako-owned wrapper exe (`tebako-runtime-launcher`, the process entry
point) plus the env image (`.tfs`, mounted — never extracted).

- **kind:** runtime (`engine: node`, `implementation: node`)
- **upstream:** Node.js from nodejs.org, repacked — no compilation. Two
  LTS language lines ship as flavors of the one official distribution:
  `official` pins the v24 line (24.24.0, LTS Krypton) and `official26`
  the v26 line (26.15.1, LTS Lithium). Both carry
  `implementation: node`; the release-tag mapping distinguishes them by
  `language_version` (24 vs 26). The v26 dist drops the `corepack` shim
  that the v24 flavor still declares (`entrypoints` is per-flavor: the
  v26 surface is `node`, `npm`, `npx`). The linux-musl legs of both lines come
  from unofficial-builds.nodejs.org (the docker-node provenance;
  nodejs.org ships no musl build for the pinned assets) and carry that
  origin in their manifest's provenance keys — resolution picks them by
  triplet, never by selector.
- **artifacts:** `tebako-runtime-<tebako-line>-<implementation>-<version>-<platform>[.exe]`
  + `.tfs` + `.sha256` sidecars + `<stem>.manifest.json` release shards
  (+ a detached `.asc` per served name on signing-enabled lines), and
  this registry (`tpkg-registry.yaml`) on the repo's default branch
- **visibility:** the locked default order — preload on POSIX (node is a
  dynamic interpreter, with the link-unit preload shim granted), the
  exec cache on windows (the payload root is declared `home`, so the
  whole tree materializes there)

The artifact name carries the distribution segment
([tebako#716](https://github.com/tamatebako/tebako/issues/716)): new
publishes spell
`tebako-runtime-<tebako-line>-<implementation>-<version>-<platform>`,
where `<implementation>` is the distribution identity (`node` for both
LTS-line flavors; the version in the stem separates the lines, and a
future distribution variant slots its own segment in through its flavor
block). Releases already published keep
the segment-less spelling
(`tebako-runtime-<tebako-line>-<version>-<platform>`) forever: they are
immutable and sha256-pinned in this registry, and re-running an old tag
composes that ref's own names, self-consistently. Tooling that reads
artifact names (the registry mirror, the release gem) accepts both
spellings.

Consumers' app payloads declare
`runtime_requirement: {engine: node, constraint: ">= 24"}` on their
entrypoints; the dispatcher resolves the newest compatible cached
runtime (or downloads + verifies it from this repo's release index) —
the v26 line (`26.15.1`) satisfies `>= 24`, while `>= 24, < 26` stays
on the v24 line. Payloads with native addons (`.node` binaries) pin the
ABI line instead — `~> 137` on the v24 line (`NODE_MODULE_VERSION`
137) and `~> 147` on the v26 line (`NODE_MODULE_VERSION` 147; `~> 127`
on v22) — so a wrong-line resolution is a named error, never a
segfault. Keeping both lines in every release preserves existing v24
consumers while adding the newest LTS line.

> The dispatch surface for a runtime's OWN entries
> (`tebako run node:node`, shimmed `node`) is PLANNED product-side.
> Until it lands the dist tree's commands are declared in the runtime
> manifest's additive entrypoints list (the registry carries no
> entrypoints on kind: runtime) and the interpreter answers the spec 17
> wire directly (`--tebako-entry node …` on the wrapper exe).

Platform coverage follows the tebako launcher's: macOS (arm64, x86_64),
linux (gnu + musl, x86_64 + arm64), windows (x86_64 + arm64 — upstream's
win-arm64 dist, official since the v20 line, paired with the product's
windows-ucrt-arm64 launcher).

## The macOS dyld plane (tebako#1117)

The hardened runtime strips `DYLD_INSERT_LIBRARIES` at exec on macOS 14
when the EXEC TARGET's own signature lacks
`com.apple.security.cs.allow-dyld-environment-variables` (the
tebako-runtime-r#5 class). This shape has two targets and is covered at
both, without any grant in the wrapper's own profile
(`tools/runtime.entitlements`):

- The **wrapper** (tebako-signed): its boot-head self-insert fires on
  macOS, but the wrapper only mounts, materializes the interpreter's
  load closure, and execs — nothing in its process consumes the
  interpose dylib, so a stripped insertion is the product's designed
  loud fallback, never a boot failure (the same product wrapper runs
  green on darwin-23 in the openjdk line with no entitlements at all).
- The **interpreter** (upstream's bytes, byte-identical): node IS a
  preload-tier runtime — its core IO (the dist tree, the payload's
  modules) rides the shim — and the insertion survives macOS 14
  because UPSTREAM's signature carries the grant: verified on the
  published v2.8.75 pair — `bin/node` is hardened-signed by the Node.js
  Foundation (HX7739G8FX) carrying
  `com.apple.security.cs.allow-dyld-environment-variables` (plus
  allow-jit, allow-unsigned-executable-memory,
  disable-library-validation) — and the published pair boots green on
  darwin-23 (macOS 14.1.1 arm64): `node-boot-ok v24.22.2` with an
  in-image read served through the shim.

The grant question reopens only if upstream ever ships a macOS binary
without the grant (a staging-time `codesign -d --entitlements`
assertion on the interpreter is the named future guard) — never for
the wrapper's own profile under this shape.

## Release shape

Release tags follow spec 13 §4a: `v<tebako-line>` for the line's first
release, or `v<tebako-line>-<N>` (`N` digits ≥ 2) for a later release on
the same line — the tag IS the tebako line the pair builds against, and
the serial rides the tag only (never the pin, asset stem, or store id).
A release-monitor bump merged to main mints the next tag on its line
(tag-on-merge) and publishes through the tag-push build; a tools-pin
roll changes the line's tooling and mints no tag.

On a tag, each build leg **publishes and signs in-leg**: the leg that
built a pair uploads only the write-once names it owns (the wrapper exe,
the `.tfs` env image, both `.sha256` sidecars, the
`<stem>.manifest.json` shard) and — when `TEBAKO_RELEASE_SIGNING_ENABLED`
is armed — signs every one of those served names itself (no-fold rule:
nothing is ever "covered by" another artifact's signature; the shard
declares each artifact's `{keyid, asc}` block from the
`TEBAKO_RELEASE_SIGNING_KEYID` repo variable). No shared mutable file
exists, so all legs publish concurrently with zero rendezvous.
Each shard's additive `capabilities` array (spec 13 §2a, tebako#1347) is
computed for the leg: `jit` (V8), `musl` on the musl legs, and
`windows_signed` when the sign gate armed Authenticode (spec 34 §4).

There is **no monolithic `manifest.json` / `SHA256SUMS.txt` release
asset**: both are derivable conveniences, computed consumer-side from
the shards + the asset listing (`tebako-pkg release-index`). The release
notes are written once at release creation (by whichever leg wins the
create race) and never rewritten. Every asset name is write-once: a
re-run skips digest-matching names and loudly keeps differing ones — a
bad published artifact is remedied by `status: withdrawn` in the
registry plus the next patch line, never by delete-and-replace.

The single `release` job then keeps only the two whole-matrix duties:

1. **Audit** (`tools/audit_release.rb`, read-only) — the expected
   (flavor × platform) matrix, derived from the workflow's own build
   matrix × `Tebakofile`'s pins, must be a subset of the release
   listing; on signing-enabled lines every served name's `.asc` is
   required, and the retired monoliths are refused.
2. **Registry** (`tools/registry_update.rb`) — renders
   `tpkg-registry.yaml` from the release's shards (never from
   templates) and lands it on `main` by bot PR. The merge preserves
   existing versions' rows and any `status: withdrawn` marks;
   `default:` tracks the newest non-withdrawn version.

Tooling specs live in `spec/` and run in the lint workflow. The release
sign pass is the tebako-release gem's (tamatebako/tebako-release-tooling,
pinned at Tebakofile's `tools.release_tooling`) — its coverage lives
with the gem.
