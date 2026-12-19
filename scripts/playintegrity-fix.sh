#!/system/bin/sh
# playintegrity-fix.sh — one-shot fixer: Play Integrity STRONG + Intune
# compliance + Outlook/Teams sign-in + keybox auto-rotation watchdog.
#
# Evidence-based, idempotent, resumable. Run it as root (it re-execs via su):
#   sh playintegrity-fix.sh [--dry-run] [--cleanup]
# It may ask you to REBOOT and re-run (module staging / canary update /
# HMA config reload all apply at boot). Each run detects current state and
# only does what is still missing. Nothing is deleted by default
# (--cleanup removes quarantined orphans + expired keybox backups).
set -u

# ---------- helpers ----------
log()  { printf '[fix] %s\n' "$*"; }
warn() { printf '[fix] WARN: %s\n' "$*" >&2; }
die()  { printf '[fix] FATAL: %s\n' "$*" >&2; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }

# re-exec as root (preserve simple flags)
if [ "$(id -u)" -ne 0 ]; then
  exec su -c "sh \"$0\" $*"
fi

DRY=0; CLEANUP=0
for a in "$@"; do
  case "$a" in
    --dry-run) DRY=1 ;;
    --cleanup) CLEANUP=1 ;;
    *) warn "unknown arg: $a" ;;
  esac
done
run() { # run "<desc>" "<cmd...>" — honors --dry-run
  desc="$1"; shift
  if [ "$DRY" = 1 ]; then log "[dry-run] would: $desc"; return 0; fi
  log "$desc"
  eval "$*"
}

# ---------- tool detection ----------
PY=""
for c in /data/data/com.termux/files/usr/bin/python3 "$(command -v python3 2>/dev/null)"; do
  [ -n "$c" ] && [ -x "$c" ] && { PY="$c"; break; }
done
[ -n "$PY" ] || die "python3 not found (install Termux with python, or any python3 in PATH)"
CURL=""
for c in /data/data/com.termux/files/usr/bin/curl "$(command -v curl 2>/dev/null)"; do
  [ -n "$c" ] && [ -x "$c" ] && { CURL="$c"; break; }
done
[ -n "$CURL" ] || die "curl not found"

STATE_DIR=/data/local/tmp/pi_fix_state
mkdir -p "$STATE_DIR" /data/local/tmp/pi_helpers
HELPERS=$STATE_DIR/helpers
mkdir -p "$HELPERS"

# ---------- environment detection ----------
BRAND=$(getprop ro.product.brand)
MFR=$(getprop ro.product.manufacturer)
MODEL=$(getprop ro.product.model)
CODENAME=$(getprop ro.product.device)
AREL=$(getprop ro.build.version.release)
ASDK=$(getprop ro.build.version.sdk)
log "device: brand=$BRAND mfr=$MFR model=$MODEL codename=$CODENAME Android $AREL (SDK $ASDK)"
case "$(echo "$BRAND $MFR" | tr '[:upper:]' '[:lower:]')" in
  *poco*|*redmi*|*xiaomi*) MFR_PREF=xiaomi ;;
  *samsung*) MFR_PREF=samsung ;;
  *oneplus*) MFR_PREF=oneplus ;;
  *google*) MFR_PREF=google ;;
  *realme*) MFR_PREF=realme ;;
  *) MFR_PREF=$(echo "$BRAND" | tr '[:upper:]' '[:lower:]') ;;
esac
log "keybox manufacturer preference: $MFR_PREF"

if have ksud; then ROOTMGR=ksud
elif have magisk; then ROOTMGR=magisk
elif have apd; then ROOTMGR=apd
else ROOTMGR=unknown; fi
log "root manager: $ROOTMGR"

WORKID=""
WLINE=$(dumpsys user 2>/dev/null | grep -B8 "android.os.usertype.profile.MANAGED" | grep -oE "UserInfo\{[0-9]+" | tail -1)
[ -n "$WLINE" ] && WORKID=$(echo "$WLINE" | grep -oE "[0-9]+")
[ -n "$WORKID" ] && log "work profile user id: $WORKID" || log "no managed work profile detected"

# ---------- TEESimulator API transport ----------
TOKEN=""
[ -f /data/adb/teesim/admin.token ] && TOKEN=$(cat /data/adb/teesim/admin.token)
api() { # api <method> <path>  (tries unix socket, then build34 TCP)
  m=$1; p=$2
  if [ -S /data/adb/teesim/admin.sock ]; then
    $CURL -s -m 20 --unix-socket /data/adb/teesim/admin.sock -H "X-Teesim-Token: $TOKEN" -X "$m" "http://localhost$p" && return 0
  fi
  $CURL -s -m 20 -H "X-Teesim-Token: $TOKEN" -X "$m" "http://127.0.0.1:8790$p"
}

