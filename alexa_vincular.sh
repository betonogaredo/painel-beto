#!/data/data/com.termux/files/usr/bin/bash
# Alexa do painel Tuya TPA10 - vincular e manter vinculada (pelo celular, Termux)
# Instalar uma vez:  pkg install android-tools openssl-tool curl
# Rodar:             bash alexa_vincular.sh
#
# O que faz: a Tuya grava o token da Alexa cifrado e depois nao consegue ler
# (bug no Base64Decode) -> desvincula a cada reinicio. Este script, logo depois
# de vincular, grava o token em texto puro no banco do app da Alexa e cria
# "triggers" no SQLite que impedem a Tuya de sobrescreve-lo.
# Nao mexe no sistema. Desfazer: opcao 4 (ou desvincular a Alexa).

VERSAO=1
URL_SCRIPT="https://github.com/betonogaredo/painel-beto/releases/latest/download/alexa_vincular.sh"

CFG="$HOME/.painel_ip"
LOG="$HOME/alexa_vinculo.log"
DEV=""
PKG=com.smartos.xinch.hardware
DBDIR=/data/data/$PKG/files/avs
CBL=$DBDIR/cblAuthDelegate.db
MISC=$DBDIR/miscDatabase.db
TMP=/data/local/tmp

pergunta() { read -r -p "$1 (s/n) " r; [[ "$r" =~ ^[sSyY] ]]; }
a() { adb -s "$DEV" "$@"; }
precisa() { [ -n "$DEV" ] || { echo "Conecte primeiro (opcao 1)."; return 1; }; }
for p in adb openssl curl; do
  command -v $p >/dev/null || echo "!! Falta '$p'. Rode: pkg install android-tools openssl-tool curl"
done

# ---------- conexao (igual ao painel.sh) + root ----------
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
  adb connect "$DEV" >/dev/null
  [ "$(adb -s "$DEV" get-state 2>/dev/null)" = "device" ] || { echo ">> NAO conectou. Confira IP/porta."; DEV=""; return; }
  echo ">> Conectado em $DEV"
  virar_root
}

virar_root() {
  if [ "$(a shell id -u | tr -d '\r')" = "0" ]; then echo ">> Ja esta como root."; return 0; fi
  echo "Pedindo root (a conexao cai e volta)..."
  a root >/dev/null 2>&1
  sleep 4
  adb disconnect "$DEV" >/dev/null 2>&1
  adb connect "$DEV" >/dev/null 2>&1
  sleep 2
  if [ "$(adb -s "$DEV" get-state 2>/dev/null)" != "device" ]; then
    echo "A porta mudou. Olhe a tela 'Depuracao por Wi-Fi' do tablet."
    read -r -p "Porta nova: " porta
    DEV="${DEV%:*}:$porta"
    adb connect "$DEV" >/dev/null
  fi
  if [ "$(a shell id -u | tr -d '\r')" = "0" ]; then echo ">> Root OK."; return 0; fi
  echo ">> NAO consegui root."; DEV=""; return 1
}

# roda um SQL no tablet (envia arquivo, evita problema de aspas)
sql() {  # sql <banco> <texto sql>
  printf '%s\n' "$2" > "$HOME/.alexa.sql"
  a push "$HOME/.alexa.sql" $TMP/alexa.sql >/dev/null
  a shell "sqlite3 $1 < $TMP/alexa.sql; rm -f $TMP/alexa.sql" | tr -d '\r'
  rm -f "$HOME/.alexa.sql"
}

