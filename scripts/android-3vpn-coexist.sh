#!/system/bin/sh
# android-3vpn-coexist.sh — run Tailscale + Happ + Zscaler at the same time
# on one rooted Android phone, without any of them stealing each other's
# traffic.
#
# The three services (as set up on the author's phone, Poco F6 / peridot):
#   1. Tailscale  Root tailscaled daemon in /data/adb/tailscale (KernelSU
#                 service, --tun=ts0). NOT an Android VPN app, so it does
#                 not count against Android's one-VPN-per-user slot.
#                 Purpose: tailnet (home NAS + tailnet devices, 100.64/10).
#   2. Happ       com.happproxy in the MAIN user (0). Android VpnService
#                 for general-purpose proxying of main-user apps.
#   3. Zscaler    zscaler.com.zscaler in the WORK PROFILE (user 11).
#                 Android VpnService scoped to work-profile UIDs only.
#                 Purpose: office apps.
#
# Why they normally fight, and what this script does about each fight:
#   a) CGNAT overlap (the big one): Tailscale's 100.64.0.0/10 policy route
#      (rule 500 -> table 105 -> ts0) would steal Zscaler's traffic,
#      because Zscaler's tunnel itself lives at 100.64.0.1/32 with DNS
#      100.64.0.2/.3 inside 100.64.0.0/16.
#      Fix: rule 450 (wins over 500) sends the Zscaler prefix — derived
#      from its live agent routes, not hardcoded — to table 1051, which
#      points at Zscaler's tunnel interface BUT keeps /32 tailnet peers
#      (copied from Tailscale's table 52) on ts0. Longest prefix wins.
#   b) Happ owns the default route for main-user apps. Tailnet dests still
#      win because rules 450/500 have no UID restriction and lower prefs
#      than Android's per-UID VPN rules (13000+). Verified with
#      `ip route get <tailnet> uid <happ-uid>`.
#   c) tailscaled itself is marked fwmark 0x80000, which Android routes to
#      the main table. If Happ/Zscaler owns the default there, DERP/control
#      traffic dies. Fix: keep the main table's default pointed at the
#      underlying physical network (wlan/cellular), re-derived every cycle
#      (never a tun*/ts0* device), so the root daemon bypasses both VPNs.
#   d) DNS is per-user on Android, which helps: Zscaler DNS only serves
#      work UIDs, Happ DNS only main UIDs. Tailnet names come from
#      tailscaled's own resolver plus an /etc/hosts bind-mount inside
#      netd's mount namespace (hosts.sh, refreshed by this script).
#   e) IPv6 needs no carve-out: tailnet fd7a:115c:a1e0::/48 (rule 500,
#      table 105) does not overlap Zscaler's fc00::/112.
#
# What this script does NOT do:
#   * It does not tap "Connect" in Happ/Zscaler for you (those need your
#     server pick / SSO). `check` tells you clearly when one is installed
#     but not connected.
#   * It does not invent a tailnet login. It starts the existing
#     tailscaled + state in $TS_DIR if they are present, and says exactly
#     what is missing if they are not.
#
# Prerequisites (detected, not assumed):
#   * Rooted Android with /data/adb (KernelSU / Magisk / APatch), arm64.
#   * Tailscale: $TS_DIR/bin/{tailscaled,tailscale} + $TS_DIR/state/
#     (see tailscale-restore.sh in $HOME for the flash-restore flow).
#   * Happ installed in user 0; Zscaler enrolled in the work profile,
#     IF a work profile exists (see service-set detection below).
#
# Service set is auto-detected on every run:
#   * Work profile present (or Zscaler installed under a secondary user)
#     -> THREE-way mode: Tailscale + Happ + Zscaler, carve-out included.
#   * No work profile -> TWO-way mode: only Tailscale + Happ are managed;
#     Zscaler is reported as n/a (no missing-Zscaler errors) and any stale
#     carve-out from a previous three-way era is torn down.
#   Force either way with DISABLE_ZSCALER=1 or WORK_PROFILE_ID=none|<id>.
#
# Root: apply/watch/install/uninstall/boot REQUIRE root (ip rules, mounts
# and /data/adb are root-only; it re-execs via su when su exists and dies
# with a clear message otherwise). `check` also runs without root, but in
# LIMITED form (dumpsys/iproute are denied to app UIDs, so only package
# presence for the current user + tailnet name resolution are visible).
#
# Usage (run as root; it re-execs via su when needed):
#   android-3vpn-coexist.sh check [--strict]  # diagnose + conflicts
#   android-3vpn-coexist.sh apply             # one-shot reconcile (idempotent)
#   android-3vpn-coexist.sh watch             # reconcile loop (daemon)
#   android-3vpn-coexist.sh install           # deploy to /data/adb + boot hook
#   android-3vpn-coexist.sh uninstall         # remove watcher + Z carve-out
#   android-3vpn-coexist.sh boot              # service.d entry: ensure TS, watch
#
# Overrides (environment): TS_DIR HAPP_PKG ZSCALER_PKG HAPP_UID ZSCALER_UID
#   WORK_PROFILE_ID DISABLE_ZSCALER
#   TS_TABLE TS_RULE Z_TABLE Z_RULE INTERVAL PY CONN_DUMP_FILE (tests)
#
# State files (next to tailscaled, root-only): 3vpn-coexist.log/.pid,
# zscaler-coexist.hosts (shared name/format with the legacy
# zscaler-coexist.sh so the old watchdog and this script converge on the
# same desired state instead of fighting).

set -u

# ---------------- configuration ----------------
TS_DIR=${TS_DIR:-/data/adb/tailscale}
HAPP_PKG=${HAPP_PKG:-com.happproxy}
ZSCALER_PKG=${ZSCALER_PKG:-zscaler.com.zscaler}
TS_TABLE=${TS_TABLE:-105}          # Tailscale's own policy table
TS_RULE=${TS_RULE:-500}            # tailnet escape rule (beats Android 13000+)
Z_TABLE=${Z_TABLE:-1051}           # Zscaler carve-out table
Z_RULE=${Z_RULE:-450}              # must be < TS_RULE to win for the Z prefix
INTERVAL=${INTERVAL:-10}           # watch loop period, seconds
TS_BIN=$TS_DIR/bin/tailscaled
TS_CLI=$TS_DIR/bin/tailscale
SOCK=$TS_DIR/tailscaled.sock
TS_LOG=$TS_DIR/tailscaled.log
TS_STATE_DIR=$TS_DIR/state
TUN=ts0
MAGIC_DNS=100.100.100.100
Z_STATE=$TS_DIR/zscaler-coexist.hosts   # peers installed in $Z_TABLE (legacy name)
Z_TMP=$TS_DIR/.3vpn-coexist.tmp
LEGACY_RULES=$TS_DIR/zscaler-coexist.rules
WATCH_PID=$TS_DIR/3vpn-coexist.pid
WATCH_LOG=$TS_DIR/3vpn-coexist.log
LOCKDIR=$TS_DIR/.3vpn-coexist.lock
CONN_DUMP_FILE=${CONN_DUMP_FILE:-}
STRICT=0
ENSURE_TS=1
DISABLE_ZSCALER=${DISABLE_ZSCALER:-0}
WORK_PROFILE_ID=${WORK_PROFILE_ID:-}   # unset=autodetect, none=no profile, <n>=force
# detect() globals, pre-initialised so helpers are safe to call first.
HAPP_LINE=""; HAPP_IFACE=""; HAPP_DNS=""; HAPP_INSTALLED=0; HAPP_UID=${HAPP_UID:-}; HAPP_PROXY_UID=""
Z_LINE=""; Z_IFACE=""; Z_DNS=""; Z_PREFIX=""; Z_INSTALLED=0; Z_UID=${ZSCALER_UID:-}; Z_PROXY_UID=""
TS_BIN_OK=0; TS_DAEMON=0; TS_TUN=0; TS_PEERS_V4=""; TS_PEER_IN_Z=""
HAS_WORK_PROFILE=0; WP_FORCED=0; Z_ENABLED=1
IS_ROOT=0; LIMITED=0
_LOCKED=0