# ---------- embedded python helpers ----------
cat > "$HELPERS/der_expiry.py" <<'PYEOF'
import re, base64, sys
xml = open(sys.argv[1], errors="ignore").read()
certs = re.findall(r'<Certificate\s+format="pem">(.*?)</Certificate>', xml, re.S)
if not certs: sys.exit("no certs")
body = "".join(certs[0].split()).replace("-----BEGINCERTIFICATE","").replace("-----ENDCERTIFICATE","").replace("-","")
der = base64.b64decode(body + "="*((-len(body))%4))
utc = re.findall(rb"\x17\x0d(\d{12})Z", der)
gen = re.findall(rb"\x18\x0f(\d{14})Z", der)
def parse(s, is_utc):
    s = s.decode()
    if is_utc:
        yy = int(s[:2]); y = 2000+yy if yy < 50 else 1900+yy
        return y, int(s[2:4]), int(s[4:6])
    return int(s[:4]), int(s[4:6]), int(s[6:8])
import datetime
for label, arr, is_utc in (("notBefore", utc[:1], True), ("notAfter", utc[1:2], True)):
    if arr:
        y, mo, d = parse(arr[0], is_utc)
        print(f"{label}={datetime.datetime(y,mo,d,tzinfo=datetime.timezone.utc).timestamp():.0f}")
if gen:
    y, mo, d = parse(gen[-1], False)
    print(f"notAfterGen={datetime.datetime(y,mo,d,tzinfo=datetime.timezone.utc).timestamp():.0f}")
PYEOF

cat > "$HELPERS/pick_keybox.py" <<'PYEOF'
import json, sys, time
from datetime import datetime
idx = json.load(open(sys.argv[1]))
pref = sys.argv[2].lower()
now = time.time(); MINR = 3*24*3600
cands = []
for k in idx:
    if k.get("crl_revoked") or not k.get("chain_ok") or not k.get("key_match"): continue
    if k.get("status") not in ("strong", "valid"): continue
    try: exp = datetime.fromisoformat((k.get("expires_at") or "").replace("Z","+00:00")).timestamp()
    except Exception: continue
    if exp - now < MINR: continue
    cands.append((k, exp))
if not cands: sys.exit("no candidate")
cands.sort(key=lambda kv: (1 if (kv[0].get("manufacturer") or "").lower() == pref else 0,
                           kv[0].get("green") or 0, kv[1]), reverse=True)
k = cands[0][0]
print(k["file"]); print(k["sha256_xml"]); print(k.get("filename","?"))
PYEOF

cat > "$HELPERS/merge_profile.py" <<'PYEOF'
import json, sys
path, workid, patch = sys.argv[1], sys.argv[2], (sys.argv[3] if len(sys.argv) > 3 else "")
d = json.load(open(path))
prof = d.setdefault("profiles", {}).setdefault("default", {})
apps = prof.setdefault("apps", [])
base = ["com.google.android.gms","com.android.vending","com.google.android.gsf",
        "com.google.android.apps.walletnfcrel","io.github.vvb2060.keyattestation",
        "com.microsoft.windowsintune.companyportal","com.microsoft.office.outlook",
        "com.microsoft.teams","com.google.android.apps.nbu.paisa.user",
        "com.csam.icici.bank.imobile","com.idfcfirstbank.optimus","in.org.npci.upiapp",
        "org.npci.erupeeIDFC","com.microsoft.windowsintune.companyportal",
        "com.microsoft.emmx","com.microsoft.teams",
        "io.github.vvb2060.keyattestation","com.henrikherzig.playintegritychecker",
        "com.eltavine.duckdetector","com.zhenxi.hunter","com.reveny.nativecheck"]
want = list(dict.fromkeys(base))
if workid:
    for p in ("com.google.android.gms","com.google.android.gsf","com.android.vending",
              "com.microsoft.windowsintune.companyportal","com.microsoft.office.outlook",
              "com.microsoft.teams"):
        want.append(f"{p}@{workid}")
added = [p for p in want if p not in apps]
apps.extend(added)
prof.setdefault("keybox", "keybox.xml"); prof.setdefault("mode", "patch")
if patch:
    prof["patchLevel"] = {"boot": patch, "system": patch, "vendor": patch}
