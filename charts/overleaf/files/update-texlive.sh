#!/bin/bash
# Installs and updates TeX Live on the shared volume mounted at /usr/local/texlive.
#
# Layout of the volume:
#   <year>/            TeX Live installation (bin/, texmf-dist/, texmf-var/, ...)
#   current -> <year>  what Overleaf uses (PATH=/usr/local/texlive/current/bin/x86_64-linux:...)
#   texmf-local/       site-local additions (TEXMFLOCAL)
#   fonts.conf         fontconfig config for XeTeX (FONTCONFIG_FILE), cache in fontconfig-cache/
#
# Runs:
#   - no complete installation of the repository's release year -> fresh install into <year>,
#     then switch `current` atomically and delete older years (handles the yearly TeX Live release)
#   - otherwise -> tlmgr update --self --all (also installs packages newly added to installed collections)
# Idempotent and safe to run concurrently (flock); a failed install is retried from scratch next run.
set -euo pipefail
umask 022

ROOT=/usr/local/texlive
ARCH=x86_64-linux
SCHEME="${TEXLIVE_SCHEME:-scheme-full}"
EXTRA="${TEXLIVE_EXTRA_PACKAGES:-}"

log() { echo "[$(date -u +%FT%TZ)] $*"; }

mkdir -p "$ROOT" "$ROOT/texmf-local"
exec 9>"$ROOT/.lock"
if ! flock -n 9; then
  log "another update is running - nothing to do"
  exit 0
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"

# mirror.ctan.org redirects every request to a random mirror; pin one for the whole run so the
# installer, its checksum and the package database come from the same place.
REPO=$(curl -fsSL --retry 3 -o /dev/null -w '%{url_effective}' "${TEXLIVE_REPOSITORY%/}/")
REPO="${REPO%/}"
log "repository: $REPO"

curl -fsSL --retry 3 -O "$REPO/install-tl-unx.tar.gz" -O "$REPO/install-tl-unx.tar.gz.sha512"
sha512sum -c install-tl-unx.tar.gz.sha512
mkdir install-tl
tar -xzf install-tl-unx.tar.gz -C install-tl --strip-components=1
YEAR=$(sed -n 's/.*version \([0-9]\{4\}\).*/\1/p' install-tl/release-texlive.txt | head -n1)
[ -n "$YEAR" ] || { log "cannot determine the TeX Live release year"; exit 1; }

CURRENT=""
[ -L "$ROOT/current" ] && CURRENT=$(readlink "$ROOT/current")
log "repository release: $YEAR, installed: ${CURRENT:-none}"

if [ -n "$CURRENT" ] && [ "$CURRENT" -gt "$YEAR" ]; then
  log "mirror is older than the installed release - skipping"
  exit 0
fi

TLMGR="$ROOT/$YEAR/bin/$ARCH/tlmgr"
if [ ! -f "$ROOT/$YEAR/.complete" ]; then
  log "installing TeX Live $YEAR ($SCHEME) into $ROOT/$YEAR - this takes a while"
  rm -rf "${ROOT:?}/$YEAR"
  cat > profile <<EOF
selected_scheme $SCHEME
TEXDIR $ROOT/$YEAR
TEXMFLOCAL $ROOT/texmf-local
TEXMFSYSCONFIG $ROOT/$YEAR/texmf-config
TEXMFSYSVAR $ROOT/$YEAR/texmf-var
TEXMFHOME ~/texmf
TEXMFCONFIG ~/.texlive$YEAR/texmf-config
TEXMFVAR ~/.texlive$YEAR/texmf-var
binary_$ARCH 1
instopt_adjustpath 0
instopt_adjustrepo 0
tlpdbopt_autobackup 0
tlpdbopt_install_docfiles 0
tlpdbopt_install_srcfiles 0
EOF
  ./install-tl/install-tl -profile profile -repository "$REPO"
  # shellcheck disable=SC2086
  [ -z "$EXTRA" ] || "$TLMGR" --repository "$REPO" install $EXTRA
  touch "$ROOT/$YEAR/.complete"
else
  log "updating TeX Live $YEAR"
  "$TLMGR" --repository "$REPO" update --self
  "$TLMGR" --repository "$REPO" update --all
  # No-op when present; picks up a changed scheme or new extra packages.
  # shellcheck disable=SC2086
  "$TLMGR" --repository "$REPO" install "$SCHEME" $EXTRA
fi

BIN="$ROOT/$YEAR/bin/$ARCH"

# Fonts: fontconfig (XeTeX font lookup by name) and the luaotfload name database (LuaLaTeX),
# both generated here because Overleaf mounts the volume read-only.
cat > "$ROOT/.fonts.conf.tmp" <<EOF
<?xml version="1.0"?>
<!DOCTYPE fontconfig SYSTEM "urn:fontconfig:fonts.dtd">
<fontconfig>
  <cachedir>$ROOT/fontconfig-cache</cachedir>
  <include ignore_missing="yes">/etc/fonts/fonts.conf</include>
  <dir>$ROOT/current/texmf-dist/fonts/opentype</dir>
  <dir>$ROOT/current/texmf-dist/fonts/truetype</dir>
  <dir>$ROOT/texmf-local/fonts/opentype</dir>
  <dir>$ROOT/texmf-local/fonts/truetype</dir>
</fontconfig>
EOF
mv -f "$ROOT/.fonts.conf.tmp" "$ROOT/fonts.conf"

# Switch before building the font caches: fonts.conf points at current/.
if [ "$CURRENT" != "$YEAR" ]; then
  ln -sfn "$YEAR" "$ROOT/.current.tmp"
  mv -Tf "$ROOT/.current.tmp" "$ROOT/current"
  log "switched current -> $YEAR"
fi

if command -v fc-cache >/dev/null 2>&1 || { apt-get update -qq && apt-get install -y -qq --no-install-recommends fontconfig >/dev/null; }; then
  rm -rf "$ROOT/fontconfig-cache"
  FONTCONFIG_FILE="$ROOT/fonts.conf" fc-cache -f && log "fontconfig cache updated"
else
  log "WARNING: fontconfig not available - XeTeX will scan fonts without a cache"
fi
TEXMFVAR="$ROOT/$YEAR/texmf-var" "$BIN/luaotfload-tool" --update --force >/dev/null 2>&1 \
  && log "luaotfload font database updated" || log "WARNING: luaotfload-tool failed"

for d in "$ROOT"/[0-9][0-9][0-9][0-9]; do
  [ -d "$d" ] && [ "${d##*/}" != "$YEAR" ] || continue
  log "removing old release $d"
  rm -rf "$d"
done

log "done: $("$BIN/tex" --version | head -n1), $("$TLMGR" info --only-installed --data name | wc -l) packages"