# ---------- status ----------
status() {
  precisa || return
  if [ "$(a shell "[ -f $CBL ] && echo sim" | tr -d '\r')" != "sim" ]; then
    echo ">> Alexa NAO vinculada (banco nao existe)."; return
  fi
  tok=$(sql $CBL "select substr(value,1,5)||' ('||length(value)||' chars)' from config_LWAAuthorizationStorage where key='refreshToken';")
  trg=$(sql $CBL "select group_concat(name) from sqlite_master where type='trigger';")
  trm=$(sql $MISC "select group_concat(name) from sqlite_master where type='trigger';")
  echo "Token gravado : ${tok:-nenhum}"
  echo "Triggers token: ${trg:-nenhum}"
  echo "Trigger userId: ${trm:-nenhum}"
  if [[ "$tok" == Atzr\|* ]] && [[ "$trg" == *beto_keep_token* ]]; then
    echo ">> CORRIGIDA: vai continuar vinculada depois de reiniciar."
  else
    echo ">> NAO corrigida: use a opcao 3 depois de vincular."
  fi
}

# ---------- vincular + corrigir ----------
vincular() {
  precisa || return
  [ "$(a shell id -u | tr -d '\r')" = "0" ] || virar_root || return
  echo
  echo "1) Vou gravar o log do tablet."
  echo "2) No tablet: DESVINCULE a Alexa (se estiver vinculada) e VINCULE de novo."
  echo "3) NAO reinicie o tablet nem o app ate eu terminar."
  pergunta "Pronto para comecar?" || return
  rm -f "$LOG"
  a logcat -v brief > "$LOG" 2>/dev/null &
  LPID=$!
  echo "Esperando a Alexa vincular (ate 5 minutos)..."
  ok=""
  for i in $(seq 1 150); do
    sleep 2
    if grep -q "tuya_avs_kv_set_int persist.avs.bind:1" "$LOG"; then ok=1; break; fi
  done
  sleep 3
  kill $LPID 2>/dev/null; wait $LPID 2>/dev/null
  [ -n "$ok" ] || { echo ">> Nao vi a Alexa vincular. Tente de novo."; return; }
  echo ">> Vinculou."
  corrigir "$LOG"
}

corrigir() {  # usa a ultima chave/iv que aparecerem no log
  key=$(grep -o 'crypto.local.key, [0-9a-f]\{32\}' "$1" | tail -1 | awk '{print $2}')
  iv=$(grep -o 'crypto.local.iv, [0-9a-f]\{32\}' "$1" | tail -1 | awk '{print $2}')
  if [ ${#key} -ne 32 ] || [ ${#iv} -ne 32 ]; then echo ">> Nao achei a chave no log."; return 1; fi
  ct=$(sql $CBL "select value from config_LWAAuthorizationStorage where key='refreshToken';")
  if [[ "$ct" == Atzr\|* ]]; then echo ">> O token ja esta em texto puro."; tok="$ct"
  else
    tok=$(printf '%s' "$ct" | openssl enc -d -aes-128-cbc -K "$key" -iv "$iv" -a -A 2>/dev/null)
  fi
  if ! [[ "$tok" =~ ^Atzr\|[A-Za-z0-9|_+/=.-]+$ ]]; then
    echo ">> Nao consegui decifrar o token (chave do log nao bate). Nada foi alterado."; return 1
  fi
  echo ">> Token decifrado (${#tok} caracteres)."
  sql $CBL "DROP TRIGGER IF EXISTS beto_keep_token;
DROP TRIGGER IF EXISTS beto_ignore_dup_insert;
UPDATE config_LWAAuthorizationStorage SET value='$tok' WHERE key='refreshToken';
CREATE TRIGGER beto_keep_token BEFORE UPDATE ON config_LWAAuthorizationStorage
  WHEN OLD.key='refreshToken' BEGIN SELECT RAISE(IGNORE); END;
CREATE TRIGGER beto_ignore_dup_insert BEFORE INSERT ON config_LWAAuthorizationStorage
  WHEN EXISTS (SELECT 1 FROM config_LWAAuthorizationStorage WHERE key=NEW.key)
  BEGIN SELECT RAISE(IGNORE); END;"
  sql $MISC "DROP TRIGGER IF EXISTS beto_ignore_dup_insert;
CREATE TRIGGER beto_ignore_dup_insert BEFORE INSERT ON AuthorizationManager_authorizationState
  WHEN EXISTS (SELECT 1 FROM AuthorizationManager_authorizationState WHERE key=NEW.key)
  BEGIN SELECT RAISE(IGNORE); END;"
  testar
}

testar() {  # reinicia so o app da Alexa e confere se conecta sozinha
  precisa || return
  echo "Reiniciando so o app da Alexa para testar (teclas fisicas param uns segundos)..."
  rm -f "$LOG"
  a logcat -v brief > "$LOG" 2>/dev/null &
  LPID=$!
  sleep 1
  a shell am force-stop $PKG
  res="?"
  for i in $(seq 1 60); do
    sleep 2
    if grep -q "status=CONNECTED" "$LOG"; then res=ok; break; fi
    if grep -q -e "invalid_grant" -e "UNRECOVERABLE_ERROR" "$LOG"; then res=erro; break; fi
  done
  kill $LPID 2>/dev/null; wait $LPID 2>/dev/null
  case $res in
    ok)   echo ">> SUCESSO: a Alexa reconectou sozinha. Pode reiniciar o tablet para confirmar." ;;
    erro) echo ">> FALHOU: a Amazon recusou o token. Vincule de novo e rode a opcao 3." ;;
    *)    echo ">> Nao deu para confirmar em 2 minutos. Veja a opcao 2 e teste falando com a Alexa." ;;
  esac
  status
}