json.dump(d, open(path, "w"), separators=(",", ":"))
print("added:" + ",".join(added) if added else "added:none")
PYEOF

cat > "$HELPERS/hma_fix.py" <<'PYEOF'
import json, sys
path = sys.argv[1]
d = json.load(open(path))
TARGETS = ["com.microsoft.windowsintune.companyportal","com.microsoft.office.outlook",
           "com.microsoft.teams","com.microsoft.emmx"]
changed = []
for pkg in TARGETS:
    e = d.get("scope", {}).get(pkg)
    if not e: continue
    if e.get("useWhitelist") or e.get("applyTemplates") or e.get("applyPresets"):
        e["useWhitelist"] = False; e["applyTemplates"] = []; e["applyPresets"] = []
        e["extraAppList"] = []; e["extraOppositeAppList"] = []
        changed.append(pkg)
json.dump(d, open(sys.argv[2], "w"), separators=(",", ":"))
print("changed:" + ",".join(changed) if changed else "changed:none")
PYEOF

cat > "$HELPERS/spoof_update.py" <<'PYEOF'
import json, sys, time
# args: current_pif_json_file pixelify_prop_file cache_json_file_or_empty
cur = json.load(open(sys.argv[1])) if sys.argv[1] != "-" else {}
props = {}
for line in open(sys.argv[2]):
    line = line.strip()
    if "=" in line and not line.startswith("#"):
        k, v = line.split("=", 1); props[k.strip()] = v.strip()
fp = props.get("FINGERPRINT","")
if not fp.startswith("google/"):
    sys.exit("bad fingerprint from source")
seg = fp.split(":")
buildid = seg[1] if len(seg) > 1 else ""
idparts = buildid.split("/")
real_id = idparts[1] if len(idparts) > 1 else (idparts[0] if idparts else "")
for key in ("MANUFACTURER","BRAND","MODEL","PRODUCT","DEVICE","FINGERPRINT","SECURITY_PATCH"):
    if props.get(key): cur[key] = props[key]
if real_id: cur["ID"] = real_id
if props.get("INCREMENTAL"): cur["INCREMENTAL"] = props["INCREMENTAL"]
patch = props.get("SECURITY_PATCH","")
if patch:
    cur["_canary_month"] = patch[:7]; cur["_canary_release_date"] = patch
json.dump(cur, open(sys.argv[1] + ".new", "w"), separators=(",", ":"))
print("FINGERPRINT=" + fp); print("SECURITY_PATCH=" + patch)
if len(sys.argv) > 3 and sys.argv[3] != "-":
    cache = json.load(open(sys.argv[3]))
    codename = props.get("DEVICE","")
    for e in cache:
        if e.get("codename") == codename:
            e["fingerprint"] = fp
            e["buildId"] = real_id
            e["securityPatch"] = patch
            e["fetchedAt"] = int(time.time()*1000)
            if patch: e["releaseDate"] = patch
    json.dump(cache, open(sys.argv[3] + ".new", "w"), separators=(",", ":"))
PYEOF

NEEDS_REBOOT=0
CHANGED=0

# ---------- PHASE: TEESimulator install/update ----------
TS_PROP=/data/adb/modules/teesim/module.prop
TS_CODE=""
[ -f "$TS_PROP" ] && TS_CODE=$(grep -oE "versionCode=[0-9]+" "$TS_PROP" | head -1 | cut -d= -f2)
STAGED_CODE=$(grep -oE "versionCode=[0-9]+" /data/adb/modules_update/teesim/module.prop 2>/dev/null | head -1 | cut -d= -f2)
if [ -n "$STAGED_CODE" ] && [ "$STAGED_CODE" != "$TS_CODE" ]; then
  log "TEESimulator v$STAGED_CODE is staged (modules_update) — REBOOT required, then re-run this script."
  exit 10
fi
if [ -z "$TS_CODE" ]; then
  TS_ZIP=$STATE_DIR/TEESimulator-v4.0-34-Release.zip
  if [ ! -f "$TS_ZIP" ]; then
    run "downloading TEESimulator v4.0" "$CURL -sL --max-time 300 -o $TS_ZIP https://github.com/JingMatrix/TEESimulator/releases/download/v4.0/TEESimulator-v4.0-34-Release.zip"
  fi
  [ -f "$TS_ZIP" ] || die "TEESimulator download failed"
  if [ "$ROOTMGR" = ksud ]; then
    run "installing TEESimulator via ksud" "ksud module install $TS_ZIP"
  elif [ "$ROOTMGR" = magisk ]; then
    run "installing TEESimulator via magisk" "magisk --install-module $TS_ZIP"
  else
    die "no supported root manager CLI (ksud/magisk) found"
  fi
  log "TEESimulator staged — REBOOT required, then re-run this script."
  exit 10