IP=${IP:-/system/bin/ip}
[ -x "$IP" ] || IP=$(command -v ip 2>/dev/null || printf ip)
DUMPSYS=${DUMPSYS:-/system/bin/dumpsys}
[ -x "$DUMPSYS" ] || DUMPSYS=$(command -v dumpsys 2>/dev/null || printf dumpsys)
CMD=${CMD:-/system/bin/cmd}
[ -x "$CMD" ] || CMD=$(command -v cmd 2>/dev/null || printf cmd)
PM=${PM:-/system/bin/pm}
[ -x "$PM" ] || PM=$(command -v pm 2>/dev/null || printf pm)
PY=${PY:-/data/data/com.termux/files/usr/bin/python3}
[ -x "$PY" ] || PY=$(command -v python3 2>/dev/null || printf python3)

SELF_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" 2>/dev/null && pwd)
SELF=$SELF_DIR/$(basename -- "$0")

log()  { printf '[3vpn] %s\n' "$*"; }
warn() { printf '[3vpn] WARN: %s\n' "$*" >&2; }
have() { command -v "$1" >/dev/null 2>&1; }

usage() {
    cat <<'EOF'
Usage: android-3vpn-coexist.sh <check|apply|watch|install|uninstall|boot> [--strict]
  check       Diagnose the detected service set (Tailscale+Happ, plus
              Zscaler when a work profile exists) and every known conflict
              (exits non-zero if routing conflicts are found; --strict also
               fails when an installed VPN is simply not connected).
              Without root this runs in LIMITED form (presence + DNS only).
  apply       One-shot reconcile: fix rules/routes for whatever is up now [root]
  watch       Reconcile loop every 10s (INTERVAL env overrides; install/boot) [root]
  install     Deploy this script + service.d boot hook into /data/adb, start it [root]
  uninstall   Stop the watcher, remove boot hook and the Zscaler carve-out [root]
  boot        (service.d) Wait for ts0, then watch [root]
Env overrides: WORK_PROFILE_ID=none|<id> (force two-/three-way),
  DISABLE_ZSCALER=1 (force Tailscale+Happ only), HAPP_PKG, ZSCALER_PKG, TS_DIR
EOF
}

# ---------------- args + root re-exec ----------------
MODE=${1:-check}
case "$MODE" in
    -h|--help|help) usage; exit 0 ;;
    check|status) MODE=check ;;
    apply|fix) MODE=apply ;;
    watch|install|uninstall|boot) ;;
    *) echo "unknown mode: $MODE" >&2; usage >&2; exit 2 ;;
esac
shift 2>/dev/null || true
for a in "$@"; do
    case "$a" in
        --strict) STRICT=1 ;;
        *) warn "ignoring unknown flag: $a" ;;
    esac
done

if [ "$(id -u 2>/dev/null)" != "0" ] && [ -z "${_3VPN_ROOT:-}" ]; then
    if have su; then
        envs=""
        for v in TS_DIR HAPP_PKG ZSCALER_PKG HAPP_UID ZSCALER_UID TS_TABLE TS_RULE \
                 Z_TABLE Z_RULE INTERVAL PY CONN_DUMP_FILE IP DUMPSYS \
                 WORK_PROFILE_ID DISABLE_ZSCALER PM; do
            eval "val=\${$v:-}"
            [ -n "$val" ] && envs="$envs $v=$(printf '%s' "$val" | sed "s/'/'\\\\''/g" | sed "s/^/'/;s/$/'/")"
        done
        [ "$STRICT" = 1 ] && MODE="$MODE --strict"
        exec su -c "$envs _3VPN_ROOT=1 /system/bin/sh '$SELF' $MODE"
    fi
    warn "not root and su unavailable — mutating modes will refuse; check runs LIMITED"
fi

# Root gate: everything except a (limited) check needs uid 0. ip rules,
# route tables, /data/adb and netd-namespace mounts are all root-only.
[ "$(id -u 2>/dev/null)" = 0 ] && IS_ROOT=1 || IS_ROOT=0
if [ "$IS_ROOT" = 0 ] && [ "$MODE" != check ]; then
    echo "ERROR: '$MODE' requires root (KernelSU/Magisk/APatch) — run under su." >&2
    echo "Without root only 'check' works, and only in limited form" >&2
    echo "(dumpsys/iproute are denied to app UIDs; Tailscale here is a" >&2
    echo "root daemon by design, so routing cannot be fixed unprivileged)." >&2
    exit 1
fi

# ---------------- detection ----------------
# Connectivity dump is cached per detect() call; CONN_DUMP_FILE lets tests
# (or a non-Android dev box) feed a canned `dumpsys connectivity`.
conn_dump() {
    if [ -n "$CONN_DUMP_FILE" ] && [ -f "$CONN_DUMP_FILE" ]; then
        cat "$CONN_DUMP_FILE"
    else
        "$DUMPSYS" connectivity 2>/dev/null
    fi
}

agent_line() {  # $1=pkg -> first NetworkAgentInfo line for that VPN, or empty
    # Pipe (never argv): a full connectivity dump exceeds MAX_ARG_STRLEN.
    conn_dump | grep -F "VPN:$1}" 2>/dev/null | head -n 1
}

agent_iface() { # $1=agent line
    printf '%s' "$1" | sed -n 's/.*InterfaceName: \([^ ]*\).*/\1/p' | head -n 1
}

agent_segment() { # $1=agent line, $2=key with "[...]" value (DnsAddresses, Routes)
    printf '%s' "$1" | sed -n "s/.*$2: \[\([^]]*\)\].*/\1/p" | head -n 1
}

agent_uids() {  # $1=agent line -> "Uids: <{...}>" segment (ranges it serves)
    printf '%s' "$1" | sed -n 's/.*Uids: <{\([^}]*\)}>.*/\1/p' | head -n 1
}

# A representative PROXIED uid from an agent's Uids ranges. Proxy apps
# deliberately exclude their own uid (their outbound must bypass their
# tunnel to reach the proxy server), so the app uid can route around the
# tunnel while every real app goes through it — probing the app uid would
# false-alarm. Falls back to $2 (app uid) when no ranges are parseable.
rep_uid() {  # $1=agent line, $2=fallback uid
    _segs=$(agent_uids "$1")
    _first=""
    for _t in $(printf '%s' "$_segs" | tr ',' ' '); do
        case "$_t" in *[!0-9-]*|'') continue ;; esac
        _start=${_t%%-*}
        [ -z "$_first" ] && _first=$_start
        if [ "$_start" != 0 ]; then printf '%s' "$_start"; return 0; fi
    done
    printf '%s' "${_first:-$2}"
}

