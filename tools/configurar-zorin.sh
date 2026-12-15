#!/usr/bin/env bash
# =============================================================================
#  configurar-zorin.sh
#  Deixa um portátil da escola pronto para as aulas depois de instalar o
#  Zorin OS 18 Core. (No Zorin OS Lite instala e configura quase tudo, mas a
#  barra de tarefas e as animações não são alteradas.)
#
#  Antes de correr:
#   - Instalar o Zorin OS com a conta de administrador (por exemplo,
#     "Administrador"). Essa conta fica a ser a de administrador.
#   - Ligar o portátil à internet e à corrente.
#
#  Como usar (na conta de administrador, num Terminal):
#     sudo bash configurar-zorin.sh
#
#  O que faz:
#   1. Atualiza o sistema
#   2. Instala Chrome, Edge, Scratch (TurboWarp), GIMP e Gravador de Som
#   3. Remove os programas que não fazem falta (só fica o básico)
#   4. Cria atalhos para o Microsoft 365 e o MakeCode (micro:bit)
#   5. Cria a conta "aluno", sem permissões de administrador
#   6. Configura browsers, barra de tarefas, idioma e micro:bit
#   7. Ativa atualizações automáticas e otimiza o desempenho
#   8. Limpa e mostra o resumo
#
#  Pode ser corrido mais do que uma vez sem estragar nada.
#  Registo de tudo o que foi feito: /var/log/configurar-zorin.log
# =============================================================================

set -uo pipefail

VERSAO="2026.12.15-2"

# ----------------------------- DEFINIÇÕES ------------------------------------
# Altera estes valores antes de correr o script, se quiseres.

CONTA_ALUNO="aluno"               # nome da conta dos alunos
NOME_ALUNO="Aluno"                # nome que aparece no ecrã de entrada
LOGIN_AUTOMATICO="sim"            # "sim" = ao ligar o portátil entra logo na conta aluno
ALUNO_SEM_PASSWORD="sim"          # "sim" = a conta aluno não tem palavra-passe (o script não a pede)
PREFIXO_PC="tic"                  # nome dos computadores: tic-01, tic-02, ...
DIAS_TRANSFERENCIAS=7             # apaga das Transferências do aluno o que tiver mais de 7 dias
LIMPAR_BROWSERS_AO_FECHAR="sim"   # "sim" = Chrome e Edge apagam sessões e histórico ao fechar
                                  # (o aluno seguinte não fica com a conta do anterior aberta)

# Aplicações do Flathub (Scratch offline e GIMP 3)
FLATPAKS=(
  org.turbowarp.TurboWarp   # Scratch 3 (TurboWarp: abre e grava ficheiros .sb3)
  org.gimp.GIMP             # GIMP
)

# Pacotes do sistema a instalar
PACOTES=(
  gnome-sound-recorder      # Gravador de Som
  language-pack-pt language-pack-gnome-pt hunspell-pt-pt
  flatpak zram-tools unattended-upgrades curl wget gpg psmisc
)

# Peças sem as quais o ambiente de trabalho deixa de funcionar: se uma remoção
# as fosse levar, a remoção é cancelada
ESSENCIAIS='^(gnome-shell|gdm3|lightdm|nautilus|gnome-software|network-manager|xorg|xserver-xorg|xserver-xorg-core|zorin-appearance|zorin-os-default-settings|gnome-shell-extension-zorin-.*|gnome-terminal|gnome-session|gnome-control-center|xfce4-session|xfce4-panel|sudo|apt|dpkg|systemd|linux-image-generic.*|google-chrome-stable|microsoft-edge-stable|flatpak)$'

# Atalhos web (abrem como aplicação no Chrome): "id|Nome|Endereço|Ícones possíveis"
# O Chrome dá às janelas destes atalhos o nome do endereço (www.office.com, ...),
# que é usado para a barra de tarefas as juntar no ícone certo.
ATALHOS=(
  "escola-microsoft365|Microsoft 365|https://www.office.com|x-office-document"
  "escola-makecode|MakeCode micro:bit|https://makecode.microbit.org|applications-engineering applications-science applications-development"
)

# Programas a remover (só fica o básico). Os que não existirem são ignorados.
REMOVER=(
  'libreoffice*' firefox 'firefox-locale-*' thunderbird evolution
  rhythmbox totem-plugins-extra shotwell cheese snapshot brasero pitivi
  gnome-mahjongg gnome-mines gnome-sudoku aisleriot quadrapassel gnome-chess
  gnome-maps gnome-weather gnome-contacts gnome-calendar gnome-tour
  remmina transmission-gtk deja-dup simple-scan zorin-connect
)
# Ficam de propósito: Ficheiros, Editor de Texto, Calculadora, Visualizador de
# Imagens, Vídeos, Visualizador de PDF, Capturas de Ecrã, Gestor de Arquivos
# (.zip), Definições e a loja de aplicações (Software).