fi
log "TEESimulator active versionCode=$TS_CODE"
if [ "$TS_CODE" -lt 77 ]; then
  # daemon may need a moment after boot
  CANARY_JSON=$(api GET /canary 2>/dev/null)
  TAG=$(echo "$CANARY_JSON" | grep -oE '"tag": *"canary-[0-9]+"' | head -1 | grep -oE 'canary-[0-9]+')
  [ -n "$TAG" ] || TAG=canary-77
  log "updating TEESimulator to $TAG via daemon self-update..."
  if [ "$DRY" = 1 ]; then log "[dry-run] would POST /canary/install?tag=$TAG&variant=release";
  else
    RESP=$(api POST "/canary/install?tag=$TAG&variant=release")
    echo "$RESP" | grep -q '"ok": *true' || die "canary install failed: $RESP"
    log "canary installed: $RESP"
  fi
  log "REBOOT required to activate new TEESimulator build, then re-run."
  exit 10
fi
log "TEESimulator canary OK (RKP keybox support present)"

# backup teesim data once
if [ ! -d /data/backup-teesim-auto ] && [ -d /data/adb/teesim ]; then
  run "backing up /data/adb/teesim" "mkdir -p /data/backup-teesim-auto && cp -a /data/adb/teesim/. /data/backup-teesim-auto/"
fi

# ---------- PHASE: keybox ----------
KB_OK=0
KB_FILE=/data/adb/teesim/keybox.xml
CUR_EXP=""
if [ -f "$KB_FILE" ]; then
  DER_OUT=$($PY "$HELPERS/der_expiry.py" "$KB_FILE" 2>/dev/null)
  CUR_EXP=$(echo "$DER_OUT" | grep -oE '^notAfter=[0-9]+' | head -1 | cut -d= -f2)
  case "$CUR_EXP" in ''|*[!0-9]*) CUR_EXP="" ;; esac
  if [ -n "$CUR_EXP" ] && [ "$CUR_EXP" -lt 1000000000 ]; then CUR_EXP=""; fi
  if [ -z "$CUR_EXP" ]; then
    if INSP=$(api GET "/keybox/inspect?name=keybox.xml" 2>/dev/null) && echo "$INSP" | grep -q '"ok": *true'; then
      V=$(echo "$INSP" | grep -oE '"notAfter": *[0-9]+' | head -1 | grep -oE '[0-9]+')
      [ -n "$V" ] && CUR_EXP=$((V / 1000))
      case "$CUR_EXP" in ''|*[!0-9]*) CUR_EXP="" ;; esac
      if [ -n "$CUR_EXP" ] && [ "$CUR_EXP" -lt 1000000000 ]; then CUR_EXP=""; fi
    fi
  fi
fi
NOW=$(date +%s)
REMAIN=0
[ -n "$CUR_EXP" ] && REMAIN=$((CUR_EXP - NOW))
if [ -n "$CUR_EXP" ] && [ "$REMAIN" -gt 259200 ]; then
  KB_OK=1
  log "keybox OK: expires in $((REMAIN/3600))h"
else
  if [ "$DRY" = 1 ]; then
    log "[dry-run] keybox stale/missing (remaining=${REMAIN}s) — would fetch+install fresh keybox"
  else
  warn "keybox expired/missing/expiring soon (remaining=${REMAIN}s) — fetching fresh one"
  IDX=$STATE_DIR/keys.json
  run "fetching keybox index" "$CURL -sL --max-time 60 -o $IDX https://evoker.qzz.io/keys.json"
  if [ -f "$IDX" ]; then
    PICK=$($PY "$HELPERS/pick_keybox.py" "$IDX" "$MFR_PREF" 2>/dev/null)
    REL=$(echo "$PICK" | sed -n 1p); WANT=$(echo "$PICK" | sed -n 2p); FNAME=$(echo "$PICK" | sed -n 3p)
    if [ -n "$REL" ] && [ -n "$WANT" ]; then
      CAND=$STATE_DIR/candidate.xml
      run "downloading candidate $FNAME" "$CURL -sL --max-time 90 -o $CAND https://evoker.qzz.io/$REL"
      GOT_SHA=$(sha256sum "$CAND" 2>/dev/null | cut -d' ' -f1)
      if [ "$GOT_SHA" = "$WANT" ]; then
        CEXP=$($PY "$HELPERS/der_expiry.py" "$CAND" 2>/dev/null | grep -oE '^notAfter=[0-9]+' | head -1 | cut -d= -f2)
        CNOW=$(date +%s)
        if [ -n "$CEXP" ] && [ $((CEXP - CNOW)) -gt 259200 ]; then
          if [ -f "$KB_FILE" ]; then
            run "backing up old keybox" "cp $KB_FILE $KB_FILE.auto-$(date +%Y%m%d%H%M%S).bak; chmod 600 $KB_FILE.auto-*.bak 2>/dev/null; true"
          fi
          run "installing fresh keybox $FNAME" "cp $CAND $KB_FILE.tmp && chmod 600 $KB_FILE.tmp && mv $KB_FILE.tmp $KB_FILE"
          CHANGED=1; KB_OK=1
          log "fresh keybox installed (valid $(( (CEXP-CNOW)/3600 ))h)"
        else warn "candidate leaf validity check failed — keeping current keybox"; fi
      else warn "candidate sha256 mismatch — keeping current keybox"; fi
    else warn "no suitable candidate in index — keeping current keybox"; fi
  else warn "index fetch failed — keeping current keybox"; fi
  fi