pkg_uids() {  # $1=pkg -> all uids (one per line) from `cmd package list`
    _out=$("$CMD" package list packages -U "$1" 2>/dev/null)
    case "$_out" in
        *"package:$1 "*) : ;;
        *) _out=$("$CMD" package list packages -U 2>/dev/null | grep "^package:$1 ") ;;
    esac
    printf '%s' "$_out" | sed -n 's/.* uid:\([0-9][0-9]*\).*/\1/p'
}

# Installed for the CURRENT user (works unprivileged, unlike -U/cross-user).
pkg_installed() {  # $1=pkg
    "$PM" list packages "$1" 2>/dev/null | grep -qx "package:$1"
}

# Work-profile detection. Env WORK_PROFILE_ID forces the answer:
#   none -> no work profile (two-way mode), <id> -> that profile exists.
# Autodetect: `cmd user list` name match ("Work profile"/"Managed…"),
# with a fallback: Zscaler installed under a secondary user (uid>=100000)
# proves a secondary profile exists even if its name is localized.
detect_profile() {
    HAS_WORK_PROFILE=0
    case "${WORK_PROFILE_ID:-}" in
        none) WORK_PROFILE_ID=""; WP_FORCED=1; return ;;
        [0-9]*) HAS_WORK_PROFILE=1; WP_FORCED=1; return ;;
    esac
    _users=$("$CMD" user list 2>/dev/null)
    _id=$(printf '%s' "$_users" | sed -n 's/.*UserInfo{\([0-9][0-9]*\):[^:]*[Ww]ork[^:]*:.*/\1/p' | head -n 1)
    [ -z "$_id" ] && _id=$(printf '%s' "$_users" | sed -n 's/.*UserInfo{\([0-9][0-9]*\):[^:]*[Mm]anaged[^:]*:.*/\1/p' | head -n 1)
    if [ -n "$_id" ]; then
        WORK_PROFILE_ID=$_id; HAS_WORK_PROFILE=1; return
    fi
    _zuid=${Z_UID:-0}
    case "$_zuid" in *[!0-9]*) _zuid=0 ;; esac
    if [ "$_zuid" -ge 100000 ] 2>/dev/null; then
        WORK_PROFILE_ID=$((_zuid / 100000)); HAS_WORK_PROFILE=1
    else
        WORK_PROFILE_ID=""
    fi
}

# Widest 100.64.0.0/10-overlapping route in a Zscaler agent line (its
# carve-out prefix). Falls back to /16 when its DNS sits in CGNAT space,
# and to empty when the tunnel does not use CGNAT at all.
cgnat_prefix() {  # $1=agent line
    _routes=$(agent_segment "$1" Routes)
    _cands=$(printf '%s' "$_routes" | tr ',' '\n' \
        | sed -n 's/^[[:space:]]*\(100\.[0-9]*\.[0-9]*\.[0-9]*\/[0-9]*\) .*/\1/p')
    _best=""
    for _c in $_cands; do
        _ip=${_c%%/*}; _plen=${_c##*/}
        _o2=$(printf '%s' "$_ip" | cut -d. -f2)
        case "$_o2" in *[!0-9]*|'') continue ;; esac
        [ "$_o2" -lt 64 ] || [ "$_o2" -gt 127 ] && continue
        if [ -z "$_best" ] || [ "$_plen" -lt "${_best##*/}" ]; then _best=$_c; fi
    done
    if [ -z "$_best" ]; then
        case "$(agent_segment "$1" DnsAddresses)" in
            *"/100."6[4-9]*|*"/100."7*|*"/100."8*|*"/100."9*|*"/100."1[01][0-9]*|*"/100."12[0-7]*)
                _best="100.64.0.0/16" ;;
        esac
    fi
    printf '%s' "$_best"
}

# True if IPv4 $1 is inside prefix $2 (a.b.c.d/plen).
in_prefix() {
    awk -v ip="$1" -v p="$2" 'BEGIN{
        split(ip,a,"."); split(p,b,"/"); split(b[1],n,".");
        plen=b[2]+0; full=int(plen/8); rem=plen%8;
        for(i=1;i<=full;i++) if(a[i]+0 != n[i]+0) exit 1;
        if(rem>0){ m=2^(8-rem); if(int(a[full+1]/m) != int(n[full+1]/m)) exit 1 }
        exit 0 }'
}

daemon_up() {
    [ -S "$SOCK" ] && "$TS_CLI" --socket="$SOCK" status >/dev/null 2>&1 && return 0
    have pgrep && pgrep -x tailscaled >/dev/null 2>&1 && return 0
    pidof tailscaled >/dev/null 2>&1
}

detect() {
    # Unprivileged (and no canned dump): dumpsys + iproute are denied to
    # app UIDs, so almost everything below comes back empty — flag it
    # instead of reporting false "not connected" results.
    LIMITED=0
    if [ "$IS_ROOT" = 0 ] && [ -z "$CONN_DUMP_FILE" ]; then LIMITED=1; fi

    # --- Happ (main user) ---
    HAPP_LINE=$(agent_line "$HAPP_PKG")
    HAPP_IFACE=$( [ -n "$HAPP_LINE" ] && agent_iface "$HAPP_LINE" )
    HAPP_DNS=$(   [ -n "$HAPP_LINE" ] && agent_segment "$HAPP_LINE" DnsAddresses )
    HAPP_UID=${HAPP_UID:-$(pkg_uids "$HAPP_PKG" | sort -n | head -n 1)}
    HAPP_PROXY_UID=$(rep_uid "$HAPP_LINE" "$HAPP_UID")
    HAPP_INSTALLED=0
    { [ -n "$HAPP_UID" ] || pkg_installed "$HAPP_PKG"; } && HAPP_INSTALLED=1

    # --- Zscaler (work profile) ---
    Z_LINE=$(agent_line "$ZSCALER_PKG")
    Z_IFACE=$( [ -n "$Z_LINE" ] && agent_iface "$Z_LINE" )
    Z_DNS=$(   [ -n "$Z_LINE" ] && agent_segment "$Z_LINE" DnsAddresses )
    Z_PREFIX=$( [ -n "$Z_LINE" ] && cgnat_prefix "$Z_LINE" )
    Z_UID=${ZSCALER_UID:-$(pkg_uids "$ZSCALER_PKG" | sort -n | tail -n 1)}
    Z_PROXY_UID=$(rep_uid "$Z_LINE" "$Z_UID")
    Z_INSTALLED=0
    { [ -n "$Z_UID" ] || pkg_installed "$ZSCALER_PKG"; } && Z_INSTALLED=1

    # --- Service set: three-way iff a work profile exists (or Zscaler is
    # actually connected somewhere, e.g. a localized profile name we could
    # not classify). An explicit WORK_PROFILE_ID=none force always wins.
    detect_profile
    Z_ENABLED=1
    [ "$DISABLE_ZSCALER" = 1 ] && Z_ENABLED=0
    if [ "$HAS_WORK_PROFILE" = 0 ] && { [ "$WP_FORCED" = 1 ] || [ -z "$Z_LINE" ]; }; then
        Z_ENABLED=0
    fi
    if [ "$Z_ENABLED" = 0 ]; then
        # Two-way mode: hide Zscaler from every later step (carve-out will
        # be torn down as stale, probes/checks treat it as n/a).
        Z_LINE=""; Z_IFACE=""; Z_DNS=""; Z_PREFIX=""
    fi

    # --- Tailscale (root daemon) ---
    [ -x "$TS_BIN" ] && [ -x "$TS_CLI" ] && TS_BIN_OK=1 || TS_BIN_OK=0
    if daemon_up; then TS_DAEMON=1; else TS_DAEMON=0; fi
    if "$IP" link show "$TUN" >/dev/null 2>&1; then TS_TUN=1; else TS_TUN=0; fi
    TS_PEERS_V4=$("$IP" route show table 52 2>/dev/null | awk '/dev ts0/ && $1 ~ /^100\./ {print $1}')
    TS_PEER_IN_Z=""
    if [ -n "$Z_PREFIX" ]; then
        for _p in $TS_PEERS_V4; do
            # table-52 lines are bare host IPs (no /plen) for v4 peers
            _pip=${_p%%/*}
            in_prefix "$_pip" "$Z_PREFIX" && { TS_PEER_IN_Z=$_pip; break; }
        done
    fi
}

route_dev() {  # $* = route-get args -> dev of first line, or empty
    "$IP" route get "$@" 2>/dev/null | head -n 1 | sed -n 's/.* dev \([^ ]*\).*/\1/p'
}

# Underlying physical default as "gw dev" (never tun*/ts0*/dummy0).
# Tries a netd-marked lookup, a plain root lookup, then scans the
# per-network tables (wlan first, then cellular) for a via-default.
physical_default() {
    for _spec in "mark 0x20000" ""; do
        # shellcheck disable=SC2086
        _line=$("$IP" route get 1.1.1.1 $_spec 2>/dev/null | head -n 1)
        _gw=$(printf '%s' "$_line" | sed -n 's/.* via \([^ ]*\) .*/\1/p')
        _dev=$(printf '%s' "$_line" | sed -n 's/.* dev \([^ ]*\) .*/\1/p')
        case "$_dev" in tun*|ts0*|'') continue ;; esac
        [ -n "$_gw" ] && { printf '%s %s' "$_gw" "$_dev"; return 0; }
    done
    _defs=$("$IP" route show table all 2>/dev/null | grep '^default ')
    for _pat in 'dev wlan' 'dev r_?rmnet' 'dev rmnet'; do
        _line=$(printf '%s\n' "$_defs" | grep -E "$_pat" | grep -v 'dev tun' | grep -v 'dev ts0' | head -n 1)
        [ -n "$_line" ] || continue
        _gw=$(printf '%s' "$_line" | sed -n 's/^default via \([^ ]*\) .*/\1/p')
        _dev=$(printf '%s' "$_line" | sed -n 's/.* dev \([^ ]*\) .*/\1/p')
        [ -n "$_gw" ] && [ -n "$_dev" ] && { printf '%s %s' "$_gw" "$_dev"; return 0; }
    done
    return 1
}

