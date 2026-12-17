#!/bin/sh
set -eu
umask 077
repo=$(CDPATH='' cd -- "$(dirname "$0")/../.." && pwd -P)
out=${1:?output directory required (must not already exist)}
mkdir -p "$(dirname "$out")"
mkdir "$out"
mkdir "$out/raw"
fetch() {
    curl --fail --silent --show-error --location --proto '=https' --proto-redir '=https' \
        --connect-timeout 10 --max-time 60 --retry 2 --output "$2" "$1"
}
server=$(awk -F= '/^ARG ALPINE_VERSION=/ {print $2; exit}' "$repo/Dockerfile")
client=$(awk '$1=="FROM" && $2 ~ /^alpine:/ {sub(/^alpine:/,"",$2); print $2; exit}' "$repo/clients/openssh-client/Dockerfile")
fetch https://alpinelinux.org/releases.json "$out/raw/releases.json"
server_branch=${server%%@*}; server_branch=v${server_branch%.*}
client_branch=${client%%@*}; client_branch=v${client_branch%.*}
jq -er --arg server "$server_branch" --arg client "$client_branch" '
    [.latest_stable, $server, $client] | unique[]
    | if type=="string" and test("^v[0-9]+\\.[0-9]+$") then . else error("Invalid Alpine branch metadata") end
' "$out/raw/releases.json" > "$out/branches.txt"
fetch https://cdn.openbsd.org/pub/OpenBSD/OpenSSH/portable/ "$out/raw/openssh.html"
fetch https://download.samba.org/pub/rsync/ "$out/raw/rsync.html"
fetch https://busybox.net/downloads/ "$out/raw/busybox.html"
fetch https://openssl-library.org/source/ "$out/raw/openssl.html"
: > "$out/packages.tsv"
while IFS= read -r branch; do
    for arch in x86_64 aarch64; do
        fetch "https://dl-cdn.alpinelinux.org/alpine/$branch/main/$arch/APKINDEX.tar.gz" "$out/raw/$branch-$arch.tar.gz"
        tar -xOzf "$out/raw/$branch-$arch.tar.gz" APKINDEX > "$out/raw/$branch-$arch.index"
        awk -v branch="$branch" -v arch="$arch" '
            BEGIN {RS=""; FS="\n"}
            {name=""; version=""; for(i=1;i<=NF;i++) {
                if(substr($i,1,2)=="P:") name=substr($i,3)
                if(substr($i,1,2)=="V:") version=substr($i,3)
            }
            if(name=="openssh-server" || name=="rsync" || name=="busybox" || name=="openssl")
                printf "%s\t%s\t%s\t%s\n", branch, arch, name, version}
        ' "$out/raw/$branch-$arch.index" >> "$out/packages.tsv"
    done
done < "$out/branches.txt"
jq -ne --arg checked_at "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" --arg server "$server" --arg client "$client" \
    --slurpfile alpine "$out/raw/releases.json" --rawfile openssh "$out/raw/openssh.html" \
    --rawfile rsync "$out/raw/rsync.html" --rawfile busybox "$out/raw/busybox.html" \
    --rawfile openssl "$out/raw/openssl.html" --rawfile packages "$out/packages.tsv" \
    -f "$repo/tools/maintenance/update-report.jq" > "$out/report.json.tmp"
jq -r '
    ["# Weekly dependency watch", "", "Checked: " + .checked_at, "",
     "## Alpine bases", "", "| Source | Pinned base | Latest in branch | Latest stable |", "| --- | --- | --- | --- |",
     (.alpine as $a | $a.pins | to_entries[] | "| \(.key) | \(.value.version) | \(.value.latest_in_branch) | \($a.latest_stable) |"), "",
     (if .alpine.update_available then "**A newer Alpine release is available for review.**" else "No newer Alpine release found." end), "",
     "The pin is the starting image; apk upgrade can already advance its installed patch version. Existing containers do not update themselves.", "",
     "## Critical components", "", "| Component / APK | Branch | Architecture | Available APK | Latest upstream release |",
     "| --- | --- | --- | --- | --- |",
     (.components[] as $c | $c.packages[] | "| \($c.component) / \($c.package) | \(.branch) | \(.architecture) | \(.version) | \($c.upstream.version) |"), "",
     "Upstream version differences are not evidence of vulnerabilities: Alpine can backport fixes or maintain a supported release branch. This is a version inventory, not a CVE audit or a deployed-image inventory.", "",
     "No source update, issue, pull request, image publication or deployment is performed.", "",
     "## Sources", "", "- [Alpine releases](https://alpinelinux.org/releases.json)",
     (.components[] | "- [\(.component)](\(.upstream.source))"), "",
     "APK versions come from the official Alpine main indexes for each listed branch and architecture."] | .[]
' "$out/report.json.tmp" > "$out/report.md.tmp"
mv "$out/report.json.tmp" "$out/report.json"
mv "$out/report.md.tmp" "$out/report.md"
printf 'Report: %s/report.md\n' "$out"