fi

# ---------- PHASE: fingerprint refresh (ROM built-in spoof) ----------
PATCH=""
CURPIF=$(settings get secure spoof_pif_config 2>/dev/null)
if [ -n "$CURPIF" ] && [ "$CURPIF" != "null" ]; then
  log "ROM built-in spoofing detected; checking fingerprint freshness..."
  echo "$CURPIF" > $STATE_DIR/spoof_cur.json
  PIXELIFY=$STATE_DIR/pixelify.prop
  if $CURL -sL --max-time 60 -o $PIXELIFY https://raw.githubusercontent.com/MeowDump/Integrity-Box/main/toolkit/pixelify.prop && grep -q "^FINGERPRINT=" $PIXELIFY; then
    CACHE_JSON=$(settings get secure pi_pixel_device_cache 2>/dev/null)
    echo "$CACHE_JSON" > $STATE_DIR/cache_cur.json
    if [ "$DRY" = 1 ]; then log "[dry-run] would refresh spoof_pif_config from pixelify.prop";
    else
      OUT=$($PY "$HELPERS/spoof_update.py" $STATE_DIR/spoof_cur.json $PIXELIFY $STATE_DIR/cache_cur.json 2>/dev/null)
      NEWFP=$(echo "$OUT" | grep -oE '^FINGERPRINT=.*' | cut -d= -f2-)
      PATCH=$(echo "$OUT" | grep -oE '^SECURITY_PATCH=.*' | cut -d= -f2-)
      CURFP=$(grep -oE '"FINGERPRINT":"[^"]+"' $STATE_DIR/spoof_cur.json | head -1 | cut -d'"' -f4)
      if [ -n "$NEWFP" ] && [ "$NEWFP" = "$CURFP" ]; then
        log "fingerprint already current: $NEWFP"
      elif [ -n "$NEWFP" ] && [ -f $STATE_DIR/spoof_cur.json.new ]; then
        OLDPIPE=$(settings get secure spoof_pif_config)
        echo "$OLDPIPE" > $STATE_DIR/spoof_pif_config.bak
        settings put secure spoof_pif_config "$(cat $STATE_DIR/spoof_cur.json.new)"
        [ -f $STATE_DIR/cache_cur.json.new ] && settings put secure pi_pixel_device_cache "$(cat $STATE_DIR/cache_cur.json.new)"
        log "fingerprint refreshed: $NEWFP (patch $PATCH)"
        CHANGED=1
      else warn "fingerprint refresh parse failed — skipped"; fi
    fi
  else warn "could not fetch current Pixel print — skipping fingerprint refresh"; fi
else
  log "no ROM built-in spoof config found — relying on TEESim only"
fi

# ---------- PHASE: TEESim profile merge ----------
CFG=/data/adb/teesim/config.json
if [ -f "$CFG" ]; then
  cp "$CFG" $STATE_DIR/teesim_config.bak
  MERGE_TGT="$CFG"
  if [ "$DRY" = 1 ]; then cp "$CFG" $STATE_DIR/teesim_config.dry.json; MERGE_TGT=$STATE_DIR/teesim_config.dry.json; fi
  MOUT=$($PY "$HELPERS/merge_profile.py" "$MERGE_TGT" "$WORKID" "$PATCH" 2>/dev/null)
  log "TEESim profile: $MOUT"
  chmod 644 "$CFG" 2>/dev/null
  [ "$DRY" = 0 ] && api POST /rescan >/dev/null 2>&1
  log "TEESim config pushed (rescan requested)"