rule_present() {  # $1=pref (v4)  |  rule6_present for v6
    "$IP" rule show 2>/dev/null | grep -q "^$1:"
}
rule6_present() {
    "$IP" -6 rule show 2>/dev/null | grep -q "^$1:"
}

# ---------------- tailscale ensure (apply/boot/install/watch) ----------------
start_dnsproxy() {
    [ -x "$PY" ] && [ -f "$TS_DIR/dnsproxy.py" ] || return 0
    [ -f "$TS_DIR/dnsproxy.pid" ] && kill -0 "$(cat "$TS_DIR/dnsproxy.pid" 2>/dev/null)" 2>/dev/null && return 0
    nohup "$PY" "$TS_DIR/dnsproxy.py" >"$TS_DIR/dnsproxy.log" 2>&1 &
    echo $! > "$TS_DIR/dnsproxy.pid"
    log "started local DNS forwarder (127.0.0.1:53)"
}

ensure_tailscale() {
    [ "$ENSURE_TS" = 1 ] || return 0
    if [ -x "$TS_BIN" ] && [ -x "$TS_CLI" ]; then TS_BIN_OK=1; else TS_BIN_OK=0; fi
    [ "$TS_BIN_OK" = 1 ] || { warn "tailscale binaries missing in $TS_DIR/bin — see header prereqs"; return 1; }
    daemon_up && return 0
    log "tailscaled not running — starting it"
    start_dnsproxy
    rm -f "$SOCK"
    nohup "$TS_BIN" --tun="$TUN" --statedir="$TS_STATE_DIR" --socket="$SOCK" \
        --port=41641 >>"$TS_LOG" 2>&1 &
    _i=0
    while [ $_i -lt 60 ]; do
        [ -S "$SOCK" ] && break
        _i=$((_i + 1)); sleep 0.5
    done
    [ -S "$SOCK" ] || warn "tailscaled socket did not appear — see $TS_LOG"
}

refresh_hosts() {
    if [ -x "$TS_DIR/hosts.sh" ]; then
        /system/bin/sh "$TS_DIR/hosts.sh" >/dev/null 2>&1 && return 0
        warn "hosts.sh failed — tailnet names may not resolve in apps"
    elif [ -x "$PY" ] && [ -f "$TS_DIR/genhosts.py" ]; then
        "$PY" "$TS_DIR/genhosts.py" 2>/dev/null || return 1
        chcon u:object_r:system_file:s0 "$TS_DIR/hosts" 2>/dev/null
        umount /system/etc/hosts 2>/dev/null
        mount -o bind "$TS_DIR/hosts" /system/etc/hosts 2>/dev/null
        _netd=$(pidof netd 2>/dev/null | awk '{print $1}')
        if [ -n "${_netd:-}" ] && [ -x /system/bin/nsenter ]; then
            /system/bin/nsenter -t "$_netd" -m -- umount /system/etc/hosts 2>/dev/null
            /system/bin/nsenter -t "$_netd" -m -- mount -o bind "$TS_DIR/hosts" /system/etc/hosts 2>/dev/null
        fi
    fi
}

# ---------------- reconcile ----------------
# QUIET=1 (watch loop): log only actual changes.
QUIET=0
note() { [ "$QUIET" = 1 ] || log "$1"; }

setup_ts_rules() {
    if [ "$TS_TUN" = 1 ]; then
        if ! rule_present "$TS_RULE" || ! "$IP" route show table "$TS_TABLE" 2>/dev/null | grep -q "100.64.0.0/10"; then
            _i=0; while [ $_i -lt 10 ] && "$IP" rule del pref "$TS_RULE" >/dev/null 2>&1; do _i=$((_i+1)); done
            "$IP" rule add pref "$TS_RULE" from all to 100.64.0.0/10 lookup "$TS_TABLE" 2>/dev/null
            "$IP" route replace 100.64.0.0/10 dev "$TUN" table "$TS_TABLE" 2>/dev/null
            note "tailnet rule $TS_RULE -> table $TS_TABLE (ts0) installed"
        fi
        if ! rule6_present "$TS_RULE"; then
            "$IP" -6 rule add pref "$TS_RULE" from all to fd7a:115c:a1e0::/48 lookup "$TS_TABLE" 2>/dev/null
            note "tailnet IPv6 rule $TS_RULE installed"
        fi
        "$IP" -6 route replace fd7a:115c:a1e0::/48 dev "$TUN" table "$TS_TABLE" 2>/dev/null
    else
        # ts0 down: a stale rule would blackhole CGNAT destinations.
        if rule_present "$TS_RULE"; then
            "$IP" rule del pref "$TS_RULE" >/dev/null 2>&1
            note "ts0 down — removed stale tailnet rule $TS_RULE"
        fi
        if rule6_present "$TS_RULE"; then
            "$IP" -6 rule del pref "$TS_RULE" >/dev/null 2>&1
            note "ts0 down — removed stale tailnet IPv6 rule $TS_RULE"
        fi
    fi
}

