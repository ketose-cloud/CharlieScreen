#!/bin/bash
# CharlieScreen – bauen, signieren, nach „Programme“ installieren und starten (macOS).
# Doppelklick im Finder oder im Terminal: ./scripts/install-macos.command
#
# Ablauf (wie bei WaterLevel): neuesten Stand holen -> Werkzeuge prüfen -> bauen -> signieren
# -> laufende App beenden -> nach /Applications kopieren -> starten.
# Braucht nur die Xcode Command Line Tools (kein Xcode, kein Homebrew).

set -u
cd "$(dirname "$0")/.." || exit 1
ROOT="$PWD"
BUNDLE_ID="de.macbookmike.charliescreen"
CERT_NAME="CharlieScreen Local Signing"
say()  { printf '\n\033[1;36m== %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33m!! %s\033[0m\n' "$*"; }
fail() { printf '\033[1;31mFEHLER: %s\033[0m\nDetails im Log: %s\n' "$*" "$ROOT/install-macos.log"; read -r -p "Enter zum Schliessen " _; exit 1; }

# ---------------------------------------------------------------------------------------------
say "0/6  Neueste Version holen"
if command -v git >/dev/null 2>&1 && [ -d "$ROOT/.git" ] && [ "${CS_PULLED:-0}" != "1" ]; then
    BRANCH="$(git -C "$ROOT" rev-parse --abbrev-ref HEAD 2>/dev/null)"
    gitq() { GIT_TERMINAL_PROMPT=0 GIT_ASKPASS=/usr/bin/true git -C "$ROOT" -c credential.interactive=never "$@"; }
    if gitq fetch --quiet origin "$BRANCH" 2>/dev/null; then
        LOCAL="$(git -C "$ROOT" rev-parse HEAD)"
        REMOTE="$(git -C "$ROOT" rev-parse "origin/$BRANCH" 2>/dev/null || true)"
        if [ -z "$REMOTE" ] || [ "$LOCAL" = "$REMOTE" ]; then
            echo "Schon aktuell."
        elif [ -n "$(git -C "$ROOT" status --porcelain --untracked-files=no)" ]; then
            warn "Lokale Änderungen gefunden – nicht automatisch aktualisiert (GitHub Desktop: 'Pull origin')."
        elif gitq merge --ff-only --quiet "origin/$BRANCH"; then
            echo "Aktualisiert auf: $(git -C "$ROOT" log -1 --format='%h %s')"
            CS_PULLED=1 exec "$ROOT/scripts/install-macos.command"
        else
            warn "Aktualisieren ging nicht – baue den lokalen Stand."
        fi
    else
        echo "Kein Abgleich mit GitHub möglich – baue den lokalen Stand."
    fi
    echo "Branch: $BRANCH   Stand: $(git -C "$ROOT" log -1 --format='%h %s (%cd)' --date=short)"
fi

exec > >(tee "$ROOT/install-macos.log") 2>&1
VERSION="$(tr -d '[:space:]' < "$ROOT/VERSION")"
echo "CharlieScreen $VERSION – Installation $(date)"

# ---------------------------------------------------------------------------------------------
say "1/6  Werkzeuge prüfen"
xcode-select -p >/dev/null 2>&1 || { xcode-select --install; fail "Xcode Command Line Tools werden installiert – danach das Skript erneut starten."; }
command -v swift >/dev/null 2>&1 || fail "swift fehlt (Xcode Command Line Tools neu installieren: xcode-select --install)"
echo "$(swift --version 2>&1 | head -1)"
echo "macOS $(sw_vers -productVersion), $(uname -m)"

# ---------------------------------------------------------------------------------------------
say "2/6  Bauen"
BUILD="$ROOT/build"
"$ROOT/scripts/make-app.sh" "$BUILD" "$(uname -m)" || fail "Build fehlgeschlagen"
APP_BUILT="$BUILD/CharlieScreen.app"

# ---------------------------------------------------------------------------------------------
say "3/6  Signieren"
# Damit macOS die Bildschirmaufnahme-Erlaubnis nach Updates behält, braucht die App bei jedem Build
# dieselbe Signatur. Reihenfolge: eigenes Apple-Zertifikat -> lokales Zertifikat (wird einmalig
# angelegt) -> ad hoc (dann muss die Erlaubnis nach jedem Update neu gesetzt werden).
IDENTITY=""
APPLE_ID_CERT="$(security find-identity -v -p codesigning 2>/dev/null | grep -E '"(Developer ID Application|Apple Development)' | head -1 | sed -E 's/.*"(.*)"/\1/')"
if [ -n "$APPLE_ID_CERT" ]; then
    IDENTITY="$APPLE_ID_CERT"
