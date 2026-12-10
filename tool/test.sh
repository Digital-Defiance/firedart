#!/usr/bin/env bash
# Runs the test suite against the Firebase Auth and Firestore emulators.
# Requires Java 11+ and Node.js; firebase-tools is fetched through npx when it
# is not installed. Extra arguments are passed to `dart test`.
#
# The emulator ports default to those in firebase.json (Auth 9099, Firestore
# 8080). Set AUTH_PORT and/or FIRESTORE_PORT when a port is already in use:
#   FIRESTORE_PORT=8085 tool/test.sh
set -euo pipefail
cd "$(dirname "$0")/.."

auth_port="${AUTH_PORT:-9099}"
firestore_port="${FIRESTORE_PORT:-8080}"

config_dir="$(mktemp -d)"
trap 'rm -rf "$config_dir"' EXIT
cat > "$config_dir/firebase.json" <<EOF
{
  "firestore": {},
  "emulators": {
    "auth": { "host": "127.0.0.1", "port": $auth_port },
    "firestore": { "host": "127.0.0.1", "port": $firestore_port },
    "ui": { "enabled": false },
    "singleProjectMode": true
  }
}
EOF

firebase_cmd=(firebase)
command -v firebase >/dev/null || firebase_cmd=(npx --yes firebase-tools)
"${firebase_cmd[@]}" emulators:exec --config "$config_dir/firebase.json" \
  --only auth,firestore --project demo-firedart "dart test $*"
