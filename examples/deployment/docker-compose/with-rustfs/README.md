# Gimme with RustFS

This example runs Gimme with [RustFS](https://rustfs.com/) as its S3 backend, Valkey for caching, and Prometheus and Grafana for monitoring.

## Quick start

With Docker and Docker Compose installed, run the following command from this directory.

```bash
docker compose up -d
```

Compose waits for RustFS to become healthy. The one-shot `init-rustfs` service then creates the bucket if needed and writes `gimme.yml` to the shared `gimme-config` volume. Gimme starts at <http://localhost:8080> after initialization succeeds and Valkey is healthy.

RustFS uses a named volume for persistent data and exposes its S3 API at <http://127.0.0.1:9000>. Prometheus runs at <http://localhost:9090> and Grafana at <http://localhost:3000>.

## Configuration

Set these variables in the shell or in a Compose `.env` file.

| Variable | Development default | Description |
|---|---|---|
| `RUSTFS_ACCESS_KEY` | `gimme-dev-key` | S3 access key |
| `RUSTFS_SECRET_KEY` | `gimme-rustfs-secret-change-in-production` | S3 secret key |
| `GIMME_ADMIN_USER` | `gimmeadmin` | Gimme admin username |
| `GIMME_ADMIN_PASSWORD` | `gimmeadmin` | Gimme admin password |
| `GIMME_SECRET` | `change_me_use_a_real_secret_32chars` | Gimme encryption and session signing secret |

The `init-rustfs` service defaults to the `gimme` bucket in `us-east-1`. Its environment also accepts `BUCKET_NAME`, `CACHE_ENABLED` (default `true`), `CACHE_REDIS_URL` (default `redis://redis:6379`), and `CACHE_TTL` (default `3600` seconds).

**For production**, change the RustFS and Gimme credentials, set a randomly generated `GIMME_SECRET` of at least 32 characters, and secure access to Grafana. See the [RustFS deployment documentation](https://docs.rustfs.com/) for production configuration.

## OIDC authentication (optional)

This stack includes a commented-out Keycloak service you can enable to protect `/admin` and the token management API with OpenID Connect.

### 1. Uncomment Keycloak in `docker-compose.yml`

Uncomment the `keycloak-db`, `keycloak` services and the `keycloak-db` volume, then also uncomment the `keycloak` dependency under `gimme.depends_on`.

### 2. Set the OIDC environment variables on `init-rustfs`

```yaml
# in docker-compose.yml, under init-rustfs > environment:
AUTH_MODE: oidc
AUTH_OIDC_ISSUER: http://keycloak:8180/realms/gimme
AUTH_OIDC_CLIENT_ID: gimme
AUTH_OIDC_CLIENT_SECRET: change_me_oidc_secret
AUTH_OIDC_REDIRECT_URL: http://localhost:8080/auth/callback
```

### 3. Start the stack

Add `127.0.0.1 keycloak` to your hosts file so the browser and the containers use the same issuer hostname.

```bash
docker compose up -d
```

### 4. Configure Keycloak

Once the stack is up, open <http://keycloak:8180> and log in with `admin` / `admin_password_change_me`.

1. **Create a realm** named `gimme`
2. **Create a client** named `gimme`:
   - Client authentication: **On**
   - Valid redirect URIs: `http://localhost:8080/auth/callback`
   - Copy the **client secret** from the *Credentials* tab → set it as `AUTH_OIDC_CLIENT_SECRET` and restart the stack
3. **Create a user** in the `gimme` realm → set a password → log in at <http://localhost:8080/auth/login>

> **Note:** The `AUTH_OIDC_ISSUER` must be reachable by the Gimme container at runtime. Inside Docker Compose, use the container hostname (`keycloak:8180`). The browser-facing `redirect_url` uses `localhost:8080`.