setup_main_default() {
    [ "$TS_DAEMON" = 1 ] || return 0
    _want=$(physical_default) || { warn "no physical default found — tailscaled (fwmark 0x80000) may be trapped"; return 0; }
    _gw=${_want%% *}; _dev=${_want##* }
    _cur=$("$IP" route show table main 2>/dev/null | sed -n 's/^default via \([^ ]*\) dev \([^ ]*\).*/\1 \2/p' | head -n 1)
    if [ "$_cur" != "$_want" ]; then
        "$IP" route replace default via "$_gw" dev "$_dev" table main 2>/dev/null \
            && note "main-table default -> via $_gw dev $_dev (tailscaled bypasses both VPNs)"
    fi
}

teardown_z() {
    if rule_present "$Z_RULE"; then
        "$IP" rule del pref "$Z_RULE" >/dev/null 2>&1
        note "removed Zscaler carve-out rule $Z_RULE"
    fi
    "$IP" route flush table "$Z_TABLE" >/dev/null 2>&1 || true
    if [ -f "$Z_STATE" ]; then
        for _p in $(cat "$Z_STATE" 2>/dev/null); do
            case "$_p" in 100.*) "$IP" route del "$_p" table "$Z_TABLE" >/dev/null 2>&1 ;; esac
        done
        : > "$Z_STATE"
    fi
}

