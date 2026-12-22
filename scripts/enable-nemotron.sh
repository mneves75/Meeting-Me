#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
rev=a4a2679591e9c9c2fa73c417f60c5cdc1930bdfb
repo=${1:-"$PWD/.build/fluid-source"}
if [[ ! -d "$repo/.git" ]]; then
  git init -q "$repo"
  git -C "$repo" fetch --depth=1 https://github.com/FluidInference/FluidAudio.git "$rev"
fi
mkdir -p Vendor/FluidAudio
git -C "$repo" archive "$rev" Sources/{FluidAudio,FastClusterWrapper,MachTaskSelfWrapper} LICENSE ThirdPartyLicenses | tar -x -C Vendor/FluidAudio
touch Package.swift
