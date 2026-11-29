#!/bin/bash
# =====================================================
#  PC Health — Mac компьютерийн эрүүл мэнд шалгагч
#  Аюулгүй хувилбар: шалгана, мэдэгдэнэ, зөвхөн аюулгүй засвар хийнэ.
#  macOS-ын bash 3.2 дээр ажиллахаар бичсэн.
#  Гараар бүх шалгалтыг ажиллуулах:  bash pc-health.sh --full
# =====================================================
VERSION=2

# ---------- АНХНЫ ТОХИРГОО ----------
# Энд биш, ~/.pchealth/config файлд өөрчилнө (шинэчлэл гарахад тохиргоо устахгүй).
MODE="notify"          # notify = зөвхөн мэдэгдэнэ, fix = аюулгүй засвар хийнэ
DISK_LIMIT=90          # Диск % -иас их дүүрвэл анхааруулна
RAM_FREE_MIN=10        # Чөлөөт RAM % -иас бага бол
CPU_LIMIT=90           # CPU ачаалал % -иас их бол
BATTERY_MIN=20         # Батерей % -иас бага (цэнэглээгүй үед) бол
BATTERY_HEALTH_MIN=80  # Батерейн багтаамж % -иас муудвал
TRASH_LIMIT_GB=2       # Хогийн сав (Trash) хэдэн GB-аас их бол
UPTIME_DAYS=14         # Хэдэн хоног restart хийгээгүй бол
TEMP_DAYS=7            # fix горимд: хэдээс дээш хоногийн temp файлыг цэвэрлэх
ASK_AI=true            # Асуудал гарвал "ChatGPT-ээс асуух" цонх
AI_COOLDOWN_HOURS=6
AUTO_UPDATE=true       # Шинэ хувилбар гарвал өөрөө шинэчлэгдэнэ
APPS=()                # fix горимд унтарвал дахин асаах програмууд

MSG_URL="https://raw.githubusercontent.com/davaajargal803-a11y/pc-health-messages/main/messages.txt"
UPDATE_URL="https://raw.githubusercontent.com/davaajargal803-a11y/pc-health-messages/main/app"
# --------------------------------------

PATH="/usr/bin:/bin:/usr/sbin:/sbin:$PATH"
APP_DIR="$HOME/.pchealth"
CONFIG_FILE="$APP_DIR/config"
LOG_DIR="$HOME/Library/Logs/PCHealth"
LOG_FILE="$LOG_DIR/health.log"
mkdir -p "$LOG_DIR" "$APP_DIR"

FULL=false
[ "$1" = "--full" ] && FULL=true

WARNINGS=()
FIXES=()

