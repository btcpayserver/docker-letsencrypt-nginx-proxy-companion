#!/bin/bash
# Run inside the built companion image, with networking disabled.
set -eo pipefail

# shellcheck source=app/functions.sh
source /app/functions.sh
(
    set -u
    unset ACME_CA_URI
    load_acme_ca_uri
    [[ ! -v ACME_CA_URI ]]
)
for value in production prod https://acme-v01.api.letsencrypt.org/directory; do
    ACME_CA_URI="${value}"
    load_acme_ca_uri
    [[ "${ACME_CA_URI}" == https://acme-v02.api.letsencrypt.org/directory ]]
done
for value in staging test https://acme-staging.api.letsencrypt.org/directory; do
    ACME_CA_URI="${value}"
    load_acme_ca_uri
    [[ "${ACME_CA_URI}" == https://acme-staging-v02.api.letsencrypt.org/directory ]]
done
ACME_CA_URI=https://ca.example.test/directory
load_acme_ca_uri
[[ "${ACME_CA_URI}" == https://ca.example.test/directory ]]

# Exercise the actual service function without starting its renewal loop.
# shellcheck source=app/letsencrypt_service.sh
source /app/letsencrypt_service.sh --source-only
get_hosts_array_var() { echo test_hosts; }

# No eligible hosts: return before constructing an ACME request or touching state.
test_hosts=(node.local node.onion node.lan)
update_cert synthetic
[[ ${#test_hosts[@]} == 0 ]]

# Filtering must precede base-domain selection, including the wildcard guard.
test_hosts=(node.local '*.example.test' node.onion)
DEBUG=0
if output="$(update_cert synthetic 2>&1)"; then
    echo "Expected HTTP-01 wildcard rejection" >&2
    exit 1
fi
[[ "${output}" == *"wildcard certificates (*.example.test) can't be obtained with HTTP-01 challenge"* ]]

# Keep eligible SANs in order. An unsupported challenge stops before any ACME call.
test_hosts=(node.lan first.example.test node.local second.example.test)
export ACME_synthetic_CHALLENGE=unsupported
if update_cert synthetic; then
    echo "Expected unsupported challenge rejection" >&2
    exit 1
fi
[[ "${test_hosts[*]}" == "first.example.test second.example.test" ]]

# Mock only the external ACME command; exercise real account-path selection.
# Deliberately do not create an account: issuance must stop before requesting a cert.
acme.sh() { printf 'acme-arg=%s\n' "$@"; return 1; }
export ACME_synthetic_CHALLENGE=HTTP-01
export ACME_synthetic_EMAIL="<no value>"
if output="$(update_cert synthetic 2>&1)"; then
    echo "Expected missing synthetic account rejection" >&2
    exit 1
fi
[[ "${output}" == *"acme-arg=/etc/acme.sh/default"* ]]
[[ "${output}" != *"acme-arg=--accountemail"* ]]
[[ "${output}" != *"acme-arg=--issue"* ]]

export ACME_synthetic_EMAIL=merchant@example.test
if output="$(update_cert synthetic 2>&1)"; then
    echo "Expected missing synthetic account rejection" >&2
    exit 1
fi
[[ "${output}" == *"acme-arg=/etc/acme.sh/merchant@example.test"* ]]
[[ "${output}" == *"acme-arg=--accountemail"* ]]
[[ "${output}" == *"acme-arg=merchant@example.test"* ]]
[[ "${output}" != *"acme-arg=--issue"* ]]
echo "BTCPay compatibility regressions passed"