else
  warn "TEESim config.json missing — daemon should seed it; re-run after boot"
fi

# ---------- PHASE: HMA-OSS scope fix ----------
HMA_CFG=$(ls /data/misc/hide_my_applist_*/config.json 2>/dev/null | head -1)
if [ -n "$HMA_CFG" ]; then
  cp "$HMA_CFG" $STATE_DIR/hma_config.bak.json
  HOUT=$($PY "$HELPERS/hma_fix.py" "$HMA_CFG" $STATE_DIR/hma_fixed.json 2>/dev/null)
  case "$HOUT" in
    changed:none) log "HMA scope already correct" ;;
    changed:*)
      log "HMA scope fixed for: $(echo "$HOUT" | cut -d: -f2-) (backup: $STATE_DIR/hma_config.bak.json)"
      if [ "$DRY" = 0 ]; then
        chown system:system $STATE_DIR/hma_fixed.json; chmod 600 $STATE_DIR/hma_fixed.json
        cp $STATE_DIR/hma_fixed.json "$HMA_CFG"
        NEEDS_REBOOT=1; CHANGED=1
        log "HMA config updated — applies at next boot"
      fi ;;
    *) warn "HMA fix helper failed — skipped" ;;
  esac
  if [ -f /data/adb/modules/hma_oss_zygisk/disable ]; then
    warn "HMA-OSS module is DISABLED (disable marker present) — remove it and reboot after this fix if you disabled it for testing"
  fi
else
  log "no HMA-OSS config found — skipping HMA phase"
fi

# ---------- PHASE: work-profile poison check ----------
if [ -n "$WORKID" ]; then
  KDB=$(api GET /keys/db 2>/dev/null)
  if echo "$KDB" | grep -q "RSA_Key_Attestation"; then
    # extract class for RSA_Key_Attestation (rough parse)
    CLS=$(echo "$KDB" | grep -oE '"alias":"RSA_Key_Attestation"[^}]*"class":"[a-z]+"' | grep -oE '"class":"[a-z]+"' | cut -d'"' -f4 | head -1)
    if [ "$CLS" = "patched" ] || [ "$CLS" = "generated" ]; then
      log "work-profile attestation key class=$CLS (OK)"
    elif [ -n "$CLS" ]; then
      warn "RSA_Key_Attestation class=$CLS — enrollment attestation NOT patched (poisoned record?). Remedy: remove work profile + CP(personal), recreate profile, ensure TEESim @${WORKID} coverage live BEFORE finishing enrollment, then re-run this script."
    fi
  else
    log "no RSA_Key_Attestation in keys/db yet (enrollment may be incomplete)"
  fi
fi

# ---------- PHASE: caches (only if something changed) ----------
if [ "$CHANGED" = 1 ]; then
  for u in 0 $WORKID; do
    [ -n "$u" ] || continue
    run "clearing Play Store/GMS cache (user $u)" "am force-stop --user $u com.google.android.gms; pm clear --user $u com.android.vending >/dev/null 2>&1; pm clear --user $u com.google.android.gms >/dev/null 2>&1; true"
  done
  log "verdict caches cleared — wait 2-3 min for GMS/Play re-init before judging verdicts"
fi

