#!/data/data/com.termux/files/usr/bin/bash
# Painel Beto - acesso de emergencia pelo celular (Termux)
# Instalar uma vez:  pkg install android-tools openssl-tool curl
# Rodar:             bash painel.sh

VERSAO=2
REL="https://github.com/betonogaredo/painel-beto/releases/latest/download"
APK_URL="$REL/PainelBeto.apk"
SCRIPT_URL="$REL/painel.sh"
ALEXA_URL="$REL/alexa_vincular.sh"
ALEXA="$HOME/alexa_vincular.sh"
CFG="$HOME/.painel_ip"
DEV=""

pergunta() { read -r -p "$1 (s/n) " r; [[ "$r" =~ ^[sSyY] ]]; }
a() { adb -s "$DEV" "$@"; }

conectar() {
  ip_ant=""; [ -f "$CFG" ] && ip_ant=$(cat "$CFG")
  read -r -p "IP do tablet [${ip_ant:-ex 10.0.0.236}]: " ip
  ip=${ip:-$ip_ant}
  [ -z "$ip" ] && { echo "Sem IP."; return; }
  echo "$ip" > "$CFG"
  if pergunta "Precisa parear (primeira vez neste celular)?"; then
    echo "No tablet: Depuracao por Wi-Fi > Parear dispositivo com codigo."
    read -r -p "Porta do PAREAMENTO: " pp
    read -r -p "Codigo de 6 digitos: " cod
    adb pair "$ip:$pp" "$cod"
  fi
  read -r -p "Porta da tela principal da Depuracao por Wi-Fi: " porta
  DEV="$ip:$porta"
  adb connect "$DEV"
  if [ "$(adb -s "$DEV" get-state 2>/dev/null)" = "device" ]; then
    echo ">> Conectado em $DEV"
  else
    echo ">> NAO conectou. Confira IP/porta."; DEV=""
  fi
}

precisa() { [ -n "$DEV" ] || { echo "Conecte primeiro (opcao 1)."; return 1; }; }

status() {
  precisa || return
  echo "Painel: $(a shell dumpsys package com.beto.painel | grep -m1 versionName)"
  echo "Quero : $(a shell dumpsys package app.queroautomacao | grep -m1 versionName)"
  echo "Tela inicial: $(a shell cmd shortcut get-default-launcher 2>/dev/null | tail -1)"
  echo "Acessibilidade: $(a shell settings get secure enabled_accessibility_services)"
  echo "Vigia rodando: $(a shell dumpsys activity services com.beto.painel/.W | grep -c ServiceRecord)"
  echo "Memoria: $(a shell cat /proc/meminfo | grep -E 'MemTotal|MemAvailable' | tr -s ' ' | tr '\n' ' ')"
  echo "Ligado ha: $(a shell uptime)"
}

permissoes() {
  a shell appops set com.beto.painel GET_USAGE_STATS allow
  a shell appops set com.beto.painel SYSTEM_ALERT_WINDOW allow
  a shell appops set com.beto.painel REQUEST_INSTALL_PACKAGES allow
}

atualizar() {
  precisa || return
  echo "Baixando a ultima versao do GitHub..."
  curl -fL -o "$HOME/PainelBeto.apk" "$APK_URL" || { echo "Falha no download."; return; }
  a install -r "$HOME/PainelBeto.apk" && permissoes
  a shell am start -n com.beto.painel/.MainActivity >/dev/null
  echo ">> Pronto."
}

instalar_zero() {
  precisa || return
  echo "Instala o Painel e liga tudo (a Quero ja tem que estar instalada)."
  pergunta "Continuar?" || return
  curl -fL -o "$HOME/PainelBeto.apk" "$APK_URL" || { echo "Falha no download."; return; }
  a install -r "$HOME/PainelBeto.apk" || return
  permissoes
  acc=$(a shell settings get secure enabled_accessibility_services | tr -d '\r')
  if [ -n "$acc" ] && [ "$acc" != "null" ] && [[ "$acc" != *com.beto.painel* ]]; then
    a shell settings put secure enabled_accessibility_services "$acc:com.beto.painel/com.beto.painel.A"
  else
    a shell settings put secure enabled_accessibility_services com.beto.painel/com.beto.painel.A
  fi
  a shell settings put secure accessibility_enabled 1
  a shell cmd package set-home-activity com.beto.painel/.MainActivity
  a shell pm enable com.smartos.xinch.launcher
  a shell am start -n com.beto.painel/.MainActivity >/dev/null
  echo ">> Pronto. Reinicie o tablet para testar (opcao 6)."
}

