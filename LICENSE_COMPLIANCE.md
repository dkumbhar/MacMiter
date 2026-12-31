# License and publication checklist

## Current license

- Original application source and documentation: **MIT**, as set out in `LICENSE`.
- Original icon designs and the artwork variants: **CC0-1.0**, as set out in `Resources/ARTWORK-LICENSE.md`. The icon generator is application source tooling under MIT.
- The owner confirmed authority to relicense the entire codebase. The MIT license applies to the approved source snapshot. Prior local GPL-3.0-only grants are not rewritten or revoked by this publication.

## Before importing code or assets

- Record the canonical URL, pinned commit, exact file, SPDX identifier, provenance, attribution and any other conditions.
- Check dependencies, generated files, binaries, icons and fonts. Do not infer file-level terms from a repository badge.
- Preserve all upstream notices, and do not apply MIT to third-party material unless the applicable license grant permits it. A reference-only review is not approval to copy.
- Stop and ask for review if the terms are unknown or incompatible. Keep [the dependency inventory](OPEN_SOURCE_DEPENDENCIES.md) and [the notices](THIRD_PARTY_NOTICES.md) accurate when any material is added.

## Before binary distribution

- Include the complete MIT copyright and permission notice, third-party notices, and the CC0 artwork dedication in the distributed bundle.
- Tag the tested source; record the binary-to-source version mapping and retain the reproducible build instructions. This is project practice, distinct from MIT's notice requirements.
- Do not bundle fonts, system icon artwork or third-party code without a reviewed grant.
- Follow the [binary release gates](docs/RELEASE.md), including manual acceptance, review, signing and notarization. The owner approved publishing source, not uploading the ad-hoc development app.