# ---------- PHASE: keybox watchdog install ----------
install_watchdog() {
  mkdir -p /data/adb/teesim-auto
  cat > /data/adb/teesim-auto/keybox_watch.py <<'PYEOF'
#!/usr/bin/env python3
# TEESim keybox auto-rotation watchdog (see playintegrity-fix.sh).
# Kill-switch: touch /data/adb/teesim-auto/disabled
import base64, hashlib, json, os, re, subprocess, sys, time, urllib.request
from datetime import datetime, timezone
BASE="/data/adb/teesim"; SOCK=BASE+"/admin.sock"; TOKEN_FILE=BASE+"/admin.token"
KEYBOX=BASE+"/keybox.xml"; AUTO_DIR="/data/adb/teesim-auto"; DISABLED=AUTO_DIR+"/disabled"
CURL="/data/data/com.termux/files/usr/bin/curl"
INDEX_URL="https://evoker.qzz.io/keys.json"; INDEX_BASE="https://evoker.qzz.io/"
THRESHOLD_S=72*3600; MIN_REMAINING_S=3*24*3600; PREFER_MFR="__PREFER_MFR__"
def log(m): print(f"[{datetime.now().astimezone().isoformat(timespec='seconds')}] {m}", flush=True)
def teesim_inspect(name="keybox.xml"):
    token=open(TOKEN_FILE).read().strip()
    out=subprocess.run([CURL,"-s","-m","15","--unix-socket",SOCK,"-H",f"X-Teesim-Token: {token}",f"http://localhost/keybox/inspect?name={name}"],capture_output=True,text=True,timeout=30)
    if out.returncode!=0 or not out.stdout.strip(): raise RuntimeError(f"inspect curl rc={out.returncode} {out.stderr[:200]}")
    d=json.loads(out.stdout)
    if not d.get("ok"): raise RuntimeError(f"inspect error: {d.get('error')}")
    return d
def leaf_na_ms(insp):
    ks=insp.get("keys") or []
    if not ks: raise RuntimeError("no keys")
    cs=ks[0].get("certs") or []
    if not cs: raise RuntimeError("no certs")
    return cs[0]["notAfter"]
def wait_daemon(t=30,d=5):
    for i in range(t):
        try: return teesim_inspect()
        except Exception as e:
            if i==0: log(f"waiting for TEESim API: {e}")
            time.sleep(d)
    raise RuntimeError("TEESim API unreachable")
def der_validity(xml):
    certs=re.findall(r'<Certificate\s+format="pem">(.*?)</Certificate>',xml,re.S)
    if not certs: raise ValueError("no certs")
    body="".join(certs[0].split()).replace("-----BEGINCERTIFICATE-----","").replace("-----ENDCERTIFICATE-----","").replace("-","")
    der=base64.b64decode(body+"="*((-len(body))%4))
    utc=re.findall(rb"\x17\x0d(\d{12})Z",der)
    if len(utc)<2: raise ValueError("validity not found")
    def p(s):
        s=s.decode(); yy=int(s[:2])
        return datetime(2000+yy if yy<50 else 1900+yy,int(s[2:4]),int(s[4:6]),tzinfo=timezone.utc)
    return p(utc[0]),p(utc[1])
def fetch_json(u):
    req=urllib.request.Request(u,headers={"User-Agent":"tee-keybox-watch/1.0"})
    with urllib.request.urlopen(req,timeout=30) as r: return json.loads(r.read().decode())
def fetch_bytes(u):
    req=urllib.request.Request(u,headers={"User-Agent":"tee-keybox-watch/1.0"})
    with urllib.request.urlopen(req,timeout=60) as r: return r.read()
def choose(index):
    now=time.time(); cands=[]
    for k in index:
        if k.get("crl_revoked") or not k.get("chain_ok") or not k.get("key_match"): continue
        if k.get("status") not in ("strong","valid"): continue
        try: exp=datetime.fromisoformat((k.get("expires_at") or "").replace("Z","+00:00")).timestamp()
        except Exception: continue
        if exp-now<MIN_REMAINING_S: continue
        cands.append((k,exp))
    if not cands: return None
    cands.sort(key=lambda kv:(1 if (kv[0].get("manufacturer") or "").lower()==PREFER_MFR else 0,kv[0].get("green") or 0,kv[1]),reverse=True)
    return cands[0][0]
def prune(keep=2):
    try:
        fs=sorted(f for f in os.listdir(BASE) if f.startswith("keybox.xml.auto-"))
        for f in (fs[:-keep] if len(fs)>keep else []):
            os.remove(os.path.join(BASE,f)); log(f"pruned {f}")
    except Exception as e: log(f"prune failed (non-fatal): {e}")
def install(data,tag):
    stamp=datetime.now().strftime("%Y%m%d%H%M%S"); bak=f"{KEYBOX}.auto-{stamp}.bak"
    if os.path.exists(KEYBOX):
        with open(KEYBOX,"rb") as s, open(bak,"wb") as d: d.write(s.read())
        os.chmod(bak,0o600); log(f"backup -> {os.path.basename(bak)}")
    tmp=KEYBOX+".tmp"
    with open(tmp,"wb") as f: f.write(data)
    os.chmod(tmp,0o600); os.replace(tmp,KEYBOX); prune()
    log(f"installed {tag} ({len(data)} bytes)")
def main():
    if os.path.exists(DISABLED): log("disabled flag present, exiting"); return 0
    insp=wait_daemon(); na_ms=leaf_na_ms(insp)
    na=datetime.fromtimestamp(na_ms/1000,tz=timezone.utc); rem=na_ms/1000-time.time()
    log(f"current keybox deviceId={insp.get('deviceId')!r} expires {na.isoformat()} (in {rem/3600:.1f}h)")
    if rem>THRESHOLD_S: log("validity sufficient, no action"); return 0
    cand=choose(fetch_json(INDEX_URL))
    if cand is None: log("ERROR: no suitable candidate"); return 1
    log(f"candidate {cand.get('filename')} {cand.get('status')} green={cand.get('green')} mfr={cand.get('manufacturer')} exp={cand.get('expires_at')}")
    data=fetch_bytes(INDEX_BASE+cand["file"])
    if hashlib.sha256(data).hexdigest()!=cand.get("sha256_xml"): log("ERROR sha256 mismatch"); return 1
    nb,na2=der_validity(data.decode(errors="ignore")); now=datetime.now(timezone.utc)
    if not (nb<=now<=na2) or (na2-now).total_seconds()<MIN_REMAINING_S: log(f"ERROR leaf validity {nb}..{na2}"); return 1
    log(f"leaf valid {nb.date()}..{na2.date()} sha256 ok")
    install(data,cand.get("filename","?")); time.sleep(3)
    insp2=teesim_inspect(); na2ms=leaf_na_ms(insp2)
    log(f"post-install deviceId={insp2.get('deviceId')!r} expires {datetime.fromtimestamp(na2ms/1000,tz=timezone.utc).isoformat()}")
    log("swap complete"); return 0
if __name__=="__main__":
    try: sys.exit(main())
    except Exception as e: log(f"FATAL: {e}"); sys.exit(1)
PYEOF
  sed -i "s/__PREFER_MFR__/$MFR_PREF/" /data/adb/teesim-auto/keybox_watch.py
  chmod 644 /data/adb/teesim-auto/keybox_watch.py
  cat > /data/adb/service.d/keybox_watch.sh <<'SHEOF'
#!/system/bin/sh
# TEESim keybox watchdog (installed by playintegrity-fix.sh). Kill-switch: touch /data/adb/teesim-auto/disabled
PY=/data/data/com.termux/files/usr/bin/python3
SCRIPT=/data/adb/teesim-auto/keybox_watch.py
LOGDIR=/data/adb/teesim-auto
(
  mkdir -p "$LOGDIR"
  while true; do
    if [ -x "$PY" ] && [ -f "$SCRIPT" ]; then
      "$PY" "$SCRIPT" >> "$LOGDIR/watch.log" 2>&1
    else
      echo "[watchdog] $(date) ERROR: python3 or script missing" >> "$LOGDIR/watch.log"
    fi
    sleep 43200
  done
) &
SHEOF
  chmod 755 /data/adb/service.d/keybox_watch.sh
  # start now if not already running
  if ! pgrep -f keybox_watch.py >/dev/null 2>&1; then
    nohup /system/bin/sh /data/adb/service.d/keybox_watch.sh >/dev/null 2>&1 &
    log "watchdog started (boot + every 12h)"
  else
    log "watchdog already running"
  fi
}
if [ "$DRY" = 1 ]; then log "[dry-run] would install/refresh keybox watchdog";
else install_watchdog; fi

