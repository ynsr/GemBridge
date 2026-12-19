#!/usr/bin/env bash
# Install GemBridge from a local checkout.
#
#   scripts/install-local.sh [options]
#
# Run from anywhere; the script locates the repository through its own path.
set -euo pipefail

DRY_RUN=0
PROXY_URL="${GEMBRIDGE_PROXY_URL:-http://localhost:10808}"
NO_PROXY_LIST="${GEMBRIDGE_NO_PROXY:-localhost,127.0.0.1,::1,.jibit.cloud}"
EXTRA_PATH="${GEMBRIDGE_EXTRA_PATH:-$HOME/.local/bin}"
SKIP_SYSTEMD_PROXY=0
NO_RESTART=0
EXTRA_ARGS=()

usage() {
	cat <<'EOF'
Install GemBridge from this local repository and configure the systemd user proxy drop-in.

Usage: scripts/install-local.sh [options] [-- uv-tool-install-args...]

Options:
  --proxy URL            Proxy URL for systemd task-gateway.service drop-in
                         (default: $GEMBRIDGE_PROXY_URL or http://localhost:10808)
  --no-proxy LIST        NO_PROXY list for systemd drop-in
                         (default: $GEMBRIDGE_NO_PROXY or localhost,127.0.0.1,::1,.jibit.cloud)
  --extra-path PATH      TASK_GATEWAY_EXTRA_PATH value for systemd drop-in
                         (default: $GEMBRIDGE_EXTRA_PATH or $HOME/.local/bin)
  --skip-systemd-proxy   Skip writing ~/.config/systemd/user/task-gateway.service.d/proxy.conf
  --no-restart           Reload systemd without restarting task-gateway.service
  --dry-run              Print install, systemd, and verification commands without running them
  -h, --help             Show this help
EOF
}

while [ $# -gt 0 ]; do
	case "$1" in
		-h | --help)
			usage
			exit 0
			;;
		--dry-run)
			DRY_RUN=1
			shift
			;;
		--proxy)
			PROXY_URL="${2-}"
			[ -n "$PROXY_URL" ] || { printf 'error: --proxy needs a value\n' >&2; exit 1; }
			shift 2
			;;
		--no-proxy)
			NO_PROXY_LIST="${2-}"
			[ -n "$NO_PROXY_LIST" ] || { printf 'error: --no-proxy needs a value\n' >&2; exit 1; }
			shift 2
			;;
		--extra-path)
			EXTRA_PATH="${2-}"
			[ -n "$EXTRA_PATH" ] || { printf 'error: --extra-path needs a value\n' >&2; exit 1; }
			shift 2
			;;
		--skip-systemd-proxy)
			SKIP_SYSTEMD_PROXY=1
			shift
			;;
		--no-restart)
			NO_RESTART=1
			shift
			;;
		--)
			shift
			EXTRA_ARGS+=("$@")
			break
			;;
		*)
			EXTRA_ARGS+=("$1")
			shift
			;;
	esac
done

SCRIPT_PATH="${BASH_SOURCE[0]}"
while [ -L "$SCRIPT_PATH" ]; do
	LINK_TARGET=$(readlink "$SCRIPT_PATH")
	case "$LINK_TARGET" in
		/*) SCRIPT_PATH="$LINK_TARGET" ;;
		*) SCRIPT_PATH="$(dirname -- "$SCRIPT_PATH")/$LINK_TARGET" ;;
	esac
done
REPO_ROOT=$(CDPATH='' cd -- "$(dirname -- "$SCRIPT_PATH")/.." && pwd -P)
cd "$REPO_ROOT"

step() { printf '\n▶ %s\n' "$1"; }
done_step() { printf '✓ %s\n' "$1"; }

step "install GemBridge from $REPO_ROOT"
if command -v uv >/dev/null 2>&1; then
	CMD=(uv tool install --force --editable "$REPO_ROOT" ${EXTRA_ARGS[@]+"${EXTRA_ARGS[@]}"})
else
	CMD=(python3 -m pip install --user -e "$REPO_ROOT" ${EXTRA_ARGS[@]+"${EXTRA_ARGS[@]}"})
fi

if [ "$DRY_RUN" -eq 1 ]; then
	printf '[dry-run] %s\n' "${CMD[*]}"
else
	"${CMD[@]}"
fi

step "verify installation"
if [ "$DRY_RUN" -eq 1 ]; then
	printf '[dry-run] gembridge --version\n'
else
	gembridge --version
fi

configure_systemd_proxy() {
	local dropin_dir="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user/task-gateway.service.d"
	local dropin_file="$dropin_dir/proxy.conf"

	if [ "$SKIP_SYSTEMD_PROXY" -eq 1 ]; then
		step "skip systemd proxy drop-in (--skip-systemd-proxy)"
		return 0
	fi
	if ! command -v systemctl >/dev/null 2>&1; then
		step "skip systemd proxy drop-in (systemctl not found)"
		return 0
	fi

	step "configure systemd user proxy drop-in ($dropin_file)"
	if [ "$DRY_RUN" -eq 1 ]; then
		printf '[dry-run] mkdir -p %s\n' "$dropin_dir"
		printf '[dry-run] write %s (PROXY=%s, NO_PROXY=%s, EXTRA_PATH=%s)\n' "$dropin_file" "$PROXY_URL" "$NO_PROXY_LIST" "$EXTRA_PATH"
		printf '[dry-run] systemctl --user daemon-reload\n'
		if [ "$NO_RESTART" -eq 0 ]; then
			printf '[dry-run] systemctl --user restart task-gateway.service (if active)\n'
		fi
		return 0
	fi

	mkdir -p "$dropin_dir"
	cat >"$dropin_file" <<EOF
[Service]
Environment="HTTP_PROXY=$PROXY_URL"
Environment="HTTPS_PROXY=$PROXY_URL"
Environment="ALL_PROXY=$PROXY_URL"
Environment="http_proxy=$PROXY_URL"
Environment="https_proxy=$PROXY_URL"
Environment="all_proxy=$PROXY_URL"
Environment="NO_PROXY=$NO_PROXY_LIST"
Environment="no_proxy=$NO_PROXY_LIST"
Environment="TASK_GATEWAY_EXTRA_PATH=$EXTRA_PATH"
Environment="VISUAL=code --wait"
Environment="EDITOR=code --wait"
Environment="PI_EDIT_VARIANT=hashline"
Environment="JAVA_HOME=/usr/lib/jvm/java-21-openjdk-amd64"
EOF
	chmod 600 "$dropin_file"
	systemctl --user daemon-reload
	if [ "$NO_RESTART" -eq 0 ] && systemctl --user is-active --quiet task-gateway.service; then
		step "restart task-gateway.service"
		systemctl --user restart task-gateway.service
	fi
}

configure_systemd_proxy

done_step "GemBridge local install finished"
