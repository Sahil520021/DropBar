# Publish DropBar on GitHub

The public distribution channel is [GitHub Releases](https://github.com/Sahil520021/DropBar/releases). The [workflow](../../.github/workflows/release.yml) uses standard hosted runners and the repository token. No Apple account, work credentials or separately configured token is required.

1. Pull requests to main run tests, create a universal DMG and verify its contents without publishing. Each push to main repeats validation and publishes only after success. Use the PR process for every change, including documentation.
2. The release version is 0.1.N. N is the first-parent commit count minus two, excluding the license baseline and starting the first release at zero. The bundle build number is N + 1. Keep main history intact. Rerunning the same commit retains its version.
3. The macOS job builds both CPU slices, ad-hoc signs the bundle, creates a compressed image, mounts it read-only and verifies both architectures, signature, version, license and Applications link. The publish job alone gets contents write access. It checks the checksum, uploads both files to a draft and publishes against the tested commit.
4. For a failed run, inspect the failure before rerunning that job. A retry can finish a matching draft. Keep published files immutable. If validation fails due to code, fix forward through a new PR. For a faulty published release, revert the offending changes through a new PR to publish a corrected version. Never repoint the old tag.
5. After merge verify the workflow for that SHA, the release tag and the public download. Run the checksum check and inspect the downloaded DMG. Verify Gatekeeper separately from signature integrity. Do not claim notarization.