setup_z_carveout() {
    # Only needed when Zscaler is up AND its tunnel sits inside CGNAT space.
    # In two-way mode (Z_ENABLED=0: no work profile / disabled) this always
    # tears down, so a stale carve-out from a three-way era cannot linger.
    if [ "$Z_ENABLED" = 0 ] || [ -z "$Z_LINE" ] || [ -z "$Z_PREFIX" ] || [ -z "$Z_IFACE" ]; then
        teardown_z
        return 0
    fi
    _changed=0
    _cur_dev=$("$IP" route get "${Z_PREFIX%%/*}" 2>/dev/null | head -n 1 | sed -n 's/.* dev \([^ ]*\).*/\1/p')
    "$IP" route show table "$Z_TABLE" 2>/dev/null | grep -q "$Z_PREFIX dev $Z_IFACE" || _changed=1
    "$IP" route replace "$Z_PREFIX" dev "$Z_IFACE" table "$Z_TABLE" 2>/dev/null

    # Tailnet peers inside the Z prefix stay on ts0 (/32 beats the /16+).
    : > "$Z_TMP"
    for _p in $TS_PEERS_V4; do
        _pip=${_p%%/*}
        printf '%s\n' "$_pip" >> "$Z_TMP"
        "$IP" route replace "$_pip" dev "$TUN" table "$Z_TABLE" 2>/dev/null
    done
    if [ -f "$Z_STATE" ]; then
        for _p in $(cat "$Z_STATE" 2>/dev/null); do
            case "$_p" in 100.*) grep -qx "$_p" "$Z_TMP" || { "$IP" route del "$_p" table "$Z_TABLE" >/dev/null 2>&1; _changed=1; } ;; esac
        done
    fi
    mv -f "$Z_TMP" "$Z_STATE" 2>/dev/null

    if ! "$IP" rule show 2>/dev/null | grep -q "^$Z_RULE:.*to $Z_PREFIX lookup $Z_TABLE"; then
        "$IP" rule del pref "$Z_RULE" >/dev/null 2>&1
        "$IP" rule add pref "$Z_RULE" from all to "$Z_PREFIX" lookup "$Z_TABLE" 2>/dev/null
        _changed=1
    fi
    [ "$_changed" = 1 ] && note "Zscaler carve-out: $Z_PREFIX -> $Z_IFACE via table $Z_TABLE (rule $Z_RULE); tailnet /32s stay on $TUN"
    [ -n "$_cur_dev" ] && [ "$_cur_dev" != "$Z_IFACE" ] && [ "$_cur_dev" != "$TUN" ] \
        && warn "route to $Z_PREFIX currently via $_cur_dev (expected $Z_IFACE or $TUN for peers)"
}

cleanup_legacy() {
    # Pre-1051 era: per-DNS-IP pref-400 exceptions. Redundant now.
    [ -f "$LEGACY_RULES" ] || return 0
    for _ip in $(cat "$LEGACY_RULES" 2>/dev/null); do
        _i=0
        while [ $_i -lt 5 ] && "$IP" rule del pref 400 from all to "$_ip" >/dev/null 2>&1; do _i=$((_i+1)); done
        [ -n "$Z_IFACE" ] && "$IP" rule del pref 400 from all to "$_ip" lookup "$Z_IFACE" >/dev/null 2>&1
    done
    rm -f "$LEGACY_RULES"
    note "removed legacy pref-400 DNS exception rules"
}

# Serialise concurrent runs (watch loop vs manual apply/install vs the
# legacy watchdog's zscaler-coexist call all touch the same rules).
acquire_lock() {
    mkdir "$LOCKDIR" 2>/dev/null && { echo $$ > "$LOCKDIR/pid"; _LOCKED=1; return 0; }
    _lp=$(cat "$LOCKDIR/pid" 2>/dev/null)
    if [ -n "${_lp:-}" ] && ! kill -0 "$_lp" 2>/dev/null; then
        rm -rf "$LOCKDIR" 2>/dev/null
        mkdir "$LOCKDIR" 2>/dev/null && { echo $$ > "$LOCKDIR/pid"; _LOCKED=1; return 0; }
    fi
    return 1
}
release_lock() {
    [ "$_LOCKED" = 1 ] && rm -rf "$LOCKDIR" 2>/dev/null
    _LOCKED=0
}

reconcile() {  # $1 = also refresh hosts (1/0)
    _mlock=0
    if [ "$_LOCKED" = 0 ]; then
        acquire_lock || { warn "another reconcile is running — skipping this cycle"; return 0; }
        _mlock=1
    fi
    ensure_tailscale
    detect
    setup_ts_rules
    setup_main_default
    setup_z_carveout
    cleanup_legacy
    [ "${1:-0}" = 1 ] && [ "$TS_TUN" = 1 ] && refresh_hosts
    [ "$_mlock" = 1 ] && release_lock
}

# ---------------- check ----------------
PROBLEMS=""; WARNINGS=""
problem() { PROBLEMS="${PROBLEMS:+$PROBLEMS
}  - $1"; }
warning() { WARNINGS="${WARNINGS:+$WARNINGS
}  - $1"; }

probe_line() {  # $1=label $2=expected-dev-or-empty $3...=route-get args
    _label=$1; _exp=$2; shift 2
    _dev=$(route_dev "$@")
    if [ -z "$_dev" ]; then
        printf '    %-46s SKIP (no route)\n' "$_label"
    elif [ -n "$_exp" ] && [ "$_dev" != "$_exp" ]; then
        printf '    %-46s FAIL -> dev %s (expected %s)\n' "$_label" "$_dev" "$_exp"
        return 1
    else
        printf '    %-46s OK   -> dev %s\n' "$_label" "$_dev"
    fi
    return 0
}

# No-root check: dumpsys/iproute//data/adb are all denied to app UIDs, so
# VPN interfaces, rules and probes are unobservable. Report only what IS
# observable (current-user package presence) and say so plainly.
limited_check() {
    echo "--- device (LIMITED: no root) ---"
    printf '  model        : %s (%s, Android %s)\n' \
        "$(getprop ro.product.model 2>/dev/null)" "$(getprop ro.product.device 2>/dev/null)" \
        "$(getprop ro.build.version.release 2>/dev/null)"
    printf '  root         : NO — full diagnosis needs su (see below)\n'
    if [ "$HAS_WORK_PROFILE" = 1 ]; then
        printf '  work profile : id %s (detected)\n' "$WORK_PROFILE_ID"
    else
        printf '  work profile : unknown without root (user list is restricted)\n'
    fi
    echo "--- services (partial) ---"
    printf '  Tailscale    : unknown without root (root daemon in %s; socket + netlink are root-only)\n' "$TS_DIR"
    if [ "$HAPP_INSTALLED" = 1 ]; then
        printf '  Happ         : %s installed in main user (uid %s); connectivity UNKNOWN without root\n' \
            "$HAPP_PKG" "${HAPP_UID:-?}"
        [ "$STRICT" = 1 ] && problem "cannot verify Happ connectivity without root (--strict) — re-run under su"
    else
        printf '  Happ         : %s NOT installed in main user\n' "$HAPP_PKG"
        problem "$HAPP_PKG not installed in main user (two-way mode needs it)"
    fi
    if [ "$DISABLE_ZSCALER" = 1 ]; then
        printf '  Zscaler      : disabled via DISABLE_ZSCALER=1 (two-way mode)\n'
    elif [ "$Z_INSTALLED" = 1 ]; then
        printf '  Zscaler      : %s visible (uid %s); connectivity UNKNOWN without root\n' \
            "$ZSCALER_PKG" "${Z_UID:-?}"
    else
        printf '  Zscaler      : not visible from main user (normal for a work-profile app;\n'
        printf '                   root is needed to confirm it — see full check)\n'
    fi
    echo "--- routing ---"
    echo "  SKIP (needs root: ip rule/route are denied to app UIDs)"
    if [ -n "$PROBLEMS" ]; then
        echo "--- PROBLEMS (limited) ---"; printf '%s\n' "$PROBLEMS"
        echo "Re-run under root for the full check:  su -c 'sh $0 check'"
        return 1
    fi
    echo "--- verdict (limited) ---"
    echo "  Observable install state looks OK; routing/connectivity unverified."
    echo "  Full check:  su -c 'sh $0 check'   Fix/install need root."
    return 0
}

cmd_check() {
    detect
    if [ "$LIMITED" = 1 ]; then limited_check; return $?; fi
    echo "--- device ---"
    printf '  model        : %s (%s, Android %s, SDK %s, %s)\n' \
        "$(getprop ro.product.model 2>/dev/null)" "$(getprop ro.product.device 2>/dev/null)" \
        "$(getprop ro.build.version.release 2>/dev/null)" "$(getprop ro.build.version.sdk 2>/dev/null)" "$(uname -m)"
    printf '  root         : %s\n' "$([ "$(id -u)" = 0 ] && echo yes || echo NO)"
    [ -d /data/adb/ksu ] && printf '  root mgr     : KernelSU\n' || printf '  root mgr     : unknown (no /data/adb/ksu)\n'
    printf '  work profile : %s\n' \
        "$([ "$HAS_WORK_PROFILE" = 1 ] && printf 'id %s' "$WORK_PROFILE_ID" || printf 'none detected')"
    printf '  mode         : %s\n' \
        "$([ "$Z_ENABLED" = 1 ] && echo 'three-way (Tailscale + Happ + Zscaler)' || echo 'two-way (Tailscale + Happ)')"
    [ "$Z_ENABLED" = 0 ] && [ "$DISABLE_ZSCALER" = 1 ] && \
        printf '                 (Zscaler disabled via DISABLE_ZSCALER=1)\n'

    echo "--- services ---"
    printf '  Tailscale    : %s (daemon %s, %s %s)\n' "$TS_DIR" \
        "$([ "$TS_DAEMON" = 1 ] && echo RUNNING || echo stopped)" \
        "$TUN" "$([ "$TS_TUN" = 1 ] && echo UP || echo down)"
    [ "$TS_BIN_OK" = 0 ] && problem "tailscale binaries missing in $TS_DIR/bin"
    [ "$TS_DAEMON" = 1 ] && [ "$TS_TUN" = 0 ] && problem "tailscaled running but $TUN is down"
    printf '  Happ         : %s uid=%s %s\n' "$HAPP_PKG" "${HAPP_UID:-?}" \
        "$([ "$HAPP_INSTALLED" = 0 ] && echo 'NOT INSTALLED' || { [ -n "$HAPP_IFACE" ] && echo "CONNECTED on $HAPP_IFACE" || echo installed, not connected; })"
    if [ "$Z_ENABLED" = 0 ]; then
        if [ "$DISABLE_ZSCALER" = 1 ]; then
            printf '  Zscaler      : %s uid=%s DISABLED via DISABLE_ZSCALER=1 (two-way mode)\n' \
                "$ZSCALER_PKG" "${Z_UID:-?}"
        else
            printf '  Zscaler      : n/a — no work profile (two-way mode: Tailscale + Happ)\n'
        fi
    else
        printf '  Zscaler      : %s uid=%s %s\n' "$ZSCALER_PKG" "${Z_UID:-?}" \
            "$([ "$Z_INSTALLED" = 0 ] && echo 'NOT INSTALLED' || { [ -n "$Z_IFACE" ] && echo "CONNECTED on $Z_IFACE (DNS $Z_DNS)" || echo installed, not connected; })"
    fi
    [ "$HAPP_INSTALLED" = 0 ] && problem "$HAPP_PKG not installed in any user"
    if [ "$Z_ENABLED" = 1 ] && [ "$Z_INSTALLED" = 0 ]; then
        problem "$ZSCALER_PKG not installed (work profile ${WORK_PROFILE_ID:-?} enrolled?)"
    fi
    if [ "$HAPP_INSTALLED" = 1 ] && [ -z "$HAPP_IFACE" ]; then
        [ "$STRICT" = 1 ] && problem "Happ installed but not connected" || warning "Happ not connected — connect it in the app (main user)"
    fi
    if [ "$Z_ENABLED" = 1 ] && [ "$Z_INSTALLED" = 1 ] && [ -z "$Z_IFACE" ]; then
        [ "$STRICT" = 1 ] && problem "Zscaler installed but not connected" || warning "Zscaler not connected — connect it in the work profile"
    fi

    echo "--- routing rules ---"
    printf '  rule %s (tailnet) : %s\n' "$TS_RULE" \
        "$(rule_present "$TS_RULE" && echo present || echo ABSENT)"
    if [ "$Z_ENABLED" = 1 ]; then
        printf '  rule %s (zscaler) : %s\n' "$Z_RULE" \
            "$(rule_present "$Z_RULE" && echo present || echo absent)"
    else
        printf '  rule %s (zscaler) : %s\n' "$Z_RULE" \
            "$(rule_present "$Z_RULE" && echo 'present (stale — apply will remove)' || echo 'absent (n/a, two-way mode)')"
    fi
    printf '  main default      : %s\n' \
        "$("$IP" route show table main 2>/dev/null | grep '^default' | head -n 1)"

    echo "--- route probes ---"
    _fails=0
    if [ "$TS_TUN" = 1 ]; then
        probe_line "tailnet MagicDNS $MAGIC_DNS" "$TUN" "$MAGIC_DNS" || _fails=$((_fails+1))
    fi
    if [ -n "$HAPP_IFACE" ] && [ "$TS_TUN" = 1 ] && [ -n "$HAPP_PROXY_UID" ]; then
        probe_line "tailnet as proxied uid $HAPP_PROXY_UID (Happ)" "$TUN" "$MAGIC_DNS" uid "$HAPP_PROXY_UID" || _fails=$((_fails+1))
    fi
    if [ -n "$Z_IFACE" ] && [ -n "$Z_PREFIX" ]; then
        _zdns=$(printf '%s' "$Z_DNS" | tr ',' '\n' | sed -n 's|.*/||p' | head -n 1 | tr -d ' ')
        [ -n "$_zdns" ] && { probe_line "Zscaler DNS $_zdns" "$Z_IFACE" "$_zdns" || _fails=$((_fails+1)); }
        if [ -n "$TS_PEER_IN_Z" ]; then
            probe_line "tailnet peer $TS_PEER_IN_Z (in Z prefix)" "$TUN" "$TS_PEER_IN_Z" || _fails=$((_fails+1))
        fi
        rule_present "$Z_RULE" || problem "Zscaler up on CGNAT prefix $Z_PREFIX but carve-out rule $Z_RULE missing — run: $0 apply"
    fi
    if [ -n "$Z_IFACE" ] && [ -n "$Z_PROXY_UID" ]; then
        probe_line "internet as proxied uid $Z_PROXY_UID (Zscaler)" "$Z_IFACE" 1.1.1.1 uid "$Z_PROXY_UID" || _fails=$((_fails+1))
    fi
    if [ -n "$HAPP_IFACE" ] && [ -n "$HAPP_PROXY_UID" ]; then
        probe_line "internet as proxied uid $HAPP_PROXY_UID (Happ)" "$HAPP_IFACE" 1.1.1.1 uid "$HAPP_PROXY_UID" || _fails=$((_fails+1))
    fi
    if [ "$TS_DAEMON" = 1 ]; then
        _md=$(route_dev 1.1.1.1 mark 0x80000)
        case "$_md" in
            tun*|ts0*) problem "tailscaled traffic (mark 0x80000) routes via $_md — main default trapped by a VPN; run: $0 apply" ;;
            '') warning "tailscaled-marked probe returned no route" ;;
            *) printf '    %-46s OK   -> dev %s\n' "tailscaled egress (mark 0x80000)" "$_md" ;;
        esac
    fi
    [ "$_fails" -gt 0 ] && problem "$_fails route probe(s) failed — run: $0 apply"

    echo "--- DNS / names ---"
    if [ "$TS_TUN" = 1 ] && [ -x "$PY" ]; then
        _name=$(awk '$1 ~ /^100\./ {print $2; exit}' "$TS_DIR/hosts" 2>/dev/null | cut -d. -f1)
        if [ -n "${_name:-}" ]; then
            _ip=$("$PY" -c "import socket,sys; print(socket.gethostbyname(sys.argv[1]))" "$_name" 2>/dev/null)
            printf '  tailnet name %-16s -> %s\n' "$_name" "${_ip:-UNRESOLVED}"
            [ -n "$_ip" ] || warning "tailnet name $_name does not resolve — hosts refresh needed (apply does it)"
        fi
    else
        echo "  (skipped: needs ts0 + python3)"
    fi

    if [ -n "$WARNINGS" ]; then echo "--- warnings ---"; printf '%s\n' "$WARNINGS"; fi
    if [ -n "$PROBLEMS" ]; then
        echo "--- PROBLEMS ---"; printf '%s\n' "$PROBLEMS"
        echo "Fix: $0 apply   (persist across reboot: $0 install)"
        return 1
    fi
    echo "--- verdict ---"
    echo "  OK: no routing conflicts detected for the services that are up."
    [ -n "$WARNINGS" ] && echo "  (see warnings above for services that are installed but not connected)"
    return 0
}

