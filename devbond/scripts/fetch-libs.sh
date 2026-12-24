#!/usr/bin/env bash
# Fetch contracts/lib at the commits FlapPoolLaunchVaultExample pins, when the submodules are not checked out.
set -euo pipefail
cd "$(dirname "$0")/../../contracts"
mkdir -p lib
fetch() { # dir repo commit
  if [ -e "lib/$1/.git" ] || [ -n "$(ls -A "lib/$1" 2>/dev/null)" ]; then echo "lib/$1 present"; return; fi
  mkdir -p "lib/$1"
  git -C "lib/$1" init -q
  git -C "lib/$1" remote add origin "https://github.com/$2.git"
  git -C "lib/$1" fetch -q --depth 1 origin "$3"
  git -C "lib/$1" checkout -q FETCH_HEAD
  echo "lib/$1 @ $3"
}
fetch forge-std foundry-rs/forge-std 978ac6fadb62f5f0b723c996f64be52eddba6801
fetch openzeppelin-contracts OpenZeppelin/openzeppelin-contracts dc44c9f1a4c3b10af99492eed84f83ed244203f6
fetch openzeppelin-contracts-upgradeable OpenZeppelin/openzeppelin-contracts-upgradeable 2d081f24cac1a867f6f73d512f2022e1fa987854
fetch solady vectorized/solady acd959aa4bd04720d640bf4e6a5c71037510cc4b
