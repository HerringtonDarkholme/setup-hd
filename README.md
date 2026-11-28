# setup-hd

Install a prebuilt [hd](https://github.com/HerringtonDarkholme/hd-lang)
release on GitHub Actions. The composite action has no JavaScript bundle.
It downloads an archive, verifies SHA256SUMS, and adds `hd` to PATH.

```yaml
steps:
  - uses: actions/checkout@v5
  - uses: HerringtonDarkholme/setup-hd@v1
    with:
      version: latest
      node: false
  - run: hd --version
  - run: hd hello.hd
```

For reproducible stage0 tools, pin an exact compiler release:

```yaml
- uses: HerringtonDarkholme/setup-hd@v1
  with:
    version: v0.0.4
    node: true
- run: hd test
```

`node: true` uses actions/setup-node with `.node-version` from the verified
release archive. There is no nightly channel. An exact tag must be `vX.Y.Z`;
`latest` resolves GitHub's latest published version release to its exact tag.

| Input | Default | Meaning |
| --- | --- | --- |
| `version` | `latest` | Latest published release or an exact `vX.Y.Z` tag. |
| `node` | `false` | Also install the release's Node version for `hd test`. |

| Output | Meaning |
| --- | --- |
| `hd-version` | The resolved release tag, such as `v0.0.4`. |
| `cache-hit` | `true` if that exact version and target archive was restored. |

Linux and macOS support x86_64 and arm64; Windows supports x86_64 MSVC.
The hd release workflow tests all five archives on native runners.

The cache key contains the resolved tag and target. A cache hit avoids
network asset downloads. Every install, including a hit, verifies the
cached archive against SHA256SUMS and extracts from those verified bytes.
The action does not compile hd or invoke Cargo. Its own CI installs the
latest release on Linux, macOS and Windows, runs `hd --version` and a
hello-world program, then checks an exact-version cache hit and reports
its elapsed seconds. It also tests `node: true`.

The `v1` action tag tracks compatible action updates. Pin the action's
commit SHA as well as the compiler version when both must be immutable.