log() { echo "$(date '+%Y-%m-%d %H:%M:%S') | $1" >> "$LOG_FILE"; }
is_number() { case "$1" in ''|*[!0-9]*) return 1 ;; *) return 0 ;; esac; }
trim() { printf '%s' "$1" | tr -d '\r' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//;s/^"//;s/"$//'; }

notify() {
  # Текстийг argv-р дамжуулдаг тул хашилт (") орсон ч эвдрэхгүй
  osascript -e 'on run argv' \
            -e 'display notification (item 2 of argv) with title (item 1 of argv)' \
            -e 'end run' "$1" "$2" </dev/null >/dev/null 2>&1
}

# Хугацааны шалгалт: "$1" нэртэй ажил $2 цагаас өмнө хийгдсэн бол 1 буцаана
due() {
  local F="$LOG_DIR/.last_$1" NOW LAST
  NOW=$(date +%s)
  LAST=$(cat "$F" 2>/dev/null)
  if [ "$FULL" != "true" ] && is_number "$LAST" && [ $((NOW - LAST)) -lt $(($2 * 3600)) ]; then
    return 1
  fi
  echo "$NOW" > "$F"
  return 0
}

# ---------- Тохиргоо унших (аюулгүй: зөвхөн зөвшөөрсөн түлхүүрүүд, код ажиллуулахгүй) ----------
load_config() {
  [ -f "$CONFIG_FILE" ] || return 0
  local K V
  while IFS='=' read -r K V; do
    K=$(printf '%s' "$K" | tr -d ' \r')
    case "$K" in ''|\#*) continue ;; esac
    V=$(trim "$V")
    case "$K" in
      MODE) case "$V" in notify|fix) MODE="$V" ;; esac ;;
      DISK_LIMIT|RAM_FREE_MIN|CPU_LIMIT|BATTERY_MIN|BATTERY_HEALTH_MIN|TRASH_LIMIT_GB|UPTIME_DAYS|TEMP_DAYS|AI_COOLDOWN_HOURS)
        is_number "$V" && printf -v "$K" '%s' "$V" ;;
      ASK_AI|AUTO_UPDATE) case "$V" in true|false) printf -v "$K" '%s' "$V" ;; esac ;;
      MSG_URL|UPDATE_URL) case "$V" in https://*|"") printf -v "$K" '%s' "$V" ;; esac ;;
      APPS)
        APPS=()
        local OLD_IFS="$IFS" A
        IFS=','; for A in $V; do A=$(trim "$A"); [ -n "$A" ] && APPS+=("$A"); done; IFS="$OLD_IFS" ;;
    esac
  done < "$CONFIG_FILE"
}
load_config

# Лог 1MB-аас томорвол хуучныг нөөцлөөд шинээр эхэлнэ
if [ -f "$LOG_FILE" ] && [ "$(wc -c < "$LOG_FILE")" -gt 1048576 ]; then
  mv "$LOG_FILE" "$LOG_FILE.old"
fi

log "===== Шалгалт эхэллээ (v$VERSION, горим: $MODE) ====="

# ================= ЦАГ ТУТМЫН ШАЛГАЛТ =================

# 1. Диск
DISK_PATH="/"
[ -d /System/Volumes/Data ] && DISK_PATH="/System/Volumes/Data"
DISK=$(df "$DISK_PATH" | awk 'NR==2 {gsub("%","",$5); print $5}')
if is_number "$DISK"; then
  FREE_GB=$(df -k "$DISK_PATH" | awk 'NR==2 {printf "%.1f", $4/1048576}')
  log "Диск: ${DISK}% дүүрсэн (${FREE_GB} GB сул)"
  if [ "$DISK" -ge "$DISK_LIMIT" ]; then
    # Юу их зай эзэлж байгааг зөвлөгөө болгож нэмнэ
    CACHE_KB=$(du -sk "$HOME/Library/Caches" 2>/dev/null | awk '{print $1}')
    TIP=""
    if is_number "$CACHE_KB" && [ "$CACHE_KB" -ge 1048576 ]; then
      TIP=" Cache: $(awk -v k="$CACHE_KB" 'BEGIN{printf "%.1f", k/1048576}') GB."
    fi
    WARNINGS+=("Диск ${DISK}% дүүрсэн, ${FREE_GB} GB л үлдлээ.${TIP}")
  fi
else
  log "Диск: уншиж чадсангүй"
fi

# 2. RAM (чөлөөт хувь)
RAM_FREE=$(memory_pressure 2>/dev/null | awk -F': ' '/free percentage/ {gsub("%","",$2); print $2}')
if is_number "$RAM_FREE"; then
  log "RAM: ${RAM_FREE}% чөлөөтэй"
  [ "$RAM_FREE" -lt "$RAM_FREE_MIN" ] && WARNINGS+=("RAM бага: ${RAM_FREE}% л чөлөөтэй")
else
  log "RAM: уншиж чадсангүй"
fi

# 3. CPU (2 удаа хэмжээд сүүлийнхийг авна — эхнийх нь буруу гардаг)
IDLE=$(top -l 2 -n 0 2>/dev/null | grep "CPU usage" | tail -1 | awk '{gsub("%","",$7); print int($7)}')
if is_number "$IDLE"; then
  CPU=$((100 - IDLE))
  log "CPU: ${CPU}% ачаалалтай"
  [ "$CPU" -ge "$CPU_LIMIT" ] && WARNINGS+=("CPU ачаалал өндөр: ${CPU}%")
