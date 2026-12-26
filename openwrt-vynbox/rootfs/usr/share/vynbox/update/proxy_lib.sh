# shellcheck shell=sh
# VynBox's sing-box is private; HomeProxy owns the public system binary.
VYNBOX_SINGBOX_BIN_DIR="/usr/share/vynbox/bin"
VYNBOX_SINGBOX_RUNTIME_CONFIG="/var/run/vynbox/sing-box/config.json"

# Shared proxy detection for vynbox's own outbound requests.
#
# vynbox's self-initiated downloads (update checks, component/panel/core/geoip
# downloads, subscriptions) and health checks must reach GitHub through the
# running core, otherwise they leak out direct and stall behind the GFW. Route
# them through the core's mixed port whenever a core is running — in BOTH modes:
#   - core-only mode deliberately skips TPROXY to coexist with other plugins;
#   - normal mode used to rely on transparent redirect, but the router's OWN
#     output redirect is fragile (e.g. PPPoE/GL.iNet stacks where Redirect to
#     loopback never completes — issue #25), so don't depend on it. The explicit
#     mixed port works on every network stack.
# When no core is running (e.g. bootstrapping the very first core download),
# returns empty so the caller falls back to direct / mirror sources.
#
# Port source depends on the running VynBox kernel. The liveness gate uses the
# procd owner instead of a binary name, because other proxy plugins may run the
# same binaries:
#   sing-box                      -> private runtime config mixed inbound
#                                    (an imported profile may carry its own port)
#   mihomo / clash-meta / smart   -> /etc/vynbox/config.yaml mixed-port
#                                    (a custom config's port may differ from uci)
# uci mixed_port is the last-resort fallback for both.
vynbox_running_core_type() {
	_cdp_type="$(uci -q get vynbox.config.core_type 2>/dev/null)"
	case "$_cdp_type" in
		singbox)
			_cdp_service="vynbox"
			_cdp_filter='@.vynbox.instances.singbox.pid'
			;;
		*)
			_cdp_type="mihomo"
			_cdp_service="vynbox"
			_cdp_filter='@.vynbox.instances.*.pid'
			;;
	esac

	_cdp_pid="$(ubus call service list "{\"name\":\"$_cdp_service\",\"verbose\":true}" 2>/dev/null \
		| jsonfilter -e "$_cdp_filter" 2>/dev/null | head -n1)"
	[ -n "$_cdp_pid" ] && [ -d "/proc/$_cdp_pid" ] || return 1
	if [ "$_cdp_type" = "singbox" ]; then
		local _cdp_exe _cdp_cmdline
		_cdp_exe="$(readlink -f "/proc/$_cdp_pid/exe" 2>/dev/null)"
		case "$_cdp_exe" in
			"$VYNBOX_SINGBOX_BIN_DIR/sing-box-stable"|"$VYNBOX_SINGBOX_BIN_DIR/sing-box-alpha") ;;
			*)
				_cdp_cmdline="$(tr '\000' ' ' < "/proc/$_cdp_pid/cmdline" 2>/dev/null)"
				case "$_cdp_cmdline" in
					"$VYNBOX_SINGBOX_BIN_DIR/sing-box-stable"|"$VYNBOX_SINGBOX_BIN_DIR/sing-box-stable "*|"$VYNBOX_SINGBOX_BIN_DIR/sing-box-alpha"|"$VYNBOX_SINGBOX_BIN_DIR/sing-box-alpha "*) ;;
					*) return 1 ;;
				 esac
				;;
		esac
	fi
	printf '%s' "$_cdp_type"
}

vynbox_detect_proxy() {
	_cdp_type="$(vynbox_running_core_type)" || return 0
	_cdp_port=""
	if [ "$_cdp_type" = "singbox" ]; then
		_cdp_port="$(jsonfilter -i "$VYNBOX_SINGBOX_RUNTIME_CONFIG" \
			-e '@.inbounds[@.type="mixed"].listen_port' 2>/dev/null | head -n 1)"
	else
		# prefer mixed-port (HTTP+SOCKS) over plain port; a single two-pattern
		# sed would return whichever appears first by line order, so loop by key
		for _cdp_key in mixed-port port socks-port; do
			# config.yaml may link to the compiled single-line JSON runtime config
			if [ "$(head -c 1 /etc/vynbox/config.yaml 2>/dev/null)" = "{" ]; then
				_cdp_port="$(jsonfilter -i /etc/vynbox/config.yaml -e "@[\"${_cdp_key}\"]" 2>/dev/null | head -n 1)"
			else
				_cdp_port="$(sed -n "s/^[[:space:]]*${_cdp_key}:[[:space:]]*\([0-9][0-9]*\).*/\1/p" \
					/etc/vynbox/config.yaml 2>/dev/null | head -n 1)"
			fi
			[ -n "$_cdp_port" ] && break
		done
	fi
	[ -n "$_cdp_port" ] || _cdp_port="$(uci -q get vynbox.config.mixed_port 2>/dev/null)"
	[ -n "$_cdp_port" ] || return 0
	printf 'http://127.0.0.1:%s' "$_cdp_port"
}
