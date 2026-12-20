# VynBox release verification

Compare each downloaded file with the SHA-256 digest on its release page.

- Android releases use a dedicated signing job. The job checks the signing certificate, package name, version and alignment.
- Windows builds do not currently carry an Authenticode signature.
- macOS builds are signed ad hoc and are not notarized.
- The iPhone and iPad IPA is unsigned. Both the application and the tunnel extension require signing. See the [Apple guide](docs/APPLE.md).
- OpenWrt packages are provided for manual installation. See the [installation guide](INSTALL.md).