else
  log "CPU: уншиж чадсангүй"
fi

# 4. Интернэт
if ping -c 2 -t 5 1.1.1.1 >/dev/null 2>&1; then
  log "Интернэт: холбогдсон"
  ONLINE=true
else
  log "Интернэт: холболтгүй"
  WARNINGS+=("Интернэт холболтгүй байна")
  ONLINE=false
fi

# 5. Батерейн цэнэг (зөөврийн Mac-д л байна)
BATT_INFO=$(pmset -g batt 2>/dev/null)
BATT=$(echo "$BATT_INFO" | grep -Eo '[0-9]+%' | head -1 | tr -d '%')
if is_number "$BATT"; then
  log "Батерей: ${BATT}%"
  if [ "$BATT" -lt "$BATTERY_MIN" ] && ! echo "$BATT_INFO" | grep -q "AC Power"; then
    WARNINGS+=("Батерей бага: ${BATT}%. Цэнэглээрэй")
  fi
fi

# ================= ӨДӨРТ 1 УДААГИЙН ШАЛГАЛТ =================
if due daily 24; then
  log "--- Өдрийн шалгалт ---"

  # 6. Аюулгүй байдал
  FV=$(fdesetup status 2>/dev/null)
  case "$FV" in
    *"is On"*)  log "FileVault (дискний шифрлэлт): асаалттай" ;;
    *"is Off"*) log "FileVault: унтраалттай"
                WARNINGS+=("FileVault унтраалттай: Mac алдагдвал файлыг тань хэн ч уншиж чадна") ;;
  esac

  FW=$(/usr/libexec/ApplicationFirewall/socketfilterfw --getglobalstate 2>/dev/null)
  case "$FW" in
    *disabled*|*"State = 0"*) log "Firewall: унтраалттай"
                              WARNINGS+=("Firewall унтраалттай байна") ;;
    *enabled*|*"State = 1"*|*"State = 2"*) log "Firewall: асаалттай" ;;
  esac

  SIP=$(csrutil status 2>/dev/null)
  case "$SIP" in
    *disabled*) log "SIP (системийн хамгаалалт): унтраалттай"
                WARNINGS+=("Системийн хамгаалалт (SIP) унтраалттай байна") ;;
    *enabled*)  log "SIP: асаалттай" ;;
  esac

  GK=$(spctl --status 2>/dev/null)
  case "$GK" in
    *disabled*) log "Gatekeeper: унтраалттай"
                WARNINGS+=("Gatekeeper унтраалттай: аюултай програм суух эрсдэлтэй") ;;
    *enabled*)  log "Gatekeeper: асаалттай" ;;
  esac

  # 7. Батерейн эрүүл мэнд
  PWR=$(system_profiler SPPowerDataType 2>/dev/null)
  CYCLES=$(echo "$PWR" | awk -F': ' '/Cycle Count/ {print $2; exit}' | tr -cd '0-9')
  COND=$(echo "$PWR" | awk -F': ' '/Condition/ {print $2; exit}' | tr -d '\r')
  MAXCAP=$(echo "$PWR" | awk -F': ' '/Maximum Capacity/ {print $2; exit}' | tr -cd '0-9')
  if [ -n "$CYCLES$COND$MAXCAP" ]; then
    log "Батерейн эрүүл мэнд: ${MAXCAP:-?}%, цикл ${CYCLES:-?}, төлөв ${COND:-?}"
    if is_number "$MAXCAP" && [ "$MAXCAP" -lt "$BATTERY_HEALTH_MIN" ]; then
      WARNINGS+=("Батерей муудсан: багтаамж ${MAXCAP}% болсон")
    elif [ -n "$COND" ] && [ "$COND" != "Normal" ]; then
      WARNINGS+=("Батерейн төлөв: $COND. Үйлчилгээнд үзүүлэх шаардлагатай байж магадгүй")
    fi
  fi

  # 8. Хогийн сав (зарим Mac дээр зөвшөөрөлгүй бол алгасна)
  TRASH_KB=$(du -sk "$HOME/.Trash" 2>/dev/null | awk '{print $1}')
  if is_number "$TRASH_KB"; then
    TRASH_GB=$((TRASH_KB / 1048576))
    log "Хогийн сав: $((TRASH_KB / 1024)) MB"
    [ "$TRASH_GB" -ge "$TRASH_LIMIT_GB" ] && WARNINGS+=("Хогийн сав ${TRASH_GB} GB дүүрсэн. Empty Trash хийвэл зай чөлөөлнө")
  fi

  # 9. Restart хийгээгүй хугацаа
  BOOT=$(sysctl -n kern.boottime 2>/dev/null | awk -F'[ ,]+' '{for(i=1;i<=NF;i++) if($i=="sec") {print $(i+2); exit}}')
  if is_number "$BOOT"; then
    UP_DAYS=$(( ($(date +%s) - BOOT) / 86400 ))
    log "Асаалттай хугацаа: ${UP_DAYS} хоног"
    [ "$UP_DAYS" -ge "$UPTIME_DAYS" ] && WARNINGS+=("${UP_DAYS} хоног restart хийгээгүй байна. Restart хийвэл хурдан болно")
  fi