# ---------------- watch / boot ----------------
cmd_watch() {
    QUIET=1
    if [ -f "$WATCH_PID" ] && kill -0 "$(cat "$WATCH_PID" 2>/dev/null)" 2>/dev/null; then
        log "watcher already running (pid $(cat "$WATCH_PID"))"
        return 0
    fi
    echo $$ > "$WATCH_PID"
    trap 'rm -f "$WATCH_PID"; release_lock; exit 0' TERM INT
    log "watcher started (pid $$, every ${INTERVAL}s)"
    _cycle=0
    while true; do
        _cycle=$((_cycle + 1))
        _hosts=0
        [ $((_cycle % 6)) -eq 0 ] && _hosts=1
        reconcile "$_hosts" >>"$WATCH_LOG" 2>&1 \
            || echo "[3vpn] reconcile failed (cycle $_cycle)" >>"$WATCH_LOG"
        sleep "$INTERVAL"
    done
}

cmd_boot() {
    _i=0
    while [ $_i -lt 40 ]; do
        [ "$(getprop sys.boot_completed 2>/dev/null)" = 1 ] && break
        _i=$((_i + 1)); sleep 3
    done
    sleep 5
    cmd_watch
}

# ---------------- install / uninstall ----------------
# Helpers already proven on-device stay untouched; embedded copies are only
# written when missing (fresh device / after data wipe).
write_helpers_if_missing() {
    mkdir -p "$TS_DIR"
    if [ ! -f "$TS_DIR/dnsproxy.py" ]; then
        cat > "$TS_DIR/dnsproxy.py" <<'PYEOF'
#!/data/data/com.termux/files/usr/bin/python3
# Minimal local DNS forwarder for root tailscaled on Android.
# Go's resolver has no /etc/resolv.conf here, so it falls back to 127.0.0.1:53.
# AAAA answers are suppressed because this device has no usable IPv6 default
# route, which otherwise makes Tailscale dial unreachable IPv6 addresses.
import socket
import struct
import threading

UPSTREAM = ("1.1.1.1", 53)


def qtype(data):
    i = 12
    while i < len(data):
        n = data[i]
        if n == 0:
            return struct.unpack("!H", data[i + 1:i + 3])[0] if i + 3 <= len(data) else None
        i += 1 + n
    return None


def empty_response(data):
    hdr = data[:2] + b"\x81\x80" + data[4:6] + b"\x00\x00\x00\x00\x00\x00"
    return hdr + data[12:]


def handle(data, addr, sock):
    up = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    up.settimeout(5)
    try:
        if qtype(data) == 28:  # AAAA
            sock.sendto(empty_response(data), addr)
            return
        up.sendto(data, UPSTREAM)
        resp, _ = up.recvfrom(65535)
        sock.sendto(resp, addr)
    except Exception:
        pass
    finally:
        up.close()


def main():
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    s.bind(("127.0.0.1", 53))
    while True:
        data, addr = s.recvfrom(65535)
        threading.Thread(target=handle, args=(data, addr, s), daemon=True).start()


if __name__ == "__main__":
    main()
PYEOF
        log "installed dnsproxy.py (was missing)"
    fi
    if [ ! -f "$TS_DIR/genhosts.py" ]; then
        cat > "$TS_DIR/genhosts.py" <<'PYEOF'
#!/data/data/com.termux/files/usr/bin/python3
# Generate an /etc/hosts file from the root tailscaled's tailnet peers
# and Tailscale Services.
import json
import subprocess

TS = "/data/adb/tailscale/bin/tailscale"
SOCK = "/data/adb/tailscale/tailscaled.sock"
OUT = "/data/adb/tailscale/hosts"

def run(args):
    try:
        return json.loads(subprocess.check_output(
            [TS, "--socket=" + SOCK] + args, stderr=subprocess.DEVNULL))
    except Exception:
        return {}

lines = [
    "127.0.0.1       localhost",
    "::1             ip6-localhost",
]
seen = set()

def add(ip, names):
    for name in names:
        if name and name.startswith("100.") is False and name not in seen:
            pass
    for name in names:
        if name and name not in seen:
            seen.add(name)
            lines.append("%s\t%s" % (ip, name))

data = run(["status", "--json"])

nodes = [data.get("Self") or {}] + list((data.get("Peer") or {}).values())
for node in nodes:
    ips = [ip for ip in (node.get("TailscaleIPs") or []) if ip.startswith("100.")]
    if not ips:
        continue
    ip = ips[0]
    dns = (node.get("DNSName") or "").rstrip(".")
    host = node.get("HostName") or ""
    names = []
    if dns:
        names.append(dns)
        short = dns.split(".")[0]
        if short and short not in names:
            names.append(short)
    if host and " " not in host and host not in names:
        names.append(host)
    add(ip, names)

# Tailscale Services: not nodes, so `tailscale status` does not list them.
# They are reachable at their own TailVIP (Tailscale virtual IP), which
# resolves only via MagicDNS. Map the service MagicDNS names to those IPs
# so the rest of Android's resolver can reach them (needs SNI, so use the
# hostname, not the raw IP).
services = run(["service", "list", "--json"])
if isinstance(services, dict):
    services = []
for svc in services:
    ips = [ip for ip in (svc.get("Addrs") or []) if ip.startswith("100.")]
    if not ips:
        continue
    ip = ips[0]
    dns = (svc.get("Hostname") or "").rstrip(".")
    names = []
    if dns:
        names.append(dns)
        short = dns.split(".")[0]
        if short and short not in names:
            names.append(short)
    add(ip, names)

with open(OUT, "w") as f:
    f.write("\n".join(lines) + "\n")
PYEOF
        log "installed genhosts.py (was missing)"
    fi
    if [ ! -f "$TS_DIR/hosts.sh" ]; then
        cat > "$TS_DIR/hosts.sh" <<'SHEOF'
#!/system/bin/sh
# Refresh tailnet hostname mappings and expose them to Android's resolver.
# netd (dnsproxyd) lives in its own mount namespace, so the bind mount must
# be installed there too, with a SELinux label netd is allowed to read.
PY=/data/data/com.termux/files/usr/bin/python3
HOSTS=/data/adb/tailscale/hosts
NETD=$(pidof netd | awk '{print $1}')

$PY /data/adb/tailscale/genhosts.py || exit 1
chcon u:object_r:system_file:s0 "$HOSTS" 2>/dev/null

# Our own namespace (keeps /etc/hosts consistent for root tools).
umount /system/etc/hosts 2>/dev/null
mount -o bind "$HOSTS" /system/etc/hosts 2>/dev/null

# netd's namespace — this is what all apps actually use via dnsproxyd.
if [ -n "$NETD" ]; then
    nsenter -t "$NETD" -m -- umount /system/etc/hosts 2>/dev/null
    nsenter -t "$NETD" -m -- mount -o bind "$HOSTS" /system/etc/hosts 2>/dev/null
fi
exit 0
SHEOF
        chmod 755 "$TS_DIR/hosts.sh"
        log "installed hosts.sh (was missing)"
    fi
}

