# Open-source dependency inventory

| Scope | What is used |
|---|---|
| Application and Swift tests | **No external Swift Package Manager dependencies.** The targets in [`Package.swift`](Package.swift) use MacMiter’s own code and Apple SDK modules. |
| Bundled application | **No vendored third-party code, frameworks, or artwork.** See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). |
| Local build and packaging | Xcode, Swift and macOS utilities. These tools are needed to build, not bundled with the app. |
| Hosted CI only | [`actions/checkout`](https://github.com/actions/checkout) (MIT), pinned by commit SHA in [the CI workflow](.github/workflows/ci.yml). This checks out the source for testing and is not a dependency of the app or the local build. |

## Before adding a dependency or asset

Record what will ship, its upstream URL and pinned version or commit, the exact files or packages used, and their license and notices. Check transitive dependencies and asset rights. Keep required notices with the source and any distribution. Do not import material whose provenance or terms are unclear. See [LICENSE_COMPLIANCE.md](LICENSE_COMPLIANCE.md).