fi

# ================= АЮУЛГҮЙ ЗАСВАР (зөвхөн MODE="fix") =================
if [ "$MODE" = "fix" ]; then
  # Зөвхөн таны өөрийн, $TEMP_DAYS хоногоос хуучин temp файл
  ME=$(id -un)
  TMP_DIR=$(getconf DARWIN_USER_TEMP_DIR 2>/dev/null)
  if [ -n "$TMP_DIR" ] && [ -d "$TMP_DIR" ]; then
    COUNT=$(find "$TMP_DIR" -type f -user "$ME" -mtime +"$TEMP_DAYS" 2>/dev/null | wc -l | tr -d ' ')
    if is_number "$COUNT" && [ "$COUNT" -gt 0 ]; then
      find "$TMP_DIR" -type f -user "$ME" -mtime +"$TEMP_DAYS" -delete 2>/dev/null
      FIXES+=("${COUNT} хуучин temp файл цэвэрлэлээ")
    fi
  fi

  # Унтарсан програмыг дахин асаах
  for APP in "${APPS[@]}"; do
    [ -z "$APP" ] && continue
    if ! pgrep -xq "$APP"; then
      if open -a "$APP" >/dev/null 2>&1; then
        FIXES+=("$APP унтарсан байсныг дахин асаалаа")
      else
        WARNINGS+=("$APP асаж чадсангүй")
      fi
    fi
  done
fi

# ================= ЭЗНЭЭС ИРСЭН МЕССЕЖ =================
# messages.txt мөр бүр:  ID|ХЭНД|Мессеж   (ХЭНД = ALL эсвэл төхөөрөмжийн ID)
# Мессежийг зөвхөн ХАРУУЛНА, хэзээ ч команд болгож ажиллуулахгүй (аюулгүй).
DEVICE_ID_FILE="$APP_DIR/device-id"
if [ ! -s "$DEVICE_ID_FILE" ]; then
  uuidgen 2>/dev/null | cut -c1-8 | tr 'A-Z' 'a-z' > "$DEVICE_ID_FILE"
fi
DEVICE_ID=$(tr -cd 'a-z0-9' < "$DEVICE_ID_FILE" 2>/dev/null)

