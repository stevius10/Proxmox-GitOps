#!/usr/bin/env bash

log() { echo "[$1] $2"; }; err() { log "error" "$1"; exit 1; }

cfg() { local lib="${1:-}"
  [[ -f "$lib/config.local.json" ]] && echo "-j $lib/config.local.json" && return 0
  [[ -f "$lib/config.json" ]]       && echo "-j $lib/config.json"; }

pre() { set -eo pipefail
  command -v docker >/dev/null || err "missing docker"
  if command -v md5sum >/dev/null; then MD5=(md5sum); else command -v md5 >/dev/null || err "missing md5"; MD5=(md5 -q); fi
  if [[ "$(basename "$(pwd)")" == "local" ]]; then cd ..; fi
}; pre

arg() { local args=(); val() { [[ -n "$2" && "$2" != -* ]] || err "missing value for $1"; }
  use()   { printf '%b' "\nUsage: $0 [OPTIONS] [stage] [<lib>]\n\n" \
    "Options:\n  -i, --init <bool>\n  -l, --log-level <level>\n  -p, --port <port>\n  -r, --restart\n  -s, --suffixes <list>\n  -u, --unmanaged\n  -v, --verbose\n\n" \
    "Actions:\n  $0 deploy [stage] [<lib>]\n  $0 help\n  $0 sync\n\nUsage:\n  $0\n  $0 bridge\n  $0 deploy stage\n  $0 --unmanaged\n  $0 -s \"customize\" -l error --restart\n\n"; }

  while [[ $# -gt 0 ]]; do case "$1" in
    -i|--init)         val "$@"; INIT="$2"; shift ;;
    -l|--log-level)    val "$@"; LOG_LEVEL="$2"; shift ;;
    -p|--port)         val "$@"; PORT="$2"; shift ;;
    -r|--restart)      RESTART="true" ;;
    -s|--suffixes)      val "$@"; SUFFIXES="$2"; shift ;;
    -u|--unmanaged)    UNMANAGED="true" ;;
    -v|--verbose)      LOG_LEVEL="debug" ;;
    help|-h|--help)    use; exit 0 ;;
    -*)                err "unknown option: $1" ;;
    *)                 args+=("$1") ;;
  esac; shift; done; set -- "${args[@]}"
  case "$1" in
    deploy)
      shift; DEPLOY=main; [[ "$1" =~ ^(main|stage)$ ]] && DEPLOY="$1" && shift
      if [[ $# -gt 0 ]]; then
        [[ "$1" != config && "$1" != sync && "$1" =~ ^[a-zA-Z0-9_][a-zA-Z0-9_.-]*$ && -f "./libs/$1/container.env" ]] || err "unknown library: $1"; DEPLOY="$DEPLOY/$1"; UNMANAGED="true"; shift
      fi ;;
    sync) [[ $# -eq 1 ]] || err "unexpected argument: $2"; shift; source ./container.env || source ../container.env || true ;;
    *) if [[ $# -gt 0 ]]; then LIB="$1"; shift; fi ;;
  esac
  [[ $# -eq 0 ]] || err "unexpected argument: $1"
}

LOCAL="./local"; LIB="config"; LOG_LEVEL="info"; PORT=""; RESTART="false"; UNMANAGED="false"; DEPLOY=""; SCRIPT="$(basename "$0")"; arg "$@";

if [[ "$UNMANAGED" == "true" ]]; then
  case "$(uname -s)" in
    Darwin) LOCAL_HOST="$(ipconfig getifaddr "$(route -n get default 2>/dev/null | awk '/interface:/{print $2; exit}')" 2>/dev/null || true)" ;;
    Linux)  LOCAL_HOST="$(ip route get 1.1.1.1 2>/dev/null | awk '{for (i=1; i<=NF; i++) if ($i == "src") {print $(i+1); exit}}' || true)" ;;
    *) err "no network address on $(uname -s)" ;;
  esac; [[ "$LOCAL_HOST" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ && "$LOCAL_HOST" != 127.* && "$LOCAL_HOST" != 0.* ]] || err "--unmanaged could not detect a LAN-reachable IPv4 address"
fi

init() { local recipe lib
  keys() { local dir="${LOCAL}/share/.keys" id key pub pt pb dt db ids=(); command -v ssh-keygen >/dev/null || return 0;
    generate() { rm -f -- "$key" "$key.pub" && ssh-keygen -q -t ed25519 -N "" -f "$key" </dev/null >/dev/null 2>&1 && ids+=("$id") || log "init" "cannot create key $id"; }
    while IFS= read -r id; do
      [[ -n "$id" ]] || continue; key="${dir}/${id}"
      { pub=$(ssh-keygen -y -P "" -f "$key" </dev/null 2>/dev/null) && { read -r pt pb _ < "$key.pub"; } 2>/dev/null && read -r dt db _ <<< "$pub" && [[ -n "$db" && "$dt $db" == "$pt $pb" ]]; } || generate
    done < <(find . -type f -name '*.env' -not -path './.git/*' -exec bash -c 'for f; do ( source "$f" && [[ "${ID:-}" =~ ^[0-9]+$ ]] && echo "$ID"; ); done; ' _ {} + | sort -u)
    if (( ${#ids[@]} )); then log "init" "./local/share (${ids[*]})"; fi
  }; mkdir -p "${LOCAL}/share"/{.certs/.lego,.local,.keys,snapshots}
  for recipe in ./libs/*/recipes/*.rb; do
    [[ -f "$recipe" ]] || continue; grep -Eq 'Utils\.snapshot([[:space:](]|$)' "$recipe" || continue
    lib="${recipe#./libs/}"; mkdir -p "${LOCAL}/share/snapshots/${lib%%/*}" || true
  done; keys
}; [[ -d "${LOCAL}/share" || "${INIT:-true}" == "true" ]] && init

NAME="$(basename "$(pwd)${LIB:+/config/libs/$LIB}" | tr '[:upper:]' '[:lower:]' | sed 's/[^a-z0-9]//g')"
CONFIG=$(cfg "${LOCAL}" || cfg "./libs/${LIB:-config}" || true)
LIBS="['/tmp/config','/tmp/config/libs']"


# Container

DOCKER_IMAGE="$(basename "$(pwd)" | tr '[:upper:]' '[:lower:]' | sed 's/[^a-z0-9]//g')"
DOCKER_FILE="${LOCAL}/Dockerfile"; DOCKER_WAIT="${DOCKER_WAIT:-3}"
DOCKER_CONTAINER="${LIB:-"$NAME"}"
SHARE_VOLUME="${DOCKER_IMAGE}-config-share"

HASH_BASE=$(find "base" -type f -not -path "*/.git/*" -not -path "*/roles/container/*" -print0 2>/dev/null | LC_ALL=C sort -z | xargs -0 "${MD5[@]}" 2>/dev/null | awk '{print $1}' | "${MD5[@]}" | awk '{print $1}')
HASH_SUM=$(printf '%s%s' "$("${MD5[@]}" "$DOCKER_FILE" | awk '{print $1}')" "$HASH_BASE" | "${MD5[@]}" | awk '{print $1}')
IMAGE_REF="${DOCKER_IMAGE}:${HASH_SUM}"

case "$(uname -m)" in aarch64|arm64) TARGETARCH="arm64" ;; x86_64) TARGETARCH="amd64" ;; *) TARGETARCH="amd64" ;; esac;
export DOCKER_DEFAULT_PLATFORM="${DOCKER_DEFAULT_PLATFORM:-linux/$TARGETARCH}"

DOCKER_PS=(docker ps -a --format '{{.Names}}')
if ! CONTAINERS=$("${DOCKER_PS[@]}" 2>/dev/null); then
    docker desktop start --timeout 60 >/dev/null 2>&1 || true
    CONTAINERS=$("${DOCKER_PS[@]}") || err "container: Docker unavailable"
fi

if grep -Fxq -- "$DOCKER_CONTAINER" <<< "$CONTAINERS"; then
    log "container" "clean"
    docker stop "$DOCKER_CONTAINER" >/dev/null || true
    sleep "$DOCKER_WAIT"
    docker rm -f -v "$DOCKER_CONTAINER" >/dev/null || true
    sleep "$DOCKER_WAIT"
fi

if ! docker image inspect "$IMAGE_REF" >/dev/null 2>&1; then
    log "container" "image"
    docker build --build-arg TARGETARCH="$TARGETARCH" -t "$IMAGE_REF" -f "$DOCKER_FILE" "$(pwd)" || err "container: build"
fi

log "container" "start"
DOCKER_OPTIONS=()
if [[ "$UNMANAGED" == "true" ]]; then
    DOCKER_OPTIONS+=(--mount "type=volume,source=${SHARE_VOLUME},target=/share,volume-nocopy" -p 445:445 -e "IP=${LOCAL_HOST}" -e "SHARE_HOST=${LOCAL_HOST}" -e "UNMANAGED=true")
    [[ -d "${LOCAL}/share" ]] && DOCKER_OPTIONS+=(--mount "type=bind,source=$(pwd)/${LOCAL#./}/share,target=/share-seed,readonly")
elif [[ "$LIB" != "config" ]]; then
    DOCKER_OPTIONS+=(--mount "type=volume,source=${SHARE_VOLUME},target=/share,volume-nocopy")
    [[ -d "${LOCAL}/share" ]] && DOCKER_OPTIONS+=(--mount "type=bind,source=$(pwd)/${LOCAL#./}/share,target=/share-seed,readonly")
elif [[ -d "${LOCAL}/share" ]]; then
    DOCKER_OPTIONS+=(-v "${LOCAL}/share:/share:ro")
fi
if [[ "$LIB" != "config" ]]; then DOCKER_OPTIONS+=(-p "${PORT:-80}:${PORT:-80}" -e HOST=host.docker.internal); else DOCKER_OPTIONS+=(-p "${PORT:-8080}:8080" -p 2222:2222); fi
CONTAINER_ID=$(docker run -d --privileged --cgroupns=host -v /sys/fs/cgroup:/sys/fs/cgroup:rw --add-host=host.docker.internal:host-gateway \
    "${DOCKER_OPTIONS[@]}" \
    --name "$DOCKER_CONTAINER" --platform "linux/${TARGETARCH}" -w /tmp/config "$IMAGE_REF" sleep infinity) || err "container: startup"

if [[ "$UNMANAGED" == "true" || "$LIB" != "config" ]]; then
  docker exec "$CONTAINER_ID" bash -c 'mkdir -p /share/.keys /share/.certs
    if [ -d /share-seed ]; then cp -an /share-seed/. /share/; fi
    if [ ! -f "/share/.keys/${ID:-100}" ]; then ssh-keygen -q -t ed25519 -N "" -f "/share/.keys/${ID:-100}"; fi
    chown -R app:config /share/.keys
    find /share/.keys -type f ! -name "*.pub" -exec chmod 600 {} +
    find /share/.keys -type f -name "*.pub" -exec chmod 644 {} +' || err "share: initialization"
fi

# Main

files() { log "${DOCKER_CONTAINER} [${CONTAINER_ID:0:6}]" "files"
  docker exec "$CONTAINER_ID" bash -c "rm -rf /tmp/config/*" || err "files: cleanup"
  docker cp "$(pwd)/." "$CONTAINER_ID:/tmp/config/" || err "files: add"

  if [[ "${LIB}" != "config" ]]; then
    docker exec "$CONTAINER_ID" bash -c "mkdir -p '/tmp/config/libs/${LIB}/libraries' && \
      cp -a /tmp/config/config/libraries/. '/tmp/config/libs/${LIB}/libraries/'" || err "files: libraries"
  fi
}; files

if [[ -n "${IP}" && -n "${ID}" ]]; then # (sync) . container.env

  # Synchronize Remote
  docker exec "$CONTAINER_ID" bash -c "tar -cz -C /tmp config | ssh -o StrictHostKeyChecking=no -i \"/share/.keys/${ID}\" \"config@${IP}\" '\
    sudo rm -rf /tmp/config && sudo tar -xz -C /tmp; sudo -E IP=\"${IP}\" ID=\"${ID}\" PWD=/tmp/config \
      cinc-client -j \"/tmp/config/local/config\$( [ -f /tmp/config/local/config.local.json ] && echo \".local\" ).json\" --local-mode --config-option cookbook_path=\"/tmp/config\" -o \"config::repo\" '" || err "sync"; exit 0
else

  # Configure Local
  configuration() { local recipe="${1:-default}"; log "${DOCKER_CONTAINER} [${CONTAINER_ID:0:6}]" "$LIB::$recipe"
    docker exec -e "DEPLOY=${2:-}" "$CONTAINER_ID" bash -c 'sudo $(sudo -u config env) PWD=/tmp/config --preserve-env=ID,HOST,IP,UNMANAGED,DEPLOY \
      cinc-client -l '"$LOG_LEVEL"' --local-mode --config-option node_path=/tmp/nodes --config-option cookbook_path='"$LIBS"' '"$CONFIG"' -o '"$LIB::$recipe"''  || err "configuration: execution"
  }
  if [[ "$UNMANAGED" == "true" ]]; then
    configuration; LIB="share"; configuration; LIB="config"; configuration deploy "$DEPLOY"
  else configuration default "$DEPLOY"; fi

  # Local Development and Reconfiguration
  if [[ -z "${SUFFIXES+x}" ]]; then if [[ "${LIB}" != "config" ]]; then SUFFIXES=("default"); else SUFFIXES=("repo"); fi; fi

  while true; do echo -n "$LIB::${SUFFIXES[*]} or $LIB::"; read -r input || break; [[ -n "$input" ]] && read -r -a SUFFIXES <<< "$input"
    files && (for s in "${SUFFIXES[@]}"; do configuration "$s"; done)

    if [[ "${RESTART}" == "true" ]]; then
      log "${DOCKER_CONTAINER} [${CONTAINER_ID:0:6}]" "restart"
      sleep "$DOCKER_WAIT" && docker restart "$CONTAINER_ID"
    fi
  done

fi
