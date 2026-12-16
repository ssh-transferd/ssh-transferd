# Third-party components and redistribution

The MIT license covers only this project's own scripts, configuration and documentation. The repository does not vendor atmoz/sftp source. Images contain upstream Alpine, BusyBox, musl, OpenSSH, rsync and libraries, each under their respective licenses. The complete package list and license metadata must be captured for each published build. Copying binaries into a jail does not alter their licenses.

Before distributing images publicly, ensure the applicable license notices and corresponding source obligations are fulfilled (including GPL-covered rsync and BusyBox). Merely pointing to an upstream project or attaching an SBOM may not satisfy these obligations. Record exact package versions, source packages/patches and build instructions and provide compliant source access with each release. The archive is source code only and does not contain upstream binaries. The release workflow is intentionally manual pending these checks. Review the project copyright attribution before publishing.

## Required release source record

Keep a separate record for each server/client image digest and target architecture.
Capture the installed APK inventory including version, origin, architecture and
license; include packages inherited from the base image and libraries copied into
jails. An image's project MIT label does not describe every bundled component.

For every applicable component, retain the exact upstream source tarballs, Alpine
patches and APKBUILD/build support files matching the distributed package revision.
Record the aports commit, source checksums, build configuration and instructions
needed to build/install the component, together with required copyright and license
notices. Do not substitute today's aports branch for an older package revision.
Deduplicate identical source archives across architectures only after verifying
that their sources and architecture-specific build material match.

The proposed project procedure is to publish a reviewed corresponding-source archive
alongside the binary release,
with checksums and a manifest mapping image digests and APK versions to its
contents. Keep source access available for recipients of existing images; deleting
a moving image alias does not remove obligations for distributed copies. An SBOM,
a GitHub archive of this project's scripts, or links to upstream homepages alone
are not the corresponding-source archive.

The [0.3.0 source record](docs/releases/0.3.0/source-record.json) maps all installed
packages from the published server/client AMD64/ARM64 images to exact Alpine
origins, recipe commits and source URLs/checksums. A local collection archive has
been prepared; it has not been published automatically. Keep these source access
directions with image releases and attach the reviewed archive when publishing
the corresponding GitHub release. Apply the actual licenses shipped with each
component; collection/checksum verification is an engineering record, not a legal
determination or proof of a successful package rebuild.

An archive hosted by this project is a proposed operational choice, not the only
possible licensing mechanism. For example, [GPLv3 section 6(d)](https://www.gnu.org/licenses/gpl-3.0.txt)
allows corresponding source on another server with equivalent copying facilities,
clear directions next to the object code and continued responsibility for its
availability. Verify the applicable license version and conditions before relying
on third-party hosting; an unverified upstream homepage link is insufficient.
Bundling separate GPL programs does not by itself relicense this project's own
independent MIT scripts.

## Verified rsync and BusyBox sources for 0.3.0

The published server/client use rsync `3.5.2-r1` and BusyBox `1.37.0-r32`.
Their installed package metadata identifies these exact Alpine recipes:

| Origin  | Exact Alpine source recipe and patches                                                                                      | Upstream source archive                                                |
| ------- | --------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------- |
| rsync   | [aports c14aaef](https://gitlab.alpinelinux.org/alpine/aports/-/tree/c14aaef773a9d3657c429490f68fceaf0a8a94fb/main/rsync)   | [rsync 3.5.2](https://download.samba.org/pub/rsync/rsync-3.5.2.tar.gz) |
| BusyBox | [aports b52cea3](https://gitlab.alpinelinux.org/alpine/aports/-/tree/b52cea3aa8201f39769a614bd1a3d422eafc8a1c/main/busybox) | [BusyBox 1.37.0](https://busybox.net/downloads/busybox-1.37.0.tar.bz2) |

On 2026-12-16, both upstream archives and the 83 additional patch/configuration
files listed in those recipes were retrieved and verified against their recorded
SHA-512 checksums. The recipes were not executed, and the packages were not rebuilt.
These are exact source references, not moving branch links. Alpine provides the
recipes/patches and the upstream projects provide the release archives. Continue
to verify access and provide clear source directions alongside distributed images;
using a distributor's packages does not automatically transfer our redistribution
responsibilities to that distributor. Other bundled packages retain their own
obligations; verification of these two origins is not a blanket compliance claim
for the entire image.

## Complete published-image collection — 2026-12-16

The checked [source record](docs/releases/0.3.0/source-record.json) covers four
inventories: server AMD64/ARM64 (28 APKs each) and client AMD64/ARM64 (31 APKs each).
Package names, versions, origins and aports commits match across architectures for
each image. AMD64 inventory extraction on the local ARM64 host used emulation;
this is metadata extraction, not a new native AMD64 functional test.

All 173 checksum-listed files across 22 origins were retrieved and SHA-512
verified, together with the complete recipe directory archives at the recorded
commits. This includes inherited libraries and packages beyond rsync and BusyBox.
The source-less `alpine-base` recipe was manually checked: it generates release
text files directly. Source URLs in the JSON record provide exact directions;
retain access to sources and required notices for recipients of distributed images.

Prepared local assets are named `ssh-transferd-0.3.0-sources.tar.gz`,
`ssh-transferd-0.3.0-review-evidence.tar.gz` and `SHA256SUMS`. The source collection
includes upstream archives, Alpine recipe directories, source/checksum records
and the project's own 0.3.0 source. The evidence archive includes public SBOMs,
provenances, inventories, scan summaries and local security results; it excludes
temporary credentials and command logs. Review and attach these assets manually;
local preparation is not publication.

For a later release, inspect its exact platform manifests and APK database rather
than assuming these 0.3.0 records still match. Reuse an origin's sources only when
its version and commit match; collect and verify changes. Keep the project's source
for the actual release tag alongside the component sources. Preserve all applicable
copyright/license notices in source collections. No upstream source has been
copied into this repository's MIT implementation.
