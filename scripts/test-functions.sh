#!/usr/bin/env bash
# Type-checks and tests the Edge Functions with Deno (everything outside is faked: no network calls, no keys).
# Runs from a copy outside the project so Deno doesn't pick up its node_modules.
set -euo pipefail
cd "$(dirname "$0")/.."
DENO=${DENO:-$(command -v deno || echo "npx --yes deno@2.9.9")}
tmp=$(mktemp -d)
cp -r supabase/functions/. "$tmp"; cd "$tmp"
$DENO test --no-lock --allow-net --allow-env --allow-read .