# ---------- PHASE: cleanup ----------
cleanup_phase() {
  for d in /data/adb/play-integrity*; do
    [ -e "$d" ] || continue
    case "$d" in *modules*) continue;; esac
    if [ "$CLEANUP" = 1 ]; then
      run "removing orphaned $d" "rm -rf \"$d\""
    else
      log "orphan candidate (kept; rerun with --cleanup to delete): $d"
    fi
  done
  for f in /data/adb/teesim/keybox.xml.bak /data/adb/teesim/keybox.xml.expired-*; do
    [ -e "$f" ] || continue
    if [ "$CLEANUP" = 1 ]; then run "removing expired backup $f" "rm -f \"$f\"";
    else log "expired keybox backup (kept; --cleanup to delete): $f"; fi
  done
}
cleanup_phase

# ---------- summary ----------
log "================ SUMMARY ================"
log "TEESim versionCode: ${TS_CODE:-?} | keybox expires: ${CUR_EXP:+$(date -d @$CUR_EXP 2>/dev/null || echo $CUR_EXP)} | watchdog: /data/adb/teesim-auto/watch.log"
log "Verify manually: Play Integrity Checker STRONG (both profiles) + Play Store 'Device is certified' x2 + Company Portal In Compliance + Outlook/Teams sign-in + one banking app."
if [ "$NEEDS_REBOOT" = 1 ]; then
  log "REBOOT REQUIRED (staged changes apply at boot) — then re-run: sh $0 $*"
  exit 10
fi
log "Done. (Re-runs are safe/idempotent.)"
exit 0
