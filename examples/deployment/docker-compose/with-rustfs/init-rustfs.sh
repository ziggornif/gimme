#!/bin/sh
# Provision the S3 bucket and write gimme.yml after RustFS is healthy.
set -e

apk add --no-cache curl jq > /dev/null

GIMME_CONFIG_PATH="${GIMME_CONFIG_PATH:-/gimme-config/gimme.yml}"
BUCKET_NAME="${BUCKET_NAME:-gimme}"
S3_ENDPOINT=rustfs:9000
S3_REGION=us-east-1

curl_s3() {
  curl -fsS --max-time 15 --aws-sigv4 "aws:amz:${S3_REGION}:s3" \
    --user "${RUSTFS_ACCESS_KEY}:${RUSTFS_SECRET_KEY}" "$@"
}

bucket_url="http://${S3_ENDPOINT}/${BUCKET_NAME}"
if ! curl_s3 --head "$bucket_url" > /dev/null 2>&1; then
  echo "Creating bucket ${BUCKET_NAME}..."
  curl_s3 --request PUT "$bucket_url" > /dev/null
fi

yaml_string() {
  jq -n --arg value "$1" '$value'
}

CACHE_ENABLED="${CACHE_ENABLED:-true}"
CACHE_REDIS_URL="${CACHE_REDIS_URL:-redis://redis:6379}"
CACHE_TTL="${CACHE_TTL:-3600}"
AUTH_MODE="${AUTH_MODE:-basic}"
TOKEN_STORE_MODE="${TOKEN_STORE_MODE:-file}"

echo "Writing ${GIMME_CONFIG_PATH}..."
mkdir -p "$(dirname "$GIMME_CONFIG_PATH")"
cat > "$GIMME_CONFIG_PATH" <<EOF
admin:
  user: $(yaml_string "${GIMME_ADMIN_USER:-gimmeadmin}")
  password: $(yaml_string "${GIMME_ADMIN_PASSWORD:-gimmeadmin}")
port: ${GIMME_PORT:-8080}
secret: $(yaml_string "${GIMME_SECRET:-change_me_use_a_real_secret_32chars}")
s3:
  url: ${S3_ENDPOINT}
  key: $(yaml_string "${RUSTFS_ACCESS_KEY}")
  secret: $(yaml_string "${RUSTFS_SECRET_KEY}")
  bucketName: $(yaml_string "${BUCKET_NAME}")
  location: ${S3_REGION}
  ssl: false
metrics: true
cache:
  enabled: ${CACHE_ENABLED}
  type: redis
  ttl: ${CACHE_TTL}
redis_url: $(yaml_string "${CACHE_REDIS_URL}")
tokenStore:
  mode: ${TOKEN_STORE_MODE}
EOF

if [ "${TOKEN_STORE_MODE}" = "postgres" ]; then
  printf '  pg_url: %s\n' "$(yaml_string "${GIMME_TOKENSTORE_PG_URL:?set the PostgreSQL DSN}")" >> "$GIMME_CONFIG_PATH"
fi

# Append OIDC block only when AUTH_MODE=oidc
if [ "${AUTH_MODE}" = "oidc" ]; then
  if [ -z "${AUTH_OIDC_ISSUER}" ] || [ -z "${AUTH_OIDC_CLIENT_ID}" ] || [ -z "${AUTH_OIDC_REDIRECT_URL}" ]; then
    echo "ERROR: AUTH_MODE=oidc requires AUTH_OIDC_ISSUER, AUTH_OIDC_CLIENT_ID and AUTH_OIDC_REDIRECT_URL."
    exit 1
  fi
  cat >> "$GIMME_CONFIG_PATH" <<EOF
auth:
  mode: oidc
  oidc:
    issuer: $(yaml_string "${AUTH_OIDC_ISSUER}")
    client_id: $(yaml_string "${AUTH_OIDC_CLIENT_ID}")
    client_secret: $(yaml_string "${AUTH_OIDC_CLIENT_SECRET:-}")
    redirect_url: $(yaml_string "${AUTH_OIDC_REDIRECT_URL}")
EOF
fi
