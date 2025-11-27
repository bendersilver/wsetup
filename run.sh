#!/usr/bin/env bash

WGDIR="/etc/wireguard"
CONF_FILE=""
IFCE=""
IFCE_PUB=""

PRIV_KEY=$(wg genkey)
PBUB_KEY=$(wg pubkey <<< "$PRIV_KEY")

ETH_IFCE=$(ip route show default | awk '{print $5}')
ETH_IP=$(hostname -I | awk '{print $1;}')
ETH_PORT=55283
LAST_IP=""
OCT1=172
OCT2=16
OCT3=0
OCT4=1

if [[ $EUID -ne 0 ]]; then
    echo "this script requires root privileges to execute!"
    exit 1
fi

if ! dpkg-query -W --showformat='${Status}' wireguard 2>/dev/null | grep -q "install ok installed"
then
    apt install wireguard wireguard-tools
fi

if [ ! -d "$WGDIR" ]; then
    echo "directory $WGDIR does not exist. Terminating..."
    exit 1
fi

cd "$WGDIR"

read -p "interface name (default: wg0): " IFCE
if [[ -z "$IFCE" ]]; then
    IFCE="wg0"
fi

OCT3=$(expr $OCT3 + $(echo "$IFCE" | grep -o "[0-9]\+$"))
ETH_PORT=$(expr $ETH_PORT + $(echo "$IFCE" | grep -o "[0-9]\+$"))

CONF_FILE="$WGDIR/$IFCE.conf" 

if [ ! -f "$CONF_FILE" ]; then
    read -p "$IFCE interface is not set up. Would you like to create it? (Yn, default: Y): " OK
    if [[ -z $OK || $OK == "Y" || $OK == "y" ]]; then

        read -p "configure the server's starting local IP address (default $OCT1.$OCT2.$OCT3.$OCT4):" LAST_IP
        if [[ -z "$LAST_IP" ]]; then
            LAST_IP="$OCT1.$OCT2.$OCT3.$OCT4"
        fi


        read -p "specify the listening port for WireGuard connections (default: $ETH_PORT): " ETH_PORT_TMP
        if [[ ! -z "$ETH_PORT_TMP" ]]; then
            ETH_PORT=$ETH_PORT_TMP
        fi

        if grep -q -P -r "^ListenPort[\s]*=[\s]*$ETH_PORT[\s]*$" "$WGDIR" || ss -tuln | grep -q ":$ETH_PORT\b"
        then
                echo "port $ETH_PORT is already in use"
                exit 1
        fi

        touch "$CONF_FILE"
        chmod 0600 "$CONF_FILE"
        echo "[Interface]" >> "$CONF_FILE"
        echo "PrivateKey = $(wg genkey)" >> "$CONF_FILE"
        echo "Address = $LAST_IP/32" >> "$CONF_FILE"
        echo -e "ListenPort = $ETH_PORT\n" >> "$CONF_FILE"
        echo "PostUp = iptables -A FORWARD -i $IFCE -j ACCEPT; iptables -t nat -A POSTROUTING -o $ETH_IFCE -j MASQUERADE" >> "$CONF_FILE"
        echo "PostDown = iptables -D FORWARD -i $IFCE -j ACCEPT; iptables -t nat -D POSTROUTING -o $ETH_IFCE -j MASQUERADE" >> "$CONF_FILE"
        
        systemctl enable "wg-quick@$IFCE.service"
    else
        exit 1
    fi
fi

LAST_IP=$(grep -v "^#" "$CONF_FILE" | grep -oE '[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}' | sort -n | tail -1)
ETH_PORT=$(grep -v "^#" "$CONF_FILE" | grep "ListenPort" | awk '{print $3;}')
IFCE_PUB=$(grep -v "^#" "$CONF_FILE" | grep "PrivateKey" | awk '{print $3;}' | wg pubkey)

IFS='.' read -r OCT1 OCT2 OCT3 OCT4 <<< "$LAST_IP"
NEW_OCT4=$((10#$OCT4 + 1))
if [ "$NEW_OCT4" -gt 255 ]; then
    echo "ip address exhausted"
    exit 1
fi

PRIV_KEY=$(wg genkey)
PBUB_KEY=$(wg pubkey <<< "$PRIV_KEY")

echo -e "\n[Peer]" >> $CONF_FILE
echo "PublicKey = $PBUB_KEY" >> $CONF_FILE
echo "AllowedIPs = $OCT1.$OCT2.$OCT3.$NEW_OCT4/32" >> $CONF_FILE
echo "PersistentKeepalive = 25" >> $CONF_FILE

wg-quick down $IFCE
wg-quick up $IFCE

echo ""
echo "[Interface]"
echo "PrivateKey = $PRIV_KEY"
echo "Address = $OCT1.$OCT2.$OCT3.$NEW_OCT4/32"
echo ""
echo "[Peer]"
echo "PublicKey = $IFCE_PUB"
echo "AllowedIPs = $OCT1.$OCT2.$OCT3.0/32"
echo "Endpoint = $ETH_IP:$ETH_PORT"
echo "PersistentKeepalive = 25"
echo ""
