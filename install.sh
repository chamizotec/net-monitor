#!/usr/bin/env bash
#
# install.sh — instalação completa do MacMonitor
#
# 1. Verifica o Homebrew.
# 2. Instala/atualiza o speedtest CLI da Ookla (fonte principal, tap
#    teamookla/speedtest) e o librespeed-cli (fallback, tap librespeed/tap).
# 3. Compila o app (swift build -c release) e monta o bundle MacMonitor.app.
# 4. Assina (codesign ad-hoc), copia para /Applications e abre o app.

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PACKAGE_DIR="$REPO_DIR/MacMonitor"
APP_NAME="MacMonitor"
# Nome anterior do app (ADR 0011): a versão antiga é removida na instalação.
OLD_APP_NAME="NetMonitor"
OLD_APP_DEST="/Applications/$OLD_APP_NAME.app"
APP_DEST="/Applications/$APP_NAME.app"

info()  { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
warn()  { printf '\033[1;33maviso:\033[0m %s\n' "$*" >&2; }
error() { printf '\033[1;31merro:\033[0m %s\n' "$*" >&2; }

# --- 1. Homebrew -------------------------------------------------------------

if ! command -v brew >/dev/null 2>&1; then
    error "Homebrew não encontrado."
    error "Instale com: /bin/bash -c \"\$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)\""
    exit 1
fi
info "Homebrew encontrado: $(brew --version | head -n 1)"

# --- 2. speedtest (Ookla) e librespeed-cli -----------------------------------

# Homebrew >= 5.1 recusa fórmulas de taps de terceiros sem confiança explícita.
trust_tap() {
    if brew commands --quiet 2>/dev/null | grep -qx 'trust'; then
        brew trust "$1" >/dev/null
    fi
}

# ensure_tool <binário> <tap> <fórmula>: instala se ausente, atualiza se desatualizado.
ensure_tool() {
    local bin="$1" tap="$2" formula="$3"
    if ! command -v "$bin" >/dev/null 2>&1; then
        info "$bin não encontrado; instalando via Homebrew…"
        brew tap "$tap"
        trust_tap "$tap"
        brew install "$formula"
    else
        info "$bin encontrado: $(command -v "$bin")"
        if brew list "$formula" >/dev/null 2>&1; then
            trust_tap "$tap"
            # `brew outdated` retorna 0 mesmo sem nada desatualizado: verifica a saída.
            if [[ -n "$(brew outdated --quiet "$formula" 2>/dev/null)" ]]; then
                info "Atualizando $formula…"
                brew upgrade "$formula"
            else
                info "$formula já está na versão mais recente."
            fi
        fi
    fi
}

# Fonte principal: obrigatória.
ensure_tool speedtest teamookla/speedtest speedtest

# Fallback: opcional. A fórmula não tem bottle (o Homebrew compila), então pode
# falhar com Command Line Tools desatualizadas; isso não deve abortar a instalação.
if ! ensure_tool librespeed-cli librespeed/tap librespeed-cli; then
    warn "Não foi possível instalar o librespeed-cli (fallback). O app funciona só com a Ookla."
    warn "Para habilitar o fallback, atualize as Command Line Tools e rode: brew install librespeed-cli"
fi

# --- 3. Build (release) ------------------------------------------------------

if ! command -v swift >/dev/null 2>&1; then
    error "Swift não encontrado. Instale o Xcode ou as Command Line Tools."
    exit 1
fi

info "Compilando o MacMonitor (release)…"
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

# Remove o NetMonitor (nome anterior). Encerra o processo antes, para que o
# banco não esteja em uso quando o MacMonitor o migrar na primeira execução.
if [[ -d "$OLD_APP_DEST" ]] || pgrep -x "$OLD_APP_NAME" >/dev/null 2>&1; then
    info "Removendo o ${OLD_APP_NAME} antigo (substituído pelo ${APP_NAME})…"
    pkill -x "$OLD_APP_NAME" 2>/dev/null || true
    sleep 1
    rm -rf "$OLD_APP_DEST"
    info "O histórico e as configurações serão migrados para o ${APP_NAME} na primeira execução."
    info "Se \"Iniciar no login\" estava ativo, reative-o no menu do ${APP_NAME} (e remova o item antigo em Ajustes do Sistema > Geral > Itens de Login)."
fi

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
info "O MacMonitor aparece na Barra de Menus (sem ícone no Dock)."
info "Para iniciar junto com o login, use o item \"Iniciar no login\" no menu do app."