# Barra de tarefas (por esta ordem)
FAVORITOS="['google-chrome.desktop', 'microsoft-edge.desktop', 'escola-microsoft365.desktop', 'escola-makecode.desktop', 'org.turbowarp.TurboWarp.desktop', 'org.gimp.GIMP.desktop', 'org.gnome.Nautilus.desktop']"

LOG="/var/log/configurar-zorin.log"

# ----------------------------- FUNÇÕES ---------------------------------------

passo() { echo -e "\n\e[1;36m==> $*\e[0m"; echo "==> $*" >>"$LOG"; }
ok()    { echo -e "\e[1;32m    [OK] $*\e[0m"; echo "    [OK] $*" >>"$LOG"; }
aviso() { echo -e "\e[1;33m    [!]  $*\e[0m"; echo "    [!]  $*" >>"$LOG"; }

apt_q() { DEBIAN_FRONTEND=noninteractive apt-get -y -o DPkg::Lock::Timeout=300 -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold "$@" >>"$LOG" 2>&1; }

# Remoção segura: simula primeiro e cancela se fosse levar alguma peça essencial
remover_seguro() {
  local levaria padrao="$ESSENCIAIS"
  # No autoremove nenhuma peça do Zorin nem extensão do GNOME pode sair
  [[ "$1" == "autoremove" ]] && padrao="$ESSENCIAIS|^zorin-.*|^gnome-shell-extension-.*"
  levaria=$(DEBIAN_FRONTEND=noninteractive apt-get -s "$@" 2>/dev/null | awk '/^(Remv|Purg) / {print $2}' | grep -E "$padrao")
  if [[ -n "$levaria" ]]; then
    aviso "Remoção cancelada: levaria peças essenciais ($(echo "$levaria" | tr '\n' ' '))"
    echo "    Comando cancelado: apt-get $*" >>"$LOG"
    return 1
  fi
  apt_q "$@"
}

# Primeiro ícone do tema que existir (senão, o do Chrome)
escolher_icone() {
  local c
  for c in "$@"; do
    if find /usr/share/icons /usr/share/pixmaps -name "$c.*" -print -quit 2>/dev/null | grep -q .; then echo "$c"; return; fi
  done
  echo google-chrome
}

instalado() { dpkg-query -W -f='${Status}' "$1" 2>/dev/null | grep -q "install ok installed"; }

# Espera que outro instalador (atualizações automáticas, loja) termine
esperar_apt() {
  local n=0
  while fuser /var/lib/dpkg/lock-frontend /var/lib/dpkg/lock /var/lib/apt/lists/lock >/dev/null 2>&1; do
    [[ $n -eq 0 ]] && echo "    A aguardar que outra instalação termine..."
    n=$((n + 1))
    [[ $n -gt 180 ]] && { aviso "Outra instalação está a demorar muito; a continuar mesmo assim."; break; }
    sleep 5
  done
}