# ---------- desfazer ----------
desfazer() {
  precisa || return
  [ "$(a shell id -u | tr -d '\r')" = "0" ] || virar_root || return
  echo "Remove os triggers. No proximo reinicio a Alexa volta ao comportamento original (desvincula)."
  pergunta "Tem certeza?" || return
  sql $CBL "DROP TRIGGER IF EXISTS beto_keep_token; DROP TRIGGER IF EXISTS beto_ignore_dup_insert;"
  sql $MISC "DROP TRIGGER IF EXISTS beto_ignore_dup_insert;"
  echo ">> Triggers removidos."
}

# ---------- atualizar o proprio script pelo GitHub ----------
atualizar_script() {
  echo "Baixando a versao mais nova do GitHub..."
  curl -fsL -o "$HOME/.alexa_novo.sh" "$URL_SCRIPT" || { echo "Falha no download."; return; }
  nova=$(grep -m1 '^VERSAO=' "$HOME/.alexa_novo.sh" | cut -d= -f2)
  if ! [[ "$nova" =~ ^[0-9]+$ ]] || ! head -1 "$HOME/.alexa_novo.sh" | grep -q bash; then
    echo "Arquivo baixado nao parece o script. Nada mudou."; rm -f "$HOME/.alexa_novo.sh"; return
  fi
  if [ "$nova" -le "$VERSAO" ]; then echo ">> Ja esta na versao mais nova ($VERSAO)."; rm -f "$HOME/.alexa_novo.sh"; return; fi
  cp "$0" "$0.v$VERSAO.bak"
  mv "$HOME/.alexa_novo.sh" "$0"
  echo ">> Atualizado da versao $VERSAO para $nova (copia antiga: $0.v$VERSAO.bak). Abrindo de novo..."
  exec bash "$0"
}

while true; do
  echo
  echo "===== ALEXA DO PAINEL (v$VERSAO) ===== ${DEV:+[$DEV]}"
  echo " 1) Conectar no tablet (pede root)"
  echo " 2) Ver se a Alexa esta corrigida"
  echo " 3) Vincular a Alexa e corrigir (passo a passo)"
  echo " 4) Desfazer a correcao"
  echo " 5) Testar: reiniciar so o app da Alexa"
  echo " 6) Atualizar este script (GitHub)"
  echo " 0) Sair"
  read -r -p "Opcao: " op
  case "$op" in
    1) conectar ;;
    2) status ;;
    3) vincular ;;
    4) desfazer ;;
    5) testar ;;
    6) atualizar_script ;;
    0) exit 0 ;;
  esac
done