case "$MSG_URL" in
  https://*)
    if [ "$ONLINE" = "true" ]; then
      MSG_DATA=$(curl -fsSL --max-time 10 "$MSG_URL" 2>/dev/null)
      SEEN_FILE="$LOG_DIR/.seen_messages"
      touch "$SEEN_FILE"
      SHOWN=0
      while IFS='|' read -r M_ID M_TO M_TEXT; do
        M_ID=$(printf '%s' "$M_ID" | tr -cd 'A-Za-z0-9_-')
        M_TO=$(printf '%s' "$M_TO" | tr -d ' \r')
        M_TEXT=$(printf '%s' "$M_TEXT" | tr -d '\000-\010\013-\037' | cut -c1-300)
        { [ -z "$M_ID" ] || [ -z "$M_TEXT" ]; } && continue
        [ "$M_TO" = "ALL" ] || [ "$M_TO" = "$DEVICE_ID" ] || continue
        grep -qx "$M_ID" "$SEEN_FILE" && continue
        [ "$SHOWN" -ge 3 ] && break   # нэг удаад 3-аас их мессеж харуулахгүй
        osascript -e 'on run argv' \
          -e 'display dialog (item 1 of argv) with title "📩 PC Health мессеж" buttons {"OK"} default button 1 giving up after 300' \
          -e 'end run' "$M_TEXT" </dev/null >/dev/null 2>&1
        echo "$M_ID" >> "$SEEN_FILE"
        log "МЕССЕЖ ($M_ID): $M_TEXT"
        SHOWN=$((SHOWN + 1))
      done <<EOF
$(printf '%s\n' "$MSG_DATA" | grep -v '^[[:space:]]*#')
EOF
    fi
    ;;
esac

# ================= ТАЙЛАН, МЭДЭГДЭЛ =================
for F in "${FIXES[@]}"; do log "ЗАССАН: $F"; done
for W in "${WARNINGS[@]}"; do log "АНХААР: $W"; done

ask_ai() {
  # Анхааруулга бүрийг тоогүйгээр (жишээ нь "Диск % дүүрсэн") харьцуулна.
  # AI_COOLDOWN_HOURS дотор асуусан анхааруулга л байвал дахин асуухгүй.
  local STATE="$LOG_DIR/.ai_asked" NOW W KEY T NEWFOUND=false TMP_STATE
  NOW=$(date +%s)
  touch "$STATE"
  for W in "${WARNINGS[@]}"; do
    KEY=$(printf '%s' "$W" | tr -d '0-9.,')
    T=$(awk -F'\t' -v k="$KEY" '$2==k {print $1}' "$STATE" | tail -1)
    if ! is_number "$T" || [ $((NOW - T)) -ge $((AI_COOLDOWN_HOURS * 3600)) ]; then
      NEWFOUND=true
    fi
  done
  [ "$NEWFOUND" = "true" ] || return 1
  # Асуусан цагийг шинэчилнэ (хуучин мөрүүдийг хасна)
  TMP_STATE="$STATE.tmp"
  awk -F'\t' -v now="$NOW" -v cd="$((AI_COOLDOWN_HOURS * 3600))" 'now-$1 < cd' "$STATE" > "$TMP_STATE"
  for W in "${WARNINGS[@]}"; do
    printf '%s\t%s\n' "$NOW" "$(printf '%s' "$W" | tr -d '0-9.,')" >> "$TMP_STATE"
  done
  mv "$TMP_STATE" "$STATE"

  local ANSWER
  ANSWER=$(osascript -e 'on run argv' \
    -e 'display dialog (item 1 of argv) with title "⚠️ PC Health" buttons {"Хаах", "ChatGPT-ээс асуух"} default button 2 giving up after 120' \
    -e 'end run' "Асуудал илэрлээ: $1" </dev/null 2>/dev/null)
  case "$ANSWER" in *"ChatGPT"*) ;; *) return 0 ;; esac

  local OS_VER PROMPT URL
  OS_VER=$(sw_vers -productVersion 2>/dev/null)
  PROMPT="Миний Mac (macOS $OS_VER) компьютерт дараах асуудал илэрлээ: $1 Шалтгааныг нь энгийнээр тайлбарлаад, аюулгүйгээр засах алхмуудыг монгол хэлээр дугаарлан зааж өгнө үү."
  printf '%s' "$PROMPT" | pbcopy 2>/dev/null   # Нөөц: clipboard-д хуулна
  URL="https://chatgpt.com/?q=$(printf '%s' "$PROMPT" | perl -pe 's/([^A-Za-z0-9\-._~])/sprintf("%%%02X", ord($1))/ge')"
  open "$URL" >/dev/null 2>&1
  log "ChatGPT нээлээ"
  return 0
}

