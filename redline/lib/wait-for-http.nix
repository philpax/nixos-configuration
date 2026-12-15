# Poll an HTTP endpoint until it answers, up to 60 seconds, then fail.
#
# For units that start alongside a server they talk to: Type=simple ordering only
# waits for exec, and the server may spend time on migrations and bootstrapping
# before it binds its port, so an immediate request gets connection refused.
{ pkgs }:
url: name: ''
  echo "Waiting for ${name} at ${url} ..."
  i=0
  until ${pkgs.curl}/bin/curl -fsS --max-time 5 \
      "${url}" >/dev/null 2>&1; do
    i=$((i + 1))
    if [ "$i" -ge 60 ]; then
      echo "ERROR: ${name} did not become ready within 60s"
      exit 1
    fi
    ${pkgs.coreutils}/bin/sleep 1
  done
  echo "${name} is up (waited ''${i}s)"
''
