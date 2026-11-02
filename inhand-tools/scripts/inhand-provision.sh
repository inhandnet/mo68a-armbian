#!/bin/bash
# InHand early-boot provisioning from EEPROM ONIE TLV.
# Runs before network-pre.target to:
#   1. Read EEPROM ONIE TLV data
#   2. Write /run/inhand-syseeprom.json for other services / users
#   3. Apply Base MAC Address to eth0 (before it comes UP)
# Exits 0 on missing/empty EEPROM (non-fatal).
set -u
LOG_TAG="inhand-provision"
INFO=/run/inhand-syseeprom.json
EEPROM_TOOL=/usr/local/sbin/onie-tlv-read
IFACE=eth0

log() { logger -t "$LOG_TAG" -- "$@"; echo "[$LOG_TAG] $@"; }

# 1. Wait briefly for EEPROM sysfs node
for i in {1..20}; do
    [ -e /sys/bus/i2c/devices/*-0050/eeprom ] && break
    sleep 0.1
done

# 2. Dump to JSON (tool exits non-zero on missing header — treat as blank)
if ! JSON=$("$EEPROM_TOOL" --json 2>/dev/null); then
    log "EEPROM empty or unparseable; skipping"
    exit 0
fi
echo "$JSON" > "$INFO"
chmod 0644 "$INFO"
log "wrote $INFO"

# 3. Extract Base MAC Address
MAC=$(echo "$JSON" | python3 -c "import sys,json; d=json.load(sys.stdin); print(d['fields'].get('base_mac_address',''))")

if [ -n "$MAC" ] && [ "$MAC" != "" ]; then
    # Only apply if different from current
    CUR=$(cat "/sys/class/net/$IFACE/address" 2>/dev/null | tr 'A-Z' 'a-z')
    NEW=$(echo "$MAC" | tr 'A-Z' 'a-z')
    if [ "$CUR" != "$NEW" ]; then
        ip link set dev "$IFACE" down 2>/dev/null
        if ip link set dev "$IFACE" address "$MAC" 2>/dev/null; then
            log "applied MAC $MAC to $IFACE (was $CUR)"
        else
            log "FAILED to set MAC $MAC on $IFACE"
        fi
        ip link set dev "$IFACE" up 2>/dev/null
    else
        log "$IFACE MAC already $MAC — no change"
    fi
fi