# Define (ou acrescenta) "chave=valor" numa secção [seccao] de um ficheiro .conf/.ini
definir_ini() {
  local ficheiro="$1" seccao="$2" chave="$3" valor="$4"
  [[ -f "$ficheiro" ]] || printf '[%s]\n' "$seccao" >"$ficheiro"
  grep -q "^\[$seccao\]" "$ficheiro" || printf '\n[%s]\n' "$seccao" >>"$ficheiro"
  # A chave é comparada como texto (pode ter "+" ou "/", como em application/xhtml+xml)
  awk -v s="[$seccao]" -v k="$chave" -v v="$valor" '
    BEGIN { dentro = 0; feito = 0 }
    /^\[/ { if (dentro && !feito) { print k "=" v; feito = 1 } dentro = ($0 == s); print; next }
    {
      l = $0; sub(/^[#;]?[ \t]*/, "", l)
      n = index(l, "="); c = (n > 0) ? substr(l, 1, n - 1) : ""; sub(/[ \t]+$/, "", c)
      if (dentro && n > 0 && c == k) { if (!feito) { print k "=" v; feito = 1 } next }
    }
    { print }
    END { if (dentro && !feito) print k "=" v }
  ' "$ficheiro" >"$ficheiro.novo" && mv "$ficheiro.novo" "$ficheiro"
}

# ----------------------------- VERIFICAÇÕES ----------------------------------

if [[ $EUID -ne 0 ]]; then
  echo "Este script tem de ser corrido como administrador:"
  echo "   sudo bash $0"
  exit 1
fi

ADMIN="${SUDO_USER:-}"
if [[ -z "$ADMIN" || "$ADMIN" == "root" ]]; then
  echo "Corra o script a partir da conta de administrador criada na instalação, com:"
  echo "   sudo bash $0"
  exit 1
fi
if [[ "$ADMIN" == "$CONTA_ALUNO" ]]; then
  echo "Não corra o script na conta '$CONTA_ALUNO'. Entre na conta de administrador."
  exit 1
fi

if ! grep -qiE 'zorin|ubuntu' /etc/os-release; then
  echo "Este script é para o Zorin OS (ou Ubuntu). Sistema detetado:"
  grep PRETTY_NAME /etc/os-release
  exit 1
fi

if ! curl -fsS --max-time 15 -o /dev/null https://dl.google.com 2>/dev/null &&
   ! wget -q --timeout=15 -O /dev/null https://dl.google.com 2>/dev/null; then
  echo "Sem ligação à internet. Ligue o portátil à rede e tente outra vez."
  exit 1
fi

{ echo "======================================================"; echo "Início: $(date) | versão $VERSAO"; } >>"$LOG"
INICIO=$(date +%s)
LIVRE_ANTES=$(df -BM --output=avail / | tail -1 | tr -dc '0-9')

echo
echo "Configurar portátil para as aulas (versão $VERSAO)"
echo "Conta de administrador: $ADMIN"
echo

# Número do portátil (para o nome do computador)
read -rp "Número deste portátil (ex.: 7; Enter = manter o nome atual '$(hostname)'): " NUMERO </dev/tty
if [[ -n "$NUMERO" ]]; then
  if [[ "$NUMERO" =~ ^[0-9]+$ ]]; then
    NOME_PC=$(printf "%s-%02d" "$PREFIXO_PC" "$((10#$NUMERO))")
  else
    echo "Número inválido. A manter o nome atual."
    NOME_PC=$(hostname)
  fi
else
  NOME_PC=$(hostname)
fi

# Palavra-passe da conta aluno
PASS_ALUNO=""
if [[ "$ALUNO_SEM_PASSWORD" == "sim" ]]; then
  MUDAR_PASS="nao"
elif id "$CONTA_ALUNO" >/dev/null 2>&1; then
  read -rp "A conta '$CONTA_ALUNO' já existe. Mudar a palavra-passe? (s/N): " R </dev/tty
  [[ "$R" =~ ^[sS]$ ]] && MUDAR_PASS="sim" || MUDAR_PASS="nao"
else
  MUDAR_PASS="sim"
fi
if [[ "$MUDAR_PASS" == "sim" ]]; then
  while true; do
    read -rsp "Palavra-passe para a conta '$CONTA_ALUNO': " P1 </dev/tty; echo
    read -rsp "Repita a palavra-passe: " P2 </dev/tty; echo
    if [[ -z "$P1" ]]; then echo "A palavra-passe não pode ficar vazia."; continue; fi
    if [[ "$P1" != "$P2" ]]; then echo "As palavras-passe não coincidem. Tente outra vez."; continue; fi
    PASS_ALUNO="$P1"; break
  done
fi

echo
echo "Vai ser feito:"
echo " - Computador: $NOME_PC"
echo " - Instalar Chrome, Edge, Scratch (TurboWarp), GIMP e Gravador de Som"
echo " - Remover programas que não fazem falta (LibreOffice, Firefox, jogos, ...)"
echo " - Conta '$CONTA_ALUNO' sem permissões de administrador$([[ $ALUNO_SEM_PASSWORD == sim ]] && echo ' e sem palavra-passe')$([[ $LOGIN_AUTOMATICO == sim ]] && echo ', com entrada automática')"
echo "Pode demorar entre 15 e 40 minutos. Não desligue o portátil."
read -rp "Continuar? (S/n): " R </dev/tty
[[ "$R" =~ ^[nN]$ ]] && { echo "Cancelado. Nada foi alterado."; exit 0; }

# ----------------------------- 1. ATUALIZAR ----------------------------------

passo "1/8 A atualizar o sistema (pode demorar)"
esperar_apt
dpkg --configure -a >>"$LOG" 2>&1
apt_q update
if apt_q full-upgrade; then ok "Sistema atualizado"; else aviso "Houve problemas na atualização (ver $LOG)"; fi

# ----------------------------- 2. INSTALAR -----------------------------------

passo "2/8 A instalar as aplicações das aulas"

FALHARAM=()
for p in "${PACOTES[@]}"; do
  instalado "$p" || apt_q install "$p" || FALHARAM+=("$p")
done
if [[ ${#FALHARAM[@]} -eq 0 ]]; then ok "Gravador de Som, idioma português e ferramentas do sistema"
else aviso "Não foram instalados: ${FALHARAM[*]} (ver $LOG)"; fi

# Google Chrome (o .deb acrescenta o repositório da Google, para as atualizações)
if instalado google-chrome-stable; then
  ok "Google Chrome já estava instalado"
else
  TMP=$(mktemp --suffix=.deb)
  if wget -q -O "$TMP" https://dl.google.com/linux/direct/google-chrome-stable_current_amd64.deb &&
     apt_q install "$TMP"; then ok "Google Chrome"
  else aviso "Google Chrome não foi instalado (ver $LOG)"; fi
  rm -f "$TMP"
fi

# Microsoft Edge (repositório oficial da Microsoft)
if instalado microsoft-edge-stable; then
  ok "Microsoft Edge já estava instalado"
else
  install -d -m 0755 /etc/apt/keyrings
  if curl -fsSL https://packages.microsoft.com/keys/microsoft.asc | gpg --dearmor --yes -o /etc/apt/keyrings/microsoft-edge.gpg 2>>"$LOG"; then
    echo "deb [arch=amd64 signed-by=/etc/apt/keyrings/microsoft-edge.gpg] https://packages.microsoft.com/repos/edge stable main" \
      >/etc/apt/sources.list.d/microsoft-edge.list
    apt_q update
    if apt_q install microsoft-edge-stable; then ok "Microsoft Edge"
    else aviso "Microsoft Edge não foi instalado (ver $LOG)"; fi
  else
    aviso "Não foi possível obter a chave da Microsoft; Edge não instalado"
  fi
fi

# O instalador do Edge pode acrescentar o seu próprio repositório: se ficar repetido,
# o "apt update" dá erro e as atualizações param. Fica só o do Edge.
if [[ -f /etc/apt/sources.list.d/microsoft-edge.list ]] &&
   grep -rlq 'packages.microsoft.com/repos/edge' /etc/apt/sources.list.d --exclude=microsoft-edge.list 2>/dev/null; then
  rm -f /etc/apt/sources.list.d/microsoft-edge.list /etc/apt/keyrings/microsoft-edge.gpg
fi
SAIDA_UPDATE=$(DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=300 update 2>&1)
echo "$SAIDA_UPDATE" >>"$LOG"
if grep -qi 'conflicting values' <<<"$SAIDA_UPDATE"; then
  rm -f /etc/apt/sources.list.d/microsoft-edge.list /etc/apt/keyrings/microsoft-edge.gpg
  apt_q update
fi

# Scratch (TurboWarp) e GIMP pelo Flathub, para todas as contas
flatpak remote-add --if-not-exists --system flathub https://dl.flathub.org/repo/flathub.flatpakrepo >>"$LOG" 2>&1
for app in "${FLATPAKS[@]}"; do
  if flatpak info --system "$app" >/dev/null 2>&1; then
    ok "$app já estava instalado"
  elif flatpak install --system -y --noninteractive flathub "$app" >>"$LOG" 2>&1; then
    ok "$app"
  else
    aviso "$app não foi instalado (ver $LOG)"
  fi
done

# ----------------------------- 3. REMOVER ------------------------------------

passo "3/8 A remover programas que não fazem falta"

# Os pacotes "zorin-os-*" juntam os programas do sistema. Remover um programa
# também remove esse pacote-conjunto; para o "autoremove" não apagar depois o
# resto do sistema, todas as peças dele ficam marcadas como instaladas à mão.
for meta in $(dpkg-query -W -f='${Package}\n' 'zorin-os-*' 'ubuntu-desktop*' 2>/dev/null); do
  instalado "$meta" || continue
  deps=$(apt-cache depends --installed "$meta" 2>/dev/null |
         awk '{ sub(/^ *\|?/, "") } $1 ~ /^(PreDepends|Depends|Recommends):$/ { print $2 }' |
         grep -v '^<' | sort -u)
  # Pacotes que fornecem dependências "virtuais" (linhas indentadas por baixo de <...>)
  deps+=" $(apt-cache depends --installed "$meta" 2>/dev/null | awk '/^ +[a-z0-9]/ && !/:/ {print $1}' | sort -u)"
  # shellcheck disable=SC2086
  [[ -n "${deps// /}" ]] && apt-mark manual $deps >>"$LOG" 2>&1
done

# O Firefox só sai se o Chrome ficou instalado (o portátil nunca fica sem browser)
TEM_CHROME="nao"; instalado google-chrome-stable && TEM_CHROME="sim"
A_REMOVER=()
for padrao in "${REMOVER[@]}"; do
  if [[ "$padrao" == firefox* && "$TEM_CHROME" != "sim" ]]; then continue; fi
  for p in $(dpkg-query -W -f='${Package}\n' "$padrao" 2>/dev/null); do
    instalado "$p" && A_REMOVER+=("$p")
  done
done
if [[ ${#A_REMOVER[@]} -gt 0 ]]; then
  if remover_seguro purge "${A_REMOVER[@]}"; then
    ok "Removidos: ${A_REMOVER[*]}"
  else
    # Tenta um a um: só fica o que levaria peças essenciais
    for p in "${A_REMOVER[@]}"; do
      instalado "$p" || continue
      remover_seguro purge "$p" && ok "Removido: $p"
    done
  fi
  remover_seguro autoremove --purge || true
else
  ok "Nada a remover"
fi
[[ "$TEM_CHROME" != "sim" ]] && aviso "O Firefox fica, porque o Chrome não foi instalado"
# Firefox em formato snap (se existir)
if [[ "$TEM_CHROME" == "sim" ]] && command -v snap >/dev/null 2>&1 && snap list firefox >/dev/null 2>&1; then
  snap remove --purge firefox >>"$LOG" 2>&1 && ok "Removido: firefox (snap)"
fi

# ----------------------------- 4. ATALHOS ------------------------------------

passo "4/8 A criar os atalhos do Microsoft 365 e do MakeCode"
for a in "${ATALHOS[@]}"; do
  IFS='|' read -r id nome url icones <<<"$a"
  # shellcheck disable=SC2086
  icone=$(escolher_icone $icones)
  classe=${url#https://}; classe=${classe%%/*}
  cat >"/usr/share/applications/$id.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=$nome
Comment=Abre $nome no Google Chrome
Exec=google-chrome --app=$url
Icon=$icone
StartupWMClass=$classe
Terminal=false
Categories=Education;Office;
EOF
  chmod 644 "/usr/share/applications/$id.desktop"
  ok "$nome"
done
update-desktop-database /usr/share/applications >/dev/null 2>&1 || true

# ----------------------------- 5. CONTA ALUNO --------------------------------

passo "5/8 A preparar as contas"

# Administrador: a conta da instalação tem de continuar no grupo sudo
usermod -aG sudo "$ADMIN"
ok "Administrador: $ADMIN"

if id "$CONTA_ALUNO" >/dev/null 2>&1; then
  ok "A conta '$CONTA_ALUNO' já existe"
else
  useradd -m -s /bin/bash -c "$NOME_ALUNO" "$CONTA_ALUNO"
  ok "Conta '$CONTA_ALUNO' criada"
fi
if [[ "$ALUNO_SEM_PASSWORD" == "sim" ]]; then
  # Sem palavra-passe: entra só com Enter (no ecrã de entrada e ao desbloquear)
  passwd -d "$CONTA_ALUNO" >>"$LOG" 2>&1 && ok "Conta '$CONTA_ALUNO' sem palavra-passe"
  # O ecrã não bloqueia sozinho na conta aluno
  sudo -u "$CONTA_ALUNO" dbus-run-session gsettings set org.gnome.desktop.screensaver lock-enabled false >/dev/null 2>&1 || true
  sudo -u "$CONTA_ALUNO" dbus-run-session gsettings set org.gnome.desktop.screensaver ubuntu-lock-on-suspend false >/dev/null 2>&1 || true
elif [[ -n "$PASS_ALUNO" ]]; then
  echo "$CONTA_ALUNO:$PASS_ALUNO" | chpasswd && ok "Palavra-passe da conta '$CONTA_ALUNO' definida"
fi

# Sem permissões de administrador
for g in sudo adm lpadmin sambashare; do gpasswd -d "$CONTA_ALUNO" "$g" >/dev/null 2>&1 || true; done
# Pode usar a placa micro:bit (porta série) e dispositivos USB
for g in dialout plugdev; do getent group "$g" >/dev/null && usermod -aG "$g" "$CONTA_ALUNO"; done
ok "A conta '$CONTA_ALUNO' não é administradora"

CASA=$(getent passwd "$CONTA_ALUNO" | cut -d: -f6)

# Pastas em português
install -d -o "$CONTA_ALUNO" -g "$CONTA_ALUNO" "$CASA/.config"
if [[ ! -f "$CASA/.config/user-dirs.dirs" ]]; then
  cat >"$CASA/.config/user-dirs.dirs" <<'EOF'
XDG_DESKTOP_DIR="$HOME/Área de Trabalho"
XDG_DOWNLOAD_DIR="$HOME/Transferências"
XDG_DOCUMENTS_DIR="$HOME/Documentos"
XDG_PICTURES_DIR="$HOME/Imagens"
XDG_MUSIC_DIR="$HOME/Música"
XDG_VIDEOS_DIR="$HOME/Vídeos"
XDG_TEMPLATES_DIR="$HOME/Modelos"
XDG_PUBLICSHARE_DIR="$HOME/Público"
EOF
  echo "pt_PT" >"$CASA/.config/user-dirs.locale"
fi
for d in "Área de Trabalho" Transferências Documentos Imagens Música Vídeos Modelos Público; do
  install -d -o "$CONTA_ALUNO" -g "$CONTA_ALUNO" "$CASA/$d"
done

# Sem o assistente de boas-vindas na primeira entrada
echo "yes" >"$CASA/.config/gnome-initial-setup-done"

# Com entrada automática não há palavra-passe para abrir o "porta-chaves", e o
# Chrome/Edge pediam-na sempre ao abrir. O porta-chaves do aluno fica sem palavra-passe
# (os browsers não guardam palavras-passe; ver o passo 6).
install -d -m 700 -o "$CONTA_ALUNO" -g "$CONTA_ALUNO" "$CASA/.local" "$CASA/.local/share" "$CASA/.local/share/keyrings"
if [[ ! -f "$CASA/.local/share/keyrings/Default_keyring.keyring" ]]; then
  cat >"$CASA/.local/share/keyrings/Default_keyring.keyring" <<'EOF'
[keyring]
display-name=Default keyring
ctime=0
mtime=0
lock-on-idle=false
lock-after=false
EOF
  echo "Default_keyring" >"$CASA/.local/share/keyrings/default"
  chmod 600 "$CASA/.local/share/keyrings/Default_keyring.keyring" "$CASA/.local/share/keyrings/default"
fi
chown -R "$CONTA_ALUNO:$CONTA_ALUNO" "$CASA/.config" "$CASA/.local"

# Entrada automática na conta aluno (GDM no Zorin OS Core, LightDM no Lite)
if [[ "$LOGIN_AUTOMATICO" == "sim" ]]; then
  if [[ -f /etc/gdm3/custom.conf ]]; then
    definir_ini /etc/gdm3/custom.conf daemon AutomaticLoginEnable True
    definir_ini /etc/gdm3/custom.conf daemon AutomaticLogin "$CONTA_ALUNO"
    ok "Entrada automática na conta '$CONTA_ALUNO'"
  elif [[ -d /etc/lightdm ]]; then
    mkdir -p /etc/lightdm/lightdm.conf.d
    printf '[Seat:*]\nautologin-user=%s\nautologin-user-timeout=0\n' "$CONTA_ALUNO" \
      >/etc/lightdm/lightdm.conf.d/50-aluno-autologin.conf
    groupadd -f autologin; usermod -aG autologin "$CONTA_ALUNO"
    ok "Entrada automática na conta '$CONTA_ALUNO'"
  else
    aviso "Gestor de entrada desconhecido: entrada automática não configurada"
  fi
fi

# ----------------------------- 6. CONFIGURAR ---------------------------------

passo "6/8 A configurar browsers, barra de tarefas, idioma e micro:bit"

# Idioma, teclado, fuso horário e nome do computador
locale-gen pt_PT.UTF-8 >>"$LOG" 2>&1 || true
update-locale LANG=pt_PT.UTF-8 LANGUAGE=pt_PT:pt >>"$LOG" 2>&1 || true
localectl set-x11-keymap pt >>"$LOG" 2>&1 || true
timedatectl set-timezone Europe/Lisbon >>"$LOG" 2>&1 || true
if [[ "$NOME_PC" != "$(hostname)" ]]; then
  hostnamectl set-hostname "$NOME_PC"
  if grep -q '^127\.0\.1\.1' /etc/hosts; then sed -i "s/^127\.0\.1\.1.*/127.0.1.1\t$NOME_PC/" /etc/hosts
  else printf '127.0.1.1\t%s\n' "$NOME_PC" >>/etc/hosts; fi
fi
ok "Português de Portugal, fuso de Lisboa, computador: $NOME_PC"

# Chrome como browser predefinido
for t in x-scheme-handler/http x-scheme-handler/https text/html application/xhtml+xml; do
  definir_ini /etc/xdg/mimeapps.list "Default Applications" "$t" google-chrome.desktop
done

# Políticas dos browsers: sem guardar palavras-passe nem contas e, se escolhido,
# tudo apagado ao fechar (como o LimparBrowsers nos computadores da sala)
COMUM='  "PasswordManagerEnabled": false,
  "BrowserSignin": 0,
  "SyncDisabled": true,
  "DefaultBrowserSettingEnabled": false,
  "BackgroundModeEnabled": false'
if [[ "$LIMPAR_BROWSERS_AO_FECHAR" == "sim" ]]; then
  LIMPAR_CHROME=',
  "ClearBrowsingDataOnExitList": ["browsing_history", "download_history", "cookies_and_other_site_data",
    "cached_images_and_files", "password_signin", "autofill", "site_settings", "hosted_app_data"]'
  LIMPAR_EDGE=',
  "ClearBrowsingDataOnExit": true'
else
  LIMPAR_CHROME=""; LIMPAR_EDGE=""
fi
install -d -m 755 /etc/opt/chrome/policies/managed /etc/opt/edge/policies/managed
printf '{\n%s,\n  "MetricsReportingEnabled": false,\n  "PromotionalTabsEnabled": false%s\n}\n' "$COMUM" "$LIMPAR_CHROME" \
  >/etc/opt/chrome/policies/managed/escola.json
printf '{\n%s,\n  "HideFirstRunExperience": true%s\n}\n' "$COMUM" "$LIMPAR_EDGE" \
  >/etc/opt/edge/policies/managed/escola.json
chmod 644 /etc/opt/chrome/policies/managed/escola.json /etc/opt/edge/policies/managed/escola.json
ok "Chrome predefinido; browsers sem palavras-passe guardadas$([[ $LIMPAR_BROWSERS_AO_FECHAR == sim ]] && echo ' e limpos ao fechar')"

# Barra de tarefas e menos animações (mais rápido em 4 GB de RAM), para todas as contas
install -d /etc/dconf/profile /etc/dconf/db/local.d
if [[ ! -f /etc/dconf/profile/user ]]; then
  printf 'user-db:user\nsystem-db:local\n' >/etc/dconf/profile/user
elif ! grep -q '^system-db:local' /etc/dconf/profile/user; then
  echo 'system-db:local' >>/etc/dconf/profile/user
fi
cat >/etc/dconf/db/local.d/10-escola <<EOF
[org/gnome/shell]
favorite-apps=$FAVORITOS

[org/gnome/desktop/interface]
enable-animations=false

[org/gnome/desktop/input-sources]
sources=[('xkb', 'pt')]

[org/gnome/desktop/search-providers]
disable-external=true
EOF
dconf update >>"$LOG" 2>&1 && ok "Barra de tarefas: Chrome, Edge, Microsoft 365, MakeCode, Scratch, GIMP, Ficheiros"
# A conta aluno pode já ter a barra antiga guardada: repõe para usar a da escola
sudo -u "$CONTA_ALUNO" dbus-run-session dconf reset /org/gnome/shell/favorite-apps >/dev/null 2>&1 || true

# micro:bit: o MakeCode no Chrome pode enviar programas diretamente pela USB
cat >/etc/udev/rules.d/50-microbit.rules <<'EOF'
# BBC micro:bit (WebUSB no MakeCode)
SUBSYSTEM=="usb", ATTR{idVendor}=="0d28", ATTR{idProduct}=="0204", MODE="0666"
KERNEL=="hidraw*", ATTRS{idVendor}=="0d28", ATTRS{idProduct}=="0204", MODE="0666"
EOF
udevadm control --reload-rules >/dev/null 2>&1 || true
udevadm trigger --subsystem-match=usb --subsystem-match=hidraw >/dev/null 2>&1 || true
ok "micro:bit pronto para o MakeCode"

# ----------------------------- 7. ATUALIZAÇÕES E DESEMPENHO ------------------

passo "7/8 A ativar atualizações automáticas e otimizar o desempenho"

cat >/etc/apt/apt.conf.d/20auto-upgrades <<'EOF'
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
APT::Periodic::AutocleanInterval "7";
EOF
# Chrome e Edge também se atualizam sozinhos (por omissão só o Ubuntu/Zorin)
cat >/etc/apt/apt.conf.d/51escola-origens <<'EOF'
Unattended-Upgrade::Origins-Pattern {
        "origin=Google LLC";
        "site=packages.microsoft.com";
};
EOF
# Scratch e GIMP (Flathub): atualizam-se uma vez por semana
cat >/etc/systemd/system/atualizar-flatpak.service <<'EOF'
[Unit]
Description=Atualizar as aplicacoes Flatpak
Wants=network-online.target
After=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/bin/flatpak update --system -y --noninteractive
ExecStart=/usr/bin/flatpak uninstall --system -y --noninteractive --unused
EOF
cat >/etc/systemd/system/atualizar-flatpak.timer <<'EOF'
[Unit]
Description=Atualizar as aplicacoes Flatpak todas as semanas

[Timer]
OnCalendar=weekly
Persistent=true
RandomizedDelaySec=1h

[Install]
WantedBy=timers.target
EOF
systemctl daemon-reload
systemctl enable --now atualizar-flatpak.timer >>"$LOG" 2>&1
ok "Atualizações de segurança diárias; Scratch e GIMP todas as semanas"

# zram: memória comprimida, ajuda muito com 4 GB de RAM
if instalado zram-tools; then
  printf 'ALGO=zstd\nPERCENT=50\nPRIORITY=100\n' >/etc/default/zramswap
  systemctl enable zramswap >>"$LOG" 2>&1
  systemctl restart zramswap >>"$LOG" 2>&1
  echo "vm.swappiness=100" >/etc/sysctl.d/99-escola.conf
  sysctl --system >/dev/null 2>&1
  ok "Memória comprimida (zram) ativa"
fi

# Transferências do aluno: apaga o que tiver mais de N dias (ao ligar e todos os dias)
cat >/etc/tmpfiles.d/escola-aluno.conf <<EOF
e "$CASA/Transferências" - - - ${DIAS_TRANSFERENCIAS}d
e "$CASA/Downloads" - - - ${DIAS_TRANSFERENCIAS}d
e "$CASA/.local/share/Trash/files" - - - ${DIAS_TRANSFERENCIAS}d
e "$CASA/.local/share/Trash/info" - - - ${DIAS_TRANSFERENCIAS}d
e "$CASA/.cache" - - - 30d
EOF
ok "Transferências e reciclagem do aluno limpas ao fim de $DIAS_TRANSFERENCIAS dias"

# Serviços que não fazem falta na sala de aula
for s in cups-browsed.service ModemManager.service; do
  systemctl is-enabled "$s" >/dev/null 2>&1 && systemctl disable --now "$s" >/dev/null 2>&1 && ok "Desligado: $s"
done

# ----------------------------- 8. LIMPEZA E RESUMO ---------------------------

passo "8/8 A limpar"
remover_seguro autoremove --purge || true
apt-get clean
flatpak uninstall --system -y --noninteractive --unused >>"$LOG" 2>&1 || true
journalctl --vacuum-size=100M >/dev/null 2>&1 || true
ok "Limpeza feita"

LIVRE_DEPOIS=$(df -BM --output=avail / | tail -1 | tr -dc '0-9')
MIN=$(( ($(date +%s) - INICIO + 59) / 60 ))
AVISOS=$(awk '/^Início: /{n=0} /\[!\]/{n++} END{print n+0}' "$LOG")
echo "Fim: $(date)" >>"$LOG"

echo
echo -e "\e[1;32m============================================================\e[0m"
echo -e "\e[1;32m Concluído em $MIN min - $NOME_PC (versão $VERSAO)\e[0m"
echo -e "\e[1;32m Administrador: $ADMIN\e[0m"
echo -e "\e[1;32m Alunos: $CONTA_ALUNO$([[ $LOGIN_AUTOMATICO == sim ]] && echo ' (entrada automática)')\e[0m"
echo -e "\e[1;32m Espaço livre: $((LIVRE_ANTES / 1024)) GB -> $((LIVRE_DEPOIS / 1024)) GB\e[0m"
echo -e "\e[1;32m Registo: $LOG\e[0m"
echo -e "\e[1;32m============================================================\e[0m"
[[ "$AVISOS" -gt 0 ]] && echo -e "\e[1;33m Houve $AVISOS aviso(s) a amarelo. Veja acima ou no registo.\e[0m"
echo
read -rp "Reiniciar agora? (S/n): " R </dev/tty
[[ "$R" =~ ^[nN]$ ]] || reboot
exit 0
