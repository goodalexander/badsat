#!/usr/bin/env bash
# Pull the mainnet test vectors from a Bitcoin Core node with txindex=1.
#   BITCOIN_CLI="bitcoin-cli -datadir=/path/to/data" tools/vectors/pull_mainnet.sh
# Writes contracts/vectors/block170.txt and contracts/vectors/headers.txt.
set -euo pipefail
C=${BITCOIN_CLI:-bitcoin-cli}
OUT=$(cd "$(dirname "$0")/../../contracts/vectors" && pwd)

{
  H=$($C getblockhash 170)
  echo "hash170 $H"
  echo "header170 $($C getblockheader "$H" false)"
  $C getblock "$H" 1 | python3 -c 'import sys,json;b=json.load(sys.stdin);print("txs170"," ".join(b["tx"]));print("merkle170",b["merkleroot"]);print("bits170",b["bits"])'
  CB=$($C getblock "$H" 1 | python3 -c 'import sys,json;print(json.load(sys.stdin)["tx"][0])')
  echo "cbtx170 $($C getrawtransaction "$CB")"
  # Block 170 tx 1: the first Bitcoin payment, spending block 9's coinbase.
  echo "spend170 $($C getrawtransaction f4184fc596403b9d638783cf57adfe4c75c605f6356fbc91338530e9831e9e16)"
  echo "prev9 $($C getrawtransaction 0437cd7f8525ceed2324359c2d0ba26006d92d856a9c20fa0241106ee5a597c9)"
  for h in 169 171; do echo "header$h $($C getblockheader "$($C getblockhash $h)" false)"; done
  echo "header0 $($C getblockheader "$($C getblockhash 0)" false)"
  echo "header1 $($C getblockheader "$($C getblockhash 1)" false)"
  echo "header2016 $($C getblockheader "$($C getblockhash 2016)" false)"
} > "$OUT/block170.txt"

# Heights 0-260 and 30230-34300: the latter spans the first difficulty change, at 32,256.
for h in $(seq 0 260) $(seq 30230 34300); do
  echo "$h $($C getblockheader "$($C getblockhash "$h")" false)"
done > "$OUT/headers.txt"
echo "wrote $OUT/block170.txt and $OUT/headers.txt"