cmd_install() {
    detect
    if [ "$TS_BIN_OK" != 1 ]; then
        echo "ERROR: no tailscale binaries in $TS_DIR/bin — install the root" >&2
        echo "Tailscale service first (see header prereqs), then re-run install." >&2
        exit 1
    fi
    if [ "$Z_ENABLED" = 1 ]; then
        log "mode: three-way — work profile ${WORK_PROFILE_ID} detected (Tailscale + Happ + Zscaler)"
    else
        log "mode: two-way — no work profile (only Tailscale + Happ will be managed)"
    fi
    if [ "$HAPP_INSTALLED" = 0 ]; then
        warn "$HAPP_PKG not installed — two-way/three-way both need Happ in the main user"
    fi
    mkdir -p "$TS_DIR" /data/adb/service.d
    if [ "$SELF" != "$TS_DIR/3vpn-coexist.sh" ]; then
        cp "$SELF" "$TS_DIR/3vpn-coexist.sh" && log "deployed $TS_DIR/3vpn-coexist.sh"
    fi
    chmod 755 "$TS_DIR/3vpn-coexist.sh"
    write_helpers_if_missing

    cat > /data/adb/service.d/98-3vpn-coexist.sh <<'SHEOF'
#!/system/bin/sh
# Android 3-VPN coexistence watcher (installed by android-3vpn-coexist.sh install).
TS_DIR=/data/adb/tailscale
for i in $(seq 1 40); do
    [ "$(getprop sys.boot_completed)" = 1 ] && break
    sleep 3
done
sleep 5
if [ -x "$TS_DIR/3vpn-coexist.sh" ]; then
    nohup /system/bin/sh "$TS_DIR/3vpn-coexist.sh" boot >>"$TS_DIR/3vpn-coexist.log" 2>&1 &
fi
exit 0
SHEOF
    chmod 755 /data/adb/service.d/98-3vpn-coexist.sh
    log "installed boot hook /data/adb/service.d/98-3vpn-coexist.sh"

    reconcile 1
    if [ -f "$WATCH_PID" ] && kill -0 "$(cat "$WATCH_PID" 2>/dev/null)" 2>/dev/null; then
        log "watcher already running (pid $(cat "$WATCH_PID"))"
    else
        nohup /system/bin/sh "$TS_DIR/3vpn-coexist.sh" boot >>"$WATCH_LOG" 2>&1 &
        log "watcher started in background (log: $WATCH_LOG)"
    fi
    echo
    cmd_check
}

cmd_uninstall() {
    if [ -f "$WATCH_PID" ]; then
        _p=$(cat "$WATCH_PID" 2>/dev/null)
        [ -n "${_p:-}" ] && kill "$_p" 2>/dev/null && log "stopped watcher (pid $_p)"
        rm -f "$WATCH_PID"
    fi
    rm -rf "$LOCKDIR" 2>/dev/null; _LOCKED=0
    teardown_z
    "$IP" route flush table "$Z_TABLE" >/dev/null 2>&1 || true
    rm -f /data/adb/service.d/98-3vpn-coexist.sh "$TS_DIR/3vpn-coexist.sh"
    log "removed boot hook + deployed copy; Zscaler carve-out (rule $Z_RULE/table $Z_TABLE) removed."
    log "Left untouched: tailscaled, its rule $TS_RULE, dnsproxy, hosts (legacy watchdog still owns those)."
}

# ---------------- dispatch ----------------
case "$MODE" in
    check)     cmd_check ;;
    apply)     reconcile 1; echo; cmd_check ;;
    watch)     cmd_watch ;;
    boot)      cmd_boot ;;
    install)   cmd_install ;;
    uninstall) cmd_uninstall ;;
esac