desfazer() {
  precisa || return
  echo "Volta o tablet para o launcher da fabricante (reversivel)."
  pergunta "Tem certeza?" || return
  a shell pm enable com.smartos.xinch.launcher
  a shell cmd package set-home-activity com.smartos.xinch.launcher/com.smartos.xinch.launcher2.ui.main.Launcher2Activity
  a shell pm enable com.smartos.xinch.communicate
  a shell pm enable com.smartos.xinch.smarthome
  a shell wm size reset
  a shell wm density reset
  for k in window_animation_scale transition_animation_scale animator_duration_scale; do a shell settings put global $k 1; done
  a shell settings delete secure enabled_accessibility_services
  a shell settings put secure accessibility_enabled 0
  a shell cmd overlay enable-exclusive --category com.android.internal.systemui.navbar.threebutton
  if pergunta "Desinstalar tambem o Painel Beto?"; then a uninstall com.beto.painel; fi
  echo ">> Tablet de volta ao original."
}

atualizar_menu() {
  echo "Baixando a versao mais nova deste menu do GitHub..."
  curl -fsL -o "$HOME/.painel_novo.sh" "$SCRIPT_URL" || { echo "Falha no download."; return; }
  nova=$(grep -m1 '^VERSAO=' "$HOME/.painel_novo.sh" | cut -d= -f2)
  if ! [[ "$nova" =~ ^[0-9]+$ ]] || ! head -1 "$HOME/.painel_novo.sh" | grep -q bash; then
    echo "Arquivo baixado nao parece o script. Nada mudou."; rm -f "$HOME/.painel_novo.sh"; return
  fi
  if [ "$nova" -le "$VERSAO" ]; then echo ">> Ja esta na versao mais nova ($VERSAO)."; rm -f "$HOME/.painel_novo.sh"; return; fi
  cp "$0" "$0.v$VERSAO.bak"
  mv "$HOME/.painel_novo.sh" "$0"
  echo ">> Atualizado da versao $VERSAO para $nova. Abrindo de novo..."
  exec bash "$0"
}

alexa() {
  if [ ! -f "$ALEXA" ] || pergunta "Baixar a versao mais nova do script da Alexa antes?"; then
    curl -fsL -o "$ALEXA.novo" "$ALEXA_URL" && head -1 "$ALEXA.novo" | grep -q bash \
      && mv "$ALEXA.novo" "$ALEXA" && echo ">> Script da Alexa atualizado." \
      || { rm -f "$ALEXA.novo"; echo "Falha ao baixar o script da Alexa."; }
  fi
  [ -f "$ALEXA" ] && bash "$ALEXA"
}

while true; do
  echo
  echo "===== PAINEL BETO (celular v$VERSAO) ===== ${DEV:+[$DEV]}"
  echo " 1) Conectar no tablet"
  echo " 2) Ver status do painel"
  echo " 3) Abrir o menu de manutencao no tablet (pede a senha)"
  echo " 4) Voltar para a Quero"
  echo " 5) Atualizar o Painel (baixa do GitHub)"
  echo " 6) Reiniciar o tablet"
  echo " 7) Instalar o Painel do zero (tablet resetado)"
  echo " 8) Desfazer tudo (voltar ao original)"
  echo " 9) Digitar um comando adb shell"
  echo " A) Alexa: vincular e manter vinculada"
  echo " U) Atualizar este menu (GitHub)"
  echo " 0) Sair"
  read -r -p "Opcao: " op
  case "$op" in
    1) conectar ;;
    2) status ;;
    3) precisa && a shell am start -n com.beto.painel/.MainActivity --ez k true >/dev/null && echo ">> Olhe o tablet." ;;
    4) precisa && a shell monkey -p app.queroautomacao -c android.intent.category.LAUNCHER 1 >/dev/null && echo ">> Ok." ;;
    5) atualizar ;;
    6) precisa && pergunta "Reiniciar agora?" && a reboot ;;
    7) instalar_zero ;;
    8) desfazer ;;
    9) precisa && { read -r -p "adb shell " c; a shell "$c"; } ;;
    a|A) alexa ;;
    u|U) atualizar_menu ;;
    0) exit 0 ;;
  esac
done
