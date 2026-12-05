#!/usr/bin/env bash
# Runs N full loops on the live deployment: open a position near max LTV, crash the oracle,
# wait for the BackstopVault liquidation, record origin -> reactive -> callback with block numbers
# and timestamps. Output: evidence/loops.csv
set -euo pipefail
cd "$(dirname "$0")/.."
set -a; source .env; set +a
N=${1:-10}
BASE=${BASE_SEPOLIA_RPC:-https://sepolia.base.org}
LASNA=${LASNA_RPC:-https://lasna-rpc.rnk.dev/}
D=deployments/all.json
USD=$(jq -r .tUSD $D); WETH=$(jq -r .tWETH $D); ORACLE=$(jq -r .oracle $D)
VAULT=$(jq -r .vault $D); RX=$(jq -r .reactive $D); MORPHO=$(jq -r .morpho $D); ID=$(jq -r .marketId $D)
MP="($USD,$WETH,$ORACLE,0x46415998764C29aB2a25CbeA6254146D50D22687,860000000000000000)"
ME=$(cast wallet address --private-key "$PRIVATE_KEY")
BPK=$(cast keccak "$(cast abi-encode 'f(uint256,string)' "$PRIVATE_KEY" backstop-borrower)")
BORROWER=$(cast wallet address --private-key "$BPK")
tx() { cast send "$@" --rpc-url "$BASE" --json; }

if (( $(echo "$(cast balance "$BORROWER" --rpc-url "$BASE" --ether) < 0.001" | bc -l) )); then
  tx "$BORROWER" --value 0.002ether --private-key "$PRIVATE_KEY" >/dev/null
fi
tx "$WETH" "approve(address,uint256)" "$MORPHO" "$(cast max-uint)" --private-key "$BPK" >/dev/null

mkdir -p evidence
[ -f evidence/loops.csv ] || echo "loop,borrower,originBlock,originTs,originTx,reactiveTx,callbackBlock,callbackTs,callbackTx,blocks,seconds,repaid,seized" > evidence/loops.csv
TOPIC=$(cast keccak "Backstopped(address,uint256,uint256,uint256)")
REQ=$(cast keccak "LiquidationRequested(address,uint256,uint256,uint256)")

for i in $(seq 1 "$N"); do
  tx "$USD" "mint(address,uint256)" "$ME" 40000000000000000000000 --private-key "$PRIVATE_KEY" >/dev/null
  tx "$VAULT" "deposit(uint256)" 40000000000000000000000 --private-key "$PRIVATE_KEY" >/dev/null
  tx "$ORACLE" "setPrice(uint256)" 3000000000000000000000000000000000000000 --private-key "$PRIVATE_KEY" >/dev/null

  tx "$WETH" "mint(address,uint256)" "$BORROWER" 10000000000000000000 --private-key "$BPK" >/dev/null
  tx "$MORPHO" "supplyCollateral((address,address,address,address,uint256),uint256,address,bytes)" "$MP" 10000000000000000000 "$BORROWER" 0x --private-key "$BPK" >/dev/null
  col=$(cast call "$MORPHO" "position(bytes32,address)(uint256,uint128,uint128)" "$ID" "$BORROWER" --rpc-url "$BASE" | sed -n 3p | awk '{print $1}')
  borrow=$(echo "$col * 3000 * 86 * 97 / 10000" | bc)
  tx "$MORPHO" "borrow((address,address,address,address,uint256),uint256,uint256,address,address)" "$MP" "$borrow" 0 "$BORROWER" "$BORROWER" --private-key "$BPK" >/dev/null

  r=$(tx "$ORACLE" "setPrice(uint256)" 2700000000000000000000000000000000000000 --private-key "$PRIVATE_KEY")
  b1=$(cast to-dec "$(echo "$r" | jq -r .blockNumber)"); otx=$(echo "$r" | jq -r .transactionHash)
  t1=$(cast block "$b1" --field timestamp --rpc-url "$BASE")

  found=""
  for _ in $(seq 1 120); do
    found=$(cast logs --address "$VAULT" "$TOPIC" --from-block "$b1" --rpc-url "$BASE" --json \
      | jq -c --arg b "$(cast to-uint256 "$b1")" '[.[] | select(.data[130:194] == ($b|ltrimstr("0x")))][0] // empty')
    [ -n "$found" ] && break
    sleep 0.5
  done
  [ -n "$found" ] || { echo "loop $i: no liquidation within 60s of block $b1"; exit 1; }
  b2=$(cast to-dec "$(echo "$found" | jq -r .blockNumber)"); ctx=$(echo "$found" | jq -r .transactionHash)
  t2=$(cast block "$b2" --field timestamp --rpc-url "$BASE")
  data=$(echo "$found" | jq -r .data)
  repaid=$(cast to-dec "0x${data:2:64}"); seized=$(cast to-dec "0x${data:66:64}")

  lb=$(cast block-number --rpc-url "$LASNA")
  rtx=$(cast logs --address "$RX" "$REQ" --from-block $((lb - 300)) --rpc-url "$LASNA" --json \
    | jq -r --arg b "$(cast to-uint256 "$b1")" '[.[] | select(.data[2:66] == ($b|ltrimstr("0x")))][0].transactionHash // "unknown"')

  secs=$((t2 - t1)); blocks=$((b2 - b1))
  echo "$i,$BORROWER,$b1,$t1,$otx,$rtx,$b2,$t2,$ctx,$blocks,$secs,$repaid,$seized" >> evidence/loops.csv
  echo "loop $i: price tick block $b1 -> liquidation block $b2 ($blocks blocks, ${secs}s) reactive $rtx"
done
tx "$ORACLE" "setPrice(uint256)" 3000000000000000000000000000000000000000 --private-key "$PRIVATE_KEY" >/dev/null