else
    if ! security find-certificate -c "$CERT_NAME" >/dev/null 2>&1; then
        echo "Lege einmalig ein lokales Signier-Zertifikat an ($CERT_NAME) ..."
        TMPC="$(mktemp -d)"
        cat > "$TMPC/cfg" <<EOF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $CERT_NAME
[ext]
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
basicConstraints = critical, CA:false
EOF
        # /usr/bin/openssl (LibreSSL): sein .p12-Format versteht der Schlüsselbund – das von OpenSSL 3 nicht
        if /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -keyout "$TMPC/key.pem" -out "$TMPC/cert.pem" \
               -days 3650 -config "$TMPC/cfg" >/dev/null 2>&1 \
           && /usr/bin/openssl pkcs12 -export -inkey "$TMPC/key.pem" -in "$TMPC/cert.pem" -out "$TMPC/id.p12" \
               -passout pass:charliescreen -name "$CERT_NAME" >/dev/null 2>&1 \
           && security import "$TMPC/id.p12" -k "$HOME/Library/Keychains/login.keychain-db" -P charliescreen \
               -T /usr/bin/codesign >/dev/null 2>&1; then
            echo "Zertifikat angelegt. Fragt macOS gleich nach dem Schlüsselbund: „Immer erlauben“ klicken."
        else
            warn "Lokales Zertifikat ging nicht – signiere ad hoc."
        fi
        rm -rf "$TMPC"
    fi
    security find-certificate -c "$CERT_NAME" >/dev/null 2>&1 && IDENTITY="$CERT_NAME"
fi

SIGNED_WITH="ad hoc"
if [ -n "$IDENTITY" ] && codesign --force --sign "$IDENTITY" "$APP_BUILT" 2>/dev/null; then
    SIGNED_WITH="$IDENTITY"
else
    [ -n "$IDENTITY" ] && warn "Signieren mit „$IDENTITY“ ging nicht – signiere ad hoc."
    codesign --force --sign - "$APP_BUILT" || fail "Signieren fehlgeschlagen"
fi
codesign --verify --strict --verbose=1 "$APP_BUILT" || fail "Signatur ungültig"
echo "Signiert mit: $SIGNED_WITH"

# ---------------------------------------------------------------------------------------------
say "4/6  Laufende App beenden"
osascript -e "tell application id \"$BUNDLE_ID\" to quit" >/dev/null 2>&1 || true
sleep 1
pkill -x CharlieScreen 2>/dev/null || true

# ---------------------------------------------------------------------------------------------
say "5/6  Installieren"
TARGET_DIR="/Applications"
[ -w "$TARGET_DIR" ] || TARGET_DIR="$HOME/Applications"
mkdir -p "$TARGET_DIR"
TARGET="$TARGET_DIR/CharlieScreen.app"
HAD_OLD=0; [ -d "$TARGET" ] && HAD_OLD=1
rm -rf "$TARGET"
ditto "$APP_BUILT" "$TARGET" || fail "Kopieren nach $TARGET_DIR fehlgeschlagen"
xattr -cr "$TARGET" 2>/dev/null || true
echo "Installiert: $TARGET"

if [ "$SIGNED_WITH" = "ad hoc" ] && [ $HAD_OLD -eq 1 ]; then
    # ad hoc = neue Signatur bei jedem Build: alte Erlaubnis zurücksetzen, sonst steht sie auf „an“, wirkt aber nicht
    tccutil reset ScreenCapture "$BUNDLE_ID" >/dev/null 2>&1 || true
    warn "Bildschirmaufnahme bitte gleich neu erlauben (ad-hoc-Signatur)."
fi

# ---------------------------------------------------------------------------------------------
say "6/6  Starten"
open "$TARGET"
echo
echo "Fertig. CharlieScreen sitzt oben rechts in der Menüleiste (Kreis-Symbol)."
echo "⌥⌘R = Ausschnitt wählen / Aufnahme stoppen."
echo "Beim ersten Mal: Systemeinstellungen › Datenschutz & Sicherheit › Bildschirm- & Systemaudioaufnahme › CharlieScreen einschalten,"
echo "dann CharlieScreen einmal beenden (Menü › Beenden) und neu öffnen."
