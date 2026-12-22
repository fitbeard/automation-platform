#!/bin/sh
# Idempotently register a Temporal namespace with optional mTLS.
set -e

ADDR="${TEMPORAL_HOST}:${TEMPORAL_PORT:-7233}"
NS="${TEMPORAL_NAMESPACE:-default}"
RETENTION="${TEMPORAL_RETENTION:-72h}"
MAX_RETRIES="${MAX_RETRIES:-30}"
RETRY_INTERVAL="${RETRY_INTERVAL:-2}"

TLS_ARGS=""
if [ -n "${TLS_CERT_PATH:-}" ] && [ -n "${TLS_KEY_PATH:-}" ] && [ -n "${TLS_CA_PATH:-}" ]; then
    TLS_ARGS="--tls-cert-path $TLS_CERT_PATH --tls-key-path $TLS_KEY_PATH --tls-ca-path $TLS_CA_PATH"
fi

for i in $(seq 1 "$MAX_RETRIES"); do
    if temporal operator namespace describe --namespace "$NS" --address "$ADDR" $TLS_ARGS > /dev/null 2>&1; then
        echo "Namespace $NS already exists"
        exit 0
    fi

    if temporal operator namespace create --namespace "$NS" --retention "$RETENTION" --address "$ADDR" $TLS_ARGS 2>/dev/null; then
        echo "Namespace $NS created"
        exit 0
    fi

    echo "Waiting for Temporal at $ADDR (attempt $i/$MAX_RETRIES)..."
    sleep "$RETRY_INTERVAL"
done

echo "Failed to register namespace after $MAX_RETRIES attempts" >&2
exit 1
