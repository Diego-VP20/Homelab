#!/usr/bin/env bash
# Build a patched pve-qemu for the homelab lab VM (VM 620).
#
# Runs in a Debian 13 (trixie) container / CI runner — NOT on the Proxmox host, and NOT in the
# repo's own cloud thread (git is blocked there; the host only ever `apt install`s the result).
#
# Produces: pve-qemu-kvm_<UPSTREAM>+homelab1_amd64.deb (and the usual siblings) in ../out/.
#
# Usage:  build-pve-qemu.sh <upstream-version>   e.g. build-pve-qemu.sh 11.1.3-4
set -euo pipefail

UPSTREAM="${1:?usage: build-pve-qemu.sh <upstream-version, e.g. 11.1.3-4>}"
SUFFIX="+homelab1"
HERE="$(cd "$(dirname "$0")" && pwd)"
PATCH="$HERE/0001-homelab-stealth.patch"
WORK="$(mktemp -d)"
OUT="$HERE/out"; mkdir -p "$OUT"

echo "::group::apt sources + build deps"
export DEBIAN_FRONTEND=noninteractive
# Proxmox no-subscription + the devel source repo that carries pve-qemu source.
install -d /etc/apt/keyrings
# Bootstrap tools + the Proxmox signing key BEFORE adding the Proxmox repo.
# (Adding the repo first and apt-get update-ing fails on the unsigned repo,
#  because proxmox-archive-keyring only lives inside that same repo.)
apt-get update
apt-get install -y --no-install-recommends ca-certificates curl gnupg
curl -fsSL https://enterprise.proxmox.com/debian/proxmox-release-trixie.gpg \
    -o /usr/share/keyrings/proxmox-archive-keyring.gpg
cat >/etc/apt/sources.list.d/proxmox.sources <<'EOF'
Types: deb deb-src
URIs: http://download.proxmox.com/debian/pve
Suites: trixie
Components: pve-no-subscription
Signed-By: /usr/share/keyrings/proxmox-archive-keyring.gpg
EOF
apt-get update
apt-get install -y --no-install-recommends \
    git build-essential devscripts equivs quilt dpkg-dev fakeroot
echo "::endgroup::"

echo "::group::fetch pve-qemu source $UPSTREAM"
cd "$WORK"
# Prefer the matching source package; fall back to the git tag if the version is in the archive.
if apt-get source "pve-qemu-kvm=$UPSTREAM"; then
    SRCDIR="$(find . -maxdepth 1 -type d -name 'pve-qemu*' | head -n1)"
else
    echo "source $UPSTREAM not in archive; cloning git tag"
    # Diagnostic: surface WHY the clone fails (stderr is otherwise swallowed by the runner).
    if ! git clone https://git.proxmox.com/git/pve-qemu.git 2> >(tee /tmp/clone.err >&2); then
        echo "=== git clone FAILED, captured stderr: ==="
        cat /tmp/clone.err 2>/dev/null || true
        echo "=== connectivity probe (HTTPS to git.proxmox.com): ==="
        curl -sS -o /dev/null -w 'http=%{http_code} time=%{time_total}s\n' --max-time 20 \
            "https://git.proxmox.com/git/pve-qemu.git/info/refs?service=git-upload-pack" 2>&1 || echo "curl probe failed"
        exit 3
    fi
    SRCDIR="$WORK/pve-qemu"
    cd "$SRCDIR"
    # Proxmox's tag scheme isn't fixed, so find the tag that embeds this version
    # (e.g. pve-qemu-kvm_11.1.3-4, debian/11.1.3-4, v11.1.3-4, 11.1.3-4). Fall back
    # to the upstream qemu base (11.1.3) if the full debian revision isn't tagged.
    BASE="${UPSTREAM%-*}"
    TAG="$(git tag -l | grep -F "$UPSTREAM" | sort -V | tail -n1)"
    [ -z "$TAG" ] && TAG="$(git tag -l | grep -F "$BASE" | sort -V | tail -n1)"
    if [ -z "$TAG" ]; then
        echo "FATAL: no tag matches $UPSTREAM or $BASE. Available tags:"; git tag -l | sort -V | tail -n 40; exit 3
    fi
    echo "using tag: $TAG"
    git checkout "$TAG"
    git submodule update --init --recursive
    cd "$WORK"
fi
cd "$SRCDIR"
echo "::endgroup::"

echo "::group::apply homelab patch"
# Add our patch to the Proxmox patch series (same channel Proxmox uses to patch the qemu submodule).
test -f "$PATCH"
cp "$PATCH" debian/patches/
if [ -f debian/patches/series ]; then
    grep -qxF "$(basename "$PATCH")" debian/patches/series || echo "$(basename "$PATCH")" >> debian/patches/series
else
    echo "$(basename "$PATCH")" > debian/patches/series
fi
# Dry-run the patch against the submodule so we FAIL LOUDLY and early if it no longer applies.
if [ -d qemu ]; then
    ( cd qemu && git apply --check "../$PATCH" ) || {
        echo "FATAL: homelab patch does not apply cleanly to qemu $UPSTREAM"; exit 4; }
fi
echo "::endgroup::"

echo "::group::changelog bump"
EMAIL="homelab@dvpdev.me" DEBFULLNAME="Homelab CI" \
  dch -v "${UPSTREAM}${SUFFIX}" -D trixie \
  "Homelab: add fw_cfg-gated anti-detection patch for the lab analysis VM (off by default)."
echo "::endgroup::"

echo "::group::install build-deps"
mk-build-deps -ir -t "apt-get -y --no-install-recommends" debian/control
echo "::endgroup::"

echo "::group::build"
# No signing; binary packages only.
dpkg-buildpackage -b -us -uc
echo "::endgroup::"

cp "$WORK"/*.deb "$OUT"/ 2>/dev/null || cp "$(dirname "$SRCDIR")"/*.deb "$OUT"/
echo "Built:"; ls -1 "$OUT"/*.deb
