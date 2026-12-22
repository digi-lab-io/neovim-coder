#!/bin/sh
# Try neovim-coder against the throwaway local Coder from orca-coder's dev/coder-podman.
# TEST ONLY: the admin login below is the public test account from that README.
#
#   scripts/try-local.sh                  # plugin from this checkout, temp SSH config
#   scripts/try-local.sh --tag v0.2.0     # plugin installed by vim.pack at that tag
#   scripts/try-local.sh --real-ssh-config
#   scripts/try-local.sh -- <nvim args>   # extra args for nvim, e.g. --headless -c qa
#
# CODER_URL (default http://localhost:3000) picks another deployment. A non-local
# CODER_URL needs CODER_SESSION_TOKEN; the test-only password is only sent to localhost.
set -eu

ROOT=$(cd "$(dirname "$0")/.." && pwd)
TRY=/tmp/nvim-try
URL=${CODER_URL:-http://localhost:3000}
URL=${URL%/}
TAG=
REAL_SSH=0

while [ $# -gt 0 ]; do
  case $1 in
    --tag) [ $# -ge 2 ] || { echo "--tag needs a value, e.g. --tag v0.1.1" >&2; exit 2; }
      TAG=$2; shift 2 ;;
    --real-ssh-config) REAL_SSH=1; shift ;;
    --) shift; break ;;
    -h|--help) sed -n '2,11p' "$0"; exit 0 ;;
    *) echo "Unknown argument: $1 (see --help)" >&2; exit 2 ;;
  esac
done
case $TAG in
  ''|v[0-9]*.[0-9]*.[0-9]*) ;;
  *) echo "--tag must look like v0.1.1" >&2; exit 2 ;;
esac

case $URL in
  http://localhost|http://localhost:*|http://127.0.0.1|http://127.0.0.1:*|http://\[::1\]|http://\[::1\]:*) LOCAL=1 ;;
  http://*|https://*) LOCAL=0 ;;
  *) echo "CODER_URL must start with http:// or https://: $URL" >&2; exit 2 ;;
esac

if [ "$LOCAL" = 0 ] && [ -z "${CODER_SESSION_TOKEN:-}" ]; then
  echo "$URL is not local. Set CODER_SESSION_TOKEN (from $URL/cli-auth); the test password is never sent there." >&2
  exit 2
fi

if ! curl -fs -m 5 -o /dev/null "$URL/healthz"; then
  echo "No Coder answers at $URL." >&2
  if [ "$LOCAL" = 1 ]; then
    echo "Start the local test stack (orca-coder/dev/coder-podman/README.md):" >&2
    STACK="$ROOT/../orca-coder/dev/coder-podman"
    if [ -d "$STACK" ]; then STACK=$(cd "$STACK" && pwd); else STACK="<orca-coder>/dev/coder-podman"; fi
    echo "  cd $STACK && podman compose up -d" >&2
    echo "  podman compose logs -f coder-init   # wait for the token line, ~3 min the first time" >&2
  fi
  exit 1
fi

if [ "$LOCAL" = 1 ]; then
  # Public test-only credentials from orca-coder/dev/coder-podman/README.md.
  TOKEN=$(curl -fsS -m 10 "$URL/api/v2/users/login" -H 'Content-Type: application/json' \
    -d '{"email":"admin@example.test","password":"TestOnly-Passw0rd!"}' |
    sed -n 's/.*"session_token":"\([^"]*\)".*/\1/p')
  [ -n "$TOKEN" ] || { echo "Login as the test admin failed. Did coder-init finish?" >&2; exit 1; }
else
  TOKEN=$CODER_SESSION_TOKEN
fi

mkdir -p "$TRY/config" "$TRY/data" "$TRY/state" "$TRY/cache"
export XDG_CONFIG_HOME="$TRY/config" XDG_DATA_HOME="$TRY/data" XDG_STATE_HOME="$TRY/state" XDG_CACHE_HOME="$TRY/cache"
if [ "$REAL_SSH" = 1 ]; then
  unset CODER_NVIM_SSH_CONFIG
  SSH_F=
else
  export CODER_NVIM_SSH_CONFIG="$TRY/ssh_config"
  SSH_F="-F $CODER_NVIM_SSH_CONFIG "
fi

if [ -n "$TAG" ]; then
  WHEN=-c   # vim.pack.add after startup, so it sources the plugin itself
  LOAD="lua vim.pack.add({ { src = 'https://github.com/digi-lab-io/neovim-coder', version = '$TAG' } }, { confirm = false })"
  FROM="vim.pack, tag $TAG"
else
  WHEN=--cmd
  LOAD="set rtp^=$ROOT"
  FROM="this checkout ($ROOT)"
fi

cat <<EOF
Deployment:  $URL
Plugin:      $FROM
Neovim data: $TRY (delete it to start over)
SSH config:  ${CODER_NVIM_SSH_CONFIG:-~/.ssh/config (real)}

Session token$( [ "$LOCAL" = 1 ] && echo ' (TEST ONLY)' ): $TOKEN

In Neovim, type:
  :CoderAddDeployment      enter $URL
  :CoderSignIn             paste the token above
  :CoderWorkspaces
  :CoderStartWorkspace     pick test, wait for "test is running."
  :CoderRegisterHost       pick test
Then, in a shell:
  ssh ${SSH_F}coder-test    # or the name :CoderRegisterHost printed

EOF

exec nvim -u NONE --cmd 'set loadplugins' "$WHEN" "$LOAD" "$@"
