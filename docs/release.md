# Release process

The project is not yet published. Choose a GitHub organization/account and confirm the name and registry namespaces are available. Confirm MIT attribution and upstream license/source distribution arrangements (NOTICE.md). Enable private security reports and branch protection.

1. Run the CI workflow on both native architectures. Review Trivy findings, integration logs and Docker image size.
2. Build again with `--pull --no-cache` if dependencies changed; re-run tests on the exact candidate images.
3. Record the base image digest and installed packages, SBOM, provenance and corresponding source availability. Publish these alongside the release as applicable.
4. Create a version tag `v0.1.0` only after acceptance. The manual release workflow requires an explicit compliance/validation confirmation and builds/pushes a tagged manifest to GHCR. It does NOT prove that a new build is the same artifact tested in CI; verify and test that exact release digest before promoting it as stable.
5. Docker Hub is optional, not configured. Do not publish `latest` or claim stable support before verification. Configure signatures (Cosign) and registry permissions before wider distribution.

Native CI targets: linux/amd64 and linux/arm64. Other architectures are possible with Alpine but not supported until tested. No Debian variants. No registry credentials are stored in the repository.
