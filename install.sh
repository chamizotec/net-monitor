#!/usr/bin/env bash
#
# install.sh — instalação completa do NetMonitor
#
# 1. Verifica o Homebrew.
# 2. Instala/atualiza o speedtest CLI da Ookla (tap teamookla/speedtest).
# 3. Compila o app (swift build -c release) e monta o bundle NetMonitor.app.
# 4. Assina (codesign ad-hoc), copia para /Applications e abre o app.

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PACKAGE_DIR="$REPO_DIR/NetMonitor"
APP_NAME="NetMonitor"
APP_DEST="/Applications/$APP_NAME.app"

info()  { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
error() { printf '\033[1;31merro:\033[0m %s\n' "$*" >&2; }

# --- 1. Homebrew -------------------------------------------------------------

if ! command -v brew >/dev/null 2>&1; then
    error "Homebrew não encontrado."
    error "Instale com: /bin/bash -c \"\$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)\""
    exit 1
fi
info "Homebrew encontrado: $(brew --version | head -n 1)"

# --- 2. speedtest CLI (Ookla) ------------------------------------------------

# Homebrew >= 5.1 recusa fórmulas de taps de terceiros sem confiança explícita.
trust_speedtest_tap() {
    if brew commands --quiet 2>/dev/null | grep -qx 'trust'; then
        brew trust teamookla/speedtest >/dev/null
    fi
}

if ! command -v speedtest >/dev/null 2>&1; then
    info "speedtest CLI não encontrado; instalando via Homebrew…"
    brew tap teamookla/speedtest
    trust_speedtest_tap
    brew install speedtest
else
    info "speedtest CLI encontrado: $(command -v speedtest)"
    if brew list speedtest >/dev/null 2>&1; then
        trust_speedtest_tap
        if brew outdated speedtest >/dev/null 2>&1; then
            info "speedtest CLI já está na versão mais recente."
        else
            info "Atualizando speedtest CLI…"
            brew upgrade speedtest
        fi
    fi
fi

# --- 3. Build (release) ------------------------------------------------------

if ! command -v swift >/dev/null 2>&1; then
    error "Swift não encontrado. Instale o Xcode ou as Command Line Tools."
    exit 1
fi

info "Compilando o NetMonitor (release)…"
swift build -c release --package-path "$PACKAGE_DIR"

BIN_PATH="$(swift build -c release --package-path "$PACKAGE_DIR" --show-bin-path)/$APP_NAME"
if [[ ! -x "$BIN_PATH" ]]; then
    error "Binário não encontrado em $BIN_PATH"
    exit 1
fi

# --- 4. Montagem do bundle ---------------------------------------------------

info "Montando o bundle $APP_NAME.app…"
BUILD_APP="$(mktemp -d)/$APP_NAME.app"
mkdir -p "$BUILD_APP/Contents/MacOS" "$BUILD_APP/Contents/Resources"
cp "$BIN_PATH" "$BUILD_APP/Contents/MacOS/$APP_NAME"
cp "$PACKAGE_DIR/Resources/Info.plist" "$BUILD_APP/Contents/Info.plist"
cp "$PACKAGE_DIR/Resources/AppIcon.icns" "$BUILD_APP/Contents/Resources/AppIcon.icns"

info "Assinando (codesign ad-hoc)…"
codesign --force --deep --sign - "$BUILD_APP"

# --- 5. Instalação em /Applications -----------------------------------------

if [[ -d "$APP_DEST" ]]; then
    info "Removendo versão anterior de ${APP_DEST}…"
    # Encerra o app se estiver rodando, para liberar o bundle.
    pkill -x "$APP_NAME" 2>/dev/null || true
    rm -rf "$APP_DEST"
fi

info "Copiando para ${APP_DEST}…"
cp -R "$BUILD_APP" "$APP_DEST"
rm -rf "$(dirname "$BUILD_APP")"

# --- 6. Abertura -------------------------------------------------------------

info "Abrindo o ${APP_NAME}…"
open "$APP_DEST"

info "Instalação concluída."
info "O NetMonitor aparece na Barra de Menus (sem ícone no Dock)."
info "Para iniciar junto com o login, use o item \"Iniciar no login\" no menu do app."
