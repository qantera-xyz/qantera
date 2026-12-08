#!/usr/bin/env bash
# Fetches the third-party ML-DSA verifier (skalenetwork/mldsa-solidity, MIT) into contracts/lib at a pinned commit,
# with its own submodules (forge-std, OpenZeppelin, pq-verifier-interface). Not committed; run once before forge.
set -euo pipefail
cd "$(dirname "$0")"
PIN=088fee22dcacfc788fbf79bcc1b62daf4f26a5cf   # tag v1.0.0
mkdir -p lib
if [ ! -d lib/mldsa-solidity/.git ]; then
  git init -q lib/mldsa-solidity
  git -C lib/mldsa-solidity remote add origin https://github.com/skalenetwork/mldsa-solidity.git
fi
git -C lib/mldsa-solidity fetch -q --depth 1 origin "$PIN"
git -C lib/mldsa-solidity -c advice.detachedHead=false checkout -q "$PIN"
git -C lib/mldsa-solidity submodule update --init --recursive -q
test "$(git -C lib/mldsa-solidity rev-parse HEAD)" = "$PIN"
echo "mldsa-solidity ready at $PIN"
