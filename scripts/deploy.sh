#!/usr/bin/env bash
# Deploys Backstop end to end with one funded Base Sepolia key from .env (PRIVATE_KEY).
set -euo pipefail
cd "$(dirname "$0")/.."
set -a; source .env; set +a
BASE=${BASE_SEPOLIA_RPC:-https://sepolia.base.org}
LASNA=${LASNA_RPC:-https://lasna-rpc.rnk.dev/}
ME=$(cast wallet address --private-key "$PRIVATE_KEY")
echo "deployer $ME"

react_bal=$(cast balance "$ME" --rpc-url "$LASNA" --ether)
if (( $(echo "$react_bal < 2.5" | bc -l) )); then
  echo "Lasna balance $react_bal lREACT, requesting 10 from the Base Sepolia faucet"
  cast send 0x2afaFD298b23b62760711756088F75B7409f5967 "request(address)" "$ME" --value 0.03ether \
    --rpc-url "$BASE" --private-key "$PRIVATE_KEY" >/dev/null
  for _ in $(seq 1 60); do
    react_bal=$(cast balance "$ME" --rpc-url "$LASNA" --ether)
    (( $(echo "$react_bal >= 2.5" | bc -l) )) && break
    sleep 5
  done
  echo "Lasna balance $react_bal lREACT"
fi

nonce=$(cast nonce "$ME" --rpc-url "$LASNA")
RX_ADDR=$(cast compute-address "$ME" --nonce "$nonce" | awk '{print $NF}')
export RX_ADDR
echo "reactive will be $RX_ADDR"

mkdir -p deployments
forge script script/DeployBase.s.sol --rpc-url "$BASE" --broadcast --slow -q
VAULT=$(jq -r .vault deployments/base-sepolia.json)
ORACLE=$(jq -r .oracle deployments/base-sepolia.json)
MARKET=$(jq -r .marketId deployments/base-sepolia.json)
MORPHO=$(jq -r .morpho deployments/base-sepolia.json)

out=$(forge create src/BackstopReactive.sol:BackstopReactive --rpc-url "$LASNA" --private-key "$PRIVATE_KEY" \
  --broadcast --value 2ether --constructor-args 84532 "$MORPHO" "$ORACLE" "$VAULT" "$MARKET" 860000000000000000)
deployed=$(echo "$out" | awk '/Deployed to:/{print $3}')
echo "$out" | grep -E "Deployed to|Transaction hash"
[ "$(echo "$deployed" | tr A-F a-f)" = "$(echo "$RX_ADDR" | tr A-F a-f)" ] || { echo "reactive address mismatch: $deployed vs $RX_ADDR"; exit 1; }
jq --arg tx "$(echo "$out" | awk '/Transaction hash:/{print $3}')" '. + {reactiveDeployTx: $tx}' deployments/base-sepolia.json > deployments/all.json
echo "done: deployments/all.json"
