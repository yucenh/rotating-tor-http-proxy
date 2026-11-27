#!/bin/bash
set -euo pipefail

export TZ=UTC

TOR_INSTANCES="${TOR_INSTANCES:-10}"
TOR_REBUILD_INTERVAL="${TOR_REBUILD_INTERVAL:-1800}"
TOR_START_STAGGER="${TOR_START_STAGGER:-0}"
IP_CHECK_URL="${IP_CHECK_URL-https://checkip.amazonaws.com}"

log() {
   local level="info"
   local msg=""
   local ts
   if [[ $# -eq 1 ]]; then
      msg=$1
   elif [[ $# -ge 2 ]]; then
      level=$1
      msg=$2
   fi
   printf -v ts '%(%Y-%m-%dT%H:%M:%SZ)T' -1
   printf '%s [controller] [%s] %s\n' "${ts}" "${level}" "${msg}"
}

format_tor_log() {
   local idx=$1 line ts
   local re='^[A-Za-z]+ [0-9:. ]+(\[.*)'
   while IFS= read -r line; do
      line="${line%$'\r'}"
      printf -v ts '%(%Y-%m-%dT%H:%M:%SZ)T' -1
      if [[ "${line}" =~ ${re} ]]; then
         printf '%s [tor#%s] %s\n' "${ts}" "${idx}" "${BASH_REMATCH[1]}"
      else
         printf '%s [tor#%s] %s\n' "${ts}" "${idx}" "${line}"
      fi
   done
}

format_privoxy_log() {
   local idx=$1 line ts level
   local re='^[0-9-]+ [0-9:.]+ [0-9a-f]+ ([^:]+): (.*)'
   while IFS= read -r line; do
      line="${line%$'\r'}"
      printf -v ts '%(%Y-%m-%dT%H:%M:%SZ)T' -1
      if [[ "${line}" =~ ${re} ]]; then
         level="${BASH_REMATCH[1],,}"
         printf '%s [privoxy#%s] [%s] %s\n' "${ts}" "${idx}" "${level}" "${BASH_REMATCH[2]}"
      else
         printf '%s [privoxy#%s] %s\n' "${ts}" "${idx}" "${line}"
      fi
   done
}

format_haproxy_log() {
   local line ts tag
   local re='^(\[[^]]+\])[[:space:]]+\([0-9]+\)[[:space:]]*:[[:space:]]*(.*)'
   while IFS= read -r line; do
      line="${line%$'\r'}"
      printf -v ts '%(%Y-%m-%dT%H:%M:%SZ)T' -1
      if [[ "${line}" =~ ${re} ]]; then
         tag="${BASH_REMATCH[1],,}"
         printf '%s [haproxy] %s %s\n' "${ts}" "${tag}" "${BASH_REMATCH[2]}"
      else
         printf '%s [haproxy] %s\n' "${ts}" "${line}"
      fi
   done
}

tor_control_cmd() {
   local idx=$1
   local cmd=$2
   local ctrl_port=$((base_tor_ctrl_port + idx))
   local cookie_file="/var/local/tor/${idx}/control_auth_cookie"
   if [[ ! -r "${cookie_file}" ]]; then
      return 1
   fi
   local cookie_hex
   cookie_hex=$(od -An -tx1 -v "${cookie_file}" | tr -d ' \n')
   printf 'AUTHENTICATE %s\r\n%s\r\nQUIT\r\n' "${cookie_hex}" "${cmd}" |
      nc -w 5 127.0.0.1 "${ctrl_port}" 2>/dev/null | tr -d '\r' || true
}

is_tor_bootstrapped() {
   local idx=$1
   local response
   response=$(tor_control_cmd "${idx}" "GETINFO status/bootstrap-phase" || true)
   [[ "${response}" == *"PROGRESS=100"* ]]
}

wait_for_bootstrap() {
   local timeout_secs=60
   local elapsed=0
   log "Waiting for at least one Tor circuit to bootstrap (timeout: ${timeout_secs}s)..."
   while ((elapsed < timeout_secs)); do
      for ((i = 0; i < TOR_INSTANCES; i++)); do
         if is_tor_bootstrapped "${i}"; then
            log "Tor instance #${i} bootstrapped in ${elapsed}s; proxy is ready."
            return 0
         fi
      done
      sleep 2 &
      wait $! || true
      elapsed=$((elapsed + 2))
   done
   log "warn" "Timed out waiting ${timeout_secs}s for Tor bootstrap; continuing anyway"
}

rebuild_tor_circuit() {
   local idx=$1
   local ctrl_port=$((base_tor_ctrl_port + idx))
   local response
   response=$(tor_control_cmd "${idx}" "SIGNAL NEWNYM" || true)
   if [[ "${response}" == *"250 OK"*"250 OK"* ]]; then
      return 0
   fi
   log "warn" "Failed to send SIGNAL NEWNYM to tor#${idx} on port ${ctrl_port}"
   return 1
}

cleanup() {
   trap - SIGTERM SIGINT
   log "Received shutdown signal, stopping all services..."
   local pidfile
   for pidfile in /var/run/haproxy.pid /var/local/privoxy/*/privoxy.pid /var/local/tor/*/tor.pid; do
      if [[ -f "${pidfile}" ]]; then
         kill -TERM "$(cat "${pidfile}")" 2>/dev/null || true
      fi
   done
   local job_pids
   job_pids=$(jobs -p)
   if [[ -n "${job_pids}" ]]; then
      # shellcheck disable=SC2086
      kill -TERM ${job_pids} 2>/dev/null || true
   fi
   wait 2>/dev/null || true
   exit 0
}

trap cleanup SIGTERM SIGINT

if [[ ! "${TOR_INSTANCES}" =~ ^[0-9]+$ ]] || ((TOR_INSTANCES < 1 || TOR_INSTANCES > 40)); then
   log "fatal" "Environment variable TOR_INSTANCES must be an integer within the range of 1..40"
   exit 1
fi

if [[ ! "${TOR_REBUILD_INTERVAL}" =~ ^[0-9]+$ ]] || ((TOR_REBUILD_INTERVAL < 600)); then
   log "fatal" "Environment variable TOR_REBUILD_INTERVAL must be an integer >= 600 seconds"
   # otherwise external IP check endpoints may rate-limit requests
   exit 2
fi

if [[ ! "${TOR_START_STAGGER}" =~ ^[0-9]+$ ]] || ((TOR_START_STAGGER > 30)); then
   log "fatal" "Environment variable TOR_START_STAGGER must be an integer within the range of 0..30"
   exit 3
fi

base_tor_socks_port=10000
base_tor_ctrl_port=20000
base_http_port=30000

log "Start creating a pool of ${TOR_INSTANCES} tor instances..."

# "reset" the HAProxy config file because it may contain previous Privoxy instances from a prior container run
cp /etc/haproxy/haproxy.cfg.default /etc/haproxy/haproxy.cfg

for ((i = 0; i < TOR_INSTANCES; i++)); do
   #
   # start one tor instance
   #
   socks_port=$((base_tor_socks_port + i))
   ctrl_port=$((base_tor_ctrl_port + i))
   tor_data_dir="/var/local/tor/${i}"
   mkdir -p "${tor_data_dir}"
   chmod 700 "${tor_data_dir}"
   chown -R tor: "${tor_data_dir}"
   # spawn a child process to run tor in the foreground so logging to stdout is possible
   (tor --PidFile "${tor_data_dir}/tor.pid" \
      --SocksPort "127.0.0.1:${socks_port}" \
      --ControlPort "127.0.0.1:${ctrl_port}" \
      --DataDirectory "${tor_data_dir}" 2>&1 |
      format_tor_log "${i}") &

   #
   # start one privoxy instance connecting to the tor socks port
   #
   http_port=$((base_http_port + i))
   privoxy_data_dir="/var/local/privoxy/${i}"
   mkdir -p "${privoxy_data_dir}"
   chown -R privoxy: "${privoxy_data_dir}"
   cp /etc/privoxy/config.templ "${privoxy_data_dir}/config"
   sed -i \
      -e "s@PLACEHOLDER_CONFDIR@${privoxy_data_dir}@g" \
      -e "s@PLACEHOLDER_HTTP_PORT@${http_port}@g" \
      -e "s@PLACEHOLDER_SOCKS_PORT@${socks_port}@g" \
      "${privoxy_data_dir}/config"
   (privoxy \
      --no-daemon \
      --user privoxy \
      --pidfile "${privoxy_data_dir}/privoxy.pid" \
      "${privoxy_data_dir}/config" 2>&1 |
      format_privoxy_log "${i}") &

   #
   # "register" the privoxy instance with haproxy
   #
   printf '  server privoxy%d 127.0.0.1:%d check\n' "${i}" "${http_port}" >>/etc/haproxy/haproxy.cfg

   # Optional stagger to smooth CPU spikes on low-power devices such as Raspberry Pi
   if ((TOR_START_STAGGER > 0 && i + 1 < TOR_INSTANCES)); then
      sleep "${TOR_START_STAGGER}" &
      wait $! || true
   fi
done

#
# start HAProxy
#
(haproxy -db -- /etc/haproxy/haproxy.cfg 2>&1 | format_haproxy_log) &

# Wait until at least one Tor circuit has bootstrapped instead of a fixed sleep
wait_for_bootstrap

if [[ -n "${IP_CHECK_URL}" ]]; then
   curl -fsS --max-time 15 -x "http://127.0.0.1:3128" "${IP_CHECK_URL}" >/dev/null || true
fi

#
# endless loop to rebuild Tor circuits periodically (rolling stagger avoids simultaneous CPU spikes)
#
while :; do
   log "Waiting ${TOR_REBUILD_INTERVAL} seconds before rebuilding all Tor circuits..."
   sleep "${TOR_REBUILD_INTERVAL}" &
   wait $! || true

   log "Rebuilding all Tor circuits..."
   for ((i = 0; i < TOR_INSTANCES; i++)); do
      rebuild_tor_circuit "${i}" || true
      if ((i + 1 < TOR_INSTANCES)); then
         sleep 2 &
         wait $! || true
      fi
   done

   if [[ -n "${IP_CHECK_URL}" ]]; then
      for ((i = 0; i < TOR_INSTANCES; i++)); do
         http_port=$((base_http_port + i))
         ip=$(curl -fsS --max-time 15 -x "http://127.0.0.1:${http_port}" "${IP_CHECK_URL}" 2>/dev/null || echo "unavailable")
         log "Current external IP address of proxy #$((i + 1))/${TOR_INSTANCES}: ${ip}"
      done
   fi
done