# Ижил асуудлыг байнга ChatGPT-ээр асуухгүйн тулд мессежийг тоогүйгээр харьцуулна
if [ ${#WARNINGS[@]} -gt 0 ]; then
  MSG=$(printf '%s ' "${WARNINGS[@]}")
  if [ "$ASK_AI" = "true" ] && ask_ai "$MSG"; then
    :
  else
    notify "⚠️ PC Health" "$MSG"
  fi
elif [ ${#FIXES[@]} -gt 0 ]; then
  MSG=$(printf '%s. ' "${FIXES[@]}")
  notify "✅ PC Health" "$MSG"
fi

[ ${#WARNINGS[@]} -eq 0 ] && log "Бүх зүйл хэвийн ✅"

# ================= АВТОМАТ ШИНЭЧЛЭЛ (6 цаг тутам) =================
# Зөвхөн суулгасан хувилбар (~/.pchealth/pc-health.sh) өөрийгөө шинэчилнэ.
# Хамгаалалт: SHA-256 тохирох, синтакс зөв, хувилбарын дугаар таарах ёстой.
SELF="$APP_DIR/pc-health.sh"
if [ "$AUTO_UPDATE" = "true" ] && [ "$ONLINE" = "true" ] && [ "$0" = "$SELF" ] && \
   case "$UPDATE_URL" in https://*) true ;; *) false ;; esac && due update 6; then
  INFO=$(curl -fsSL --max-time 10 "$UPDATE_URL/version.txt" 2>/dev/null | head -1 | tr -d '\r')
  NEW_VER=$(echo "$INFO" | awk '{print $1}')
  NEW_SHA=$(echo "$INFO" | awk '{print $2}' | tr 'A-F' 'a-f')
  if is_number "$NEW_VER" && [ "$NEW_VER" -gt "$VERSION" ] && \
     [ "${#NEW_SHA}" -eq 64 ] && [ -z "$(printf '%s' "$NEW_SHA" | tr -d '0-9a-f')" ]; then
    TMP_NEW=$(mktemp "$APP_DIR/update.XXXXXX")
    if curl -fsSL --max-time 30 "$UPDATE_URL/pc-health.sh" -o "$TMP_NEW" 2>/dev/null && \
       [ "$(shasum -a 256 "$TMP_NEW" | awk '{print $1}')" = "$NEW_SHA" ] && \
       bash -n "$TMP_NEW" 2>/dev/null && \
       grep -qx "VERSION=$NEW_VER" "$TMP_NEW"; then
      cp "$SELF" "$SELF.bak"
      chmod +x "$TMP_NEW"
      mv "$TMP_NEW" "$SELF"   # шинэ файл тул одоо ажиллаж буй скриптийг эвдэхгүй
      log "ШИНЭЧЛЭЛ: v$VERSION → v$NEW_VER"
      notify "🔄 PC Health" "v$NEW_VER хувилбар болж шинэчлэгдлээ"
    else
      rm -f "$TMP_NEW"
      log "Шинэчлэл: v$NEW_VER шалгалтад тэнцээгүй, алгаслаа"
    fi
  fi
fi

log "===== Дууслаа ====="

# Гараар ажиллуулахад сүүлийн тайланг дэлгэцэнд харуулна
if [ -t 1 ]; then
  echo ""
  awk '/===== Шалгалт эхэллээ/ {buf=""} {buf=buf $0 "\n"} END {printf "%s", buf}' "$LOG_FILE"
fi
exit 0
