# gimme

<p align="center">
  <img src="assets/gimme.png" width="120" alt="Gimme CDN logo" />
</p>

[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)
[![CI](https://github.com/ziggornif/gimme/actions/workflows/build.yml/badge.svg?branch=main)](https://github.com/ziggornif/gimme/actions/workflows/build.yml)
[![Go version](https://img.shields.io/github/go-mod/go-version/ziggornif/gimme)](go.mod)

**A self-hosted CDN solution written in Go.**

Upload ZIP packages and serve static assets (JS, CSS, images, …) via a simple REST API, backed by **any S3-compatible object storage** — AWS S3, Google Cloud Storage, OVH Object Storage, Scaleway Object Storage, Clever Cloud Cellar, [Garage](https://garagehq.deuxfleurs.fr/), [Minio](https://min.io/), and more.

> **💡 A caching layer in front of gimme (e.g. Nginx, Varnish, Cloudflare) is strongly recommended for production use.**

---

## Table of Contents

- [Documentation](#documentation)
- [Architecture](#architecture)
  - [Components](#components)
  - [Upload flow](#upload-flow)
  - [Serve flow](#serve-flow)
- [Quick Start](#quick-start)
  - [With a managed S3 provider](#with-a-managed-s3-provider-aws-r2-scaleway-)
  - [With Garage (self-hosted S3)](#with-garage-self-hosted-s3)
  - [From source](#from-source)
- [Configuration](#configuration)
- [API Usage](#api-usage)
- [Deployment Examples](#deployment-examples)
- [Compression](#compression)
- [Caching Strategy](#caching-strategy)
  - [Level 1 — HTTP Cache-Control headers](#level-1--http-cache-control-headers-zero-dependency)
  - [Level 2 — Internal Redis cache](#level-2--internal-redis-cache-optional)
- [Monitoring](#monitoring)

---

## Documentation

The Gimme documentation is available at <https://ziggornif.github.io/gimme/>.

## Architecture

### Components

```mermaid
graph LR
    Client["Client\n(browser / curl)"]
    Gimme["gimme\n:8080"]
    S3["Any S3-compatible storage\n(AWS S3, OVH, Cellar, Garage, …)"]
    Cache["Cache layer\n(Nginx / CDN) — optional"]
    Redis["Redis / Valkey\n(optional — tokens + cache)"]

    Client -->|"GET /gimme/pkg@1.0/file.js"| Cache
    Cache -->|cache miss| Gimme
    Gimme -.->|"version resolution (partial)"| Redis
    Gimme -->|stream object| S3
    Client -->|"POST /packages (Bearer token)"| Gimme
    Gimme -->|store objects| S3
```

### Upload flow

```mermaid
sequenceDiagram
    participant Dev as Developer
    participant API as gimme API
    participant Val as Archive Validator
    participant S3 as Object Storage

    Dev->>API: POST /packages (Bearer token, multipart ZIP)
    API->>Val: Validate ZIP (application/zip or application/octet-stream)
    Val-->>API: OK
    API->>S3: PutObject pkg@version/file (parallel goroutines)
    S3-->>API: 200 OK
    API-->>Dev: 201 Created
```

### Serve flow

```mermaid
sequenceDiagram
    participant Browser
    participant API as gimme API
    participant S3 as Object Storage

    Browser->>API: GET /gimme/awesome-lib@1.0.0/awesome-lib.min.js
    Note over API: Semver partial match: 1.0 → latest 1.0.x
    API->>S3: GetObject awesome-lib@1.0.3/awesome-lib.min.js
    S3-->>API: stream
    API-->>Browser: 200 OK (Content-Type: application/javascript)
```

---

## Quick Start

### With a managed S3 provider (AWS, R2, Scaleway, …)

Gimme works with any S3-compatible provider. Just fill in `gimme.yml` with your credentials:

```yaml
s3:
  url: s3.amazonaws.com          # or s3.fr-par.scw.cloud, s3.gra.io.cloud.ovh.net, cellar-c2.services.clever-cloud.com, …
  key: your-access-key
  secret: your-secret-key
  bucketName: gimme
  location: eu-west-1            # region as defined by your provider
  ssl: true
```

> See [with-managed-s3/](examples/deployment/docker-compose/with-managed-s3/) for a ready-to-use Docker Compose example with monitoring included.

### With Garage (self-hosted S3)

If you also want to self-host the object storage, [Garage](https://garagehq.deuxfleurs.fr/) is a lightweight S3-compatible store that runs alongside gimme. The stack provisions itself automatically — no manual setup needed.

```bash
cd examples/deployment/docker-compose/with-garage
docker compose up -d
```

Gimme will be available at <http://localhost:8080>.  
The `init-garage` service creates the bucket and writes the config automatically.

> See [with-garage/README.md](examples/deployment/docker-compose/with-garage/README.md) for configuration details.

### From source

Requires Go 1.26+ and a running S3-compatible backend.

```bash
cp gimme.example.yml gimme.yml
# Edit gimme.yml with your S3 credentials
make build && ./dist/gimme
```

> `make build` compiles a native binary for your current OS/architecture. Use `make release` to produce a Linux/amd64 binary with `upx` compression (used by Docker and CI).

---

## Configuration

Configuration is read from `gimme.yml` (local directory or `/config/gimme.yml` in Docker).  
Environment variables override file values automatically (via [Viper](https://github.com/spf13/viper)).

The config file is **optional**: when every required value is supplied through the environment, Gimme starts without one. See [Environment variables](#environment-variables) below.

```yaml
admin:
  user: gimmeadmin
  password: gimmeadmin
port: 8080
secret: your-secret-at-least-32-chars-long
s3:
  url: your.s3.endpoint
  key: your-access-key
  secret: your-secret-key
  bucketName: gimme
  location: garage          # use region name matching your backend
  ssl: false                # default is true; set false for local backends (Garage, dev)
# metrics: true             # optional — expose /metrics (Prometheus), defaults to true

# Token store: "file" (default, no external dependency), "redis", or "postgres"
# tokenStore:
#   mode: file              # "file" | "redis" | "postgres"
#   pg_url: postgres://gimme:password@localhost:5432/gimme?sslmode=disable

# Redis — required when tokenStore.mode is "redis" or cache.enabled is true
# redis_url: redis://localhost:6379

# cache:
#   enabled: false          # optional version-resolution cache
#   type: redis
#   ttl: 3600
#   file_path: /tmp/gimme-tokens.enc  # used only when tokenStore.mode is "file"

# upload:
#   max_size: 100MB              # request body size
#   max_entries: 10000           # ZIP file entries
#   max_uncompressed_size: 500MB # decompressed total size
```

| Key               | Description                              | Default  |
|-------------------|------------------------------------------|----------|
| `secret`          | Master secret (**min 32 chars**)         | required |
| `admin.user`      | Admin username (Basic Auth)              | required |
| `admin.password`  | Admin password (Basic Auth)              | required |
| `port`            | HTTP server port                         | `8080`   |
| `s3.url`          | S3 / Garage endpoint URL                 | required |
| `s3.key`          | S3 access key                            | required |
| `s3.secret`       | S3 secret key                            | required |
| `s3.bucketName`   | Bucket name                              | `gimme`  |
| `s3.location`     | S3 region / Garage zone                  | required |
| `s3.ssl`          | Enable TLS for S3 connection             | `true`   |
| `metrics`         | Enable `/metrics` OpenMetrics endpoint   | `true`   |
| `cors.allowed_origins` | List of allowed CORS origins. Defaults to all origins (`*`) if empty. | `[]` (all origins) |
| `tokenStore.mode` | Token persistence backend. `file` stores tokens in an encrypted local file (no external dependency). `redis` stores tokens in Redis (requires `redis_url`). `postgres` stores tokens in PostgreSQL (requires `tokenStore.pg_url`). | `file` |
| `tokenStore.pg_url` | PostgreSQL connection URL. Required when `tokenStore.mode` is `postgres`. | `""` |
| `cache.enabled`   | Enable internal Redis cache for version resolution | `false`  |
| `compression.enabled` | Generate Brotli and gzip variants during upload | `true` |
| `cache.type`      | Cache backend (`redis`)                  | `redis`  |
| `cache.ttl`       | Cache entry TTL in seconds               | `3600`   |
| `cache.file_path` | Path to the encrypted token file (used when `tokenStore.mode` is `file`) | `/tmp/gimme-tokens.enc` |
| `redis_url`       | Redis/Valkey connection URL. Required when `tokenStore.mode` is `redis` or `cache.enabled` is `true`. | `""` |
| `auth.mode`       | Admin auth mode (`basic` or `oidc`)      | `basic`  |
| `auth.oidc.issuer`       | OIDC issuer URL                 | required if `oidc` |
| `auth.oidc.client_id`    | OIDC client ID                  | required if `oidc` |
| `auth.oidc.client_secret`| OIDC client secret              | optional |
| `auth.oidc.redirect_url` | OIDC redirect URI               | required if `oidc` |
| `auth.oidc.secure_cookies` | Use `Secure` flag on session cookies (disable only for local HTTP dev) | `true` |
| `upload.max_size` | Maximum upload request body size; accepts bytes or a size such as `100MB` (base 1024) | `100MB` |
| `upload.max_entries` | Maximum number of file entries in a ZIP archive | `10000` |
| `upload.max_uncompressed_size` | Maximum cumulative declared decompressed size; accepts bytes or a size such as `500MB` (base 1024) | `500MB` |

**The `secret`.** It signs no API token — those are opaque and stored as hashes. It is the master key two things are derived from: the AES key encrypting the `file` token store, and the signing key for OIDC session cookies. Changing it invalidates both.

**Reverse proxies.** nginx limits request bodies to 1 MB by default. If gimme is behind nginx, set `client_max_body_size` high enough for `upload.max_size`; otherwise nginx returns 413 before the request reaches gimme.

> **Token store mode.** By default (`tokenStore.mode: file`), tokens are persisted to an encrypted local file — no external dependency needed. Set `tokenStore.mode: redis` and provide `redis_url` to share tokens across multiple instances. Set `tokenStore.mode: postgres` and provide `tokenStore.pg_url` for deployments that already have a PostgreSQL database.

### Environment variables

Every key above has a `GIMME_*` equivalent. An environment variable always wins over the same key in the file, and a deployment that sets all the required ones needs no `gimme.yml` at all:

```bash
docker run -p 8080:8080 \
  -e GIMME_SECRET=your-secret-at-least-32-chars-long \
  -e GIMME_ADMIN_USER=gimmeadmin \
  -e GIMME_ADMIN_PASSWORD=gimmeadmin \
  -e GIMME_S3_URL=your.s3.endpoint \
  -e GIMME_S3_KEY=your-access-key \
  -e GIMME_S3_SECRET=your-secret-key \
  -e GIMME_S3_LOCATION=garage \
  ziggornif/gimme
```

A missing file is fine; a file that exists but cannot be parsed is still a startup error. Missing values are reported per field, whatever they were meant to come from.

| Key | Variable |
|-----|----------|
| `secret` | `GIMME_SECRET` |
| `admin.user` | `GIMME_ADMIN_USER` |
| `admin.password` | `GIMME_ADMIN_PASSWORD` |
| `port` | `GIMME_APP_PORT` |
| `s3.url` | `GIMME_S3_URL` |
| `s3.key` | `GIMME_S3_KEY` |
| `s3.secret` | `GIMME_S3_SECRET` |
| `s3.bucketName` | `GIMME_S3_BUCKETNAME` |
| `s3.location` | `GIMME_S3_LOCATION` |
| `s3.ssl` | `GIMME_S3_SSL` |
| `cors.allowed_origins` | `GIMME_CORS_ALLOWED_ORIGINS` |
| `metrics` | `GIMME_METRICS` |
| `redis_url` | `GIMME_REDIS_URL` |
| `token_file` | `GIMME_TOKEN_FILE` |
| `cache.enabled` | `GIMME_CACHE_ENABLED` |
| `compression.enabled` | `GIMME_COMPRESSION_ENABLED` |
| `cache.type` | `GIMME_CACHE_TYPE` |
| `cache.ttl` | `GIMME_CACHE_TTL` |
| `auth.mode` | `GIMME_AUTH_MODE` |
| `auth.oidc.issuer` | `GIMME_AUTH_OIDC_ISSUER` |
| `auth.oidc.client_id` | `GIMME_AUTH_OIDC_CLIENT_ID` |
| `auth.oidc.client_secret` | `GIMME_AUTH_OIDC_CLIENT_SECRET` |
| `auth.oidc.redirect_url` | `GIMME_AUTH_OIDC_REDIRECT_URL` |
| `auth.oidc.secure_cookies` | `GIMME_AUTH_OIDC_SECURE_COOKIES` |
| `tokenStore.mode` | `GIMME_TOKENSTORE_MODE` |
| `tokenStore.pg_url` | `GIMME_TOKENSTORE_PG_URL` |
| `upload.max_size` | `GIMME_UPLOAD_MAX_SIZE` |
| `upload.max_entries` | `GIMME_UPLOAD_MAX_ENTRIES` |
| `upload.max_uncompressed_size` | `GIMME_UPLOAD_MAX_UNCOMPRESSED_SIZE` |

> **The port variable is `GIMME_APP_PORT`, not `GIMME_PORT`.** For every Service in a namespace, Kubernetes injects a `<SVCNAME>_PORT` variable into every pod, holding a URL such as `tcp://10.96.0.1:8080`. The Helm chart names its Service after the release, so `helm install gimme` produces exactly `GIMME_PORT`. Gimme therefore binds each variable explicitly instead of mapping the whole `GIMME_` prefix — otherwise the cluster would overwrite the configured port with a URL and the instance would fail to bind.

`cors.allowed_origins` is a list: separate the origins with commas. Spaces around a comma are ignored.

```bash
GIMME_CORS_ALLOWED_ORIGINS="https://app.example.com,https://admin.example.com"
```

### OIDC authentication (optional)

By default, Gimme uses HTTP Basic Auth to protect `/admin` and the token management API.
You can switch to an external OIDC provider (Keycloak, Dex, Auth0, …) with:

```yaml
auth:
  mode: oidc
  oidc:
    issuer: https://keycloak.example.com/realms/gimme
    client_id: gimme
    client_secret: ""        # leave empty if your client is public
    redirect_url: https://gimme.example.com/auth/callback
```

**How it works:**

- Unauthenticated requests to `/admin`, `POST /tokens`, `DELETE /tokens/:id` are redirected to `GET /auth/login`.
- `GET /auth/login` starts the OAuth2 authorization code flow (CSRF-protected with a state cookie).
- `GET /auth/callback` validates the OIDC ID token, then issues a signed session cookie (HS256 JWT, 8 h TTL).

**Keycloak quick setup:**

1. Create a realm named `gimme`
2. Create a client named `gimme`:
   - Client authentication: **On**
   - Valid redirect URIs: `https://gimme.example.com/auth/callback`
3. Copy the client secret → set it as `auth.oidc.client_secret`
4. Create users in the realm — they will be able to log in to `/admin`

> The Docker Compose `with-garage` example includes a commented-out Keycloak service.
> See `examples/deployment/docker-compose/with-garage/README.md` for step-by-step instructions.

---

## API Usage

### 1. Create an access token

> **Breaking change:** API tokens are now cryptographically random opaque strings (`gim_<hex>`, 68 chars), stored as SHA-256 hashes in the token store (encrypted file or Redis). **JWT tokens issued by previous versions are invalid and must be regenerated via `/admin` or `POST /tokens`.**
>
> The raw token is returned **once** — store it securely. Only its hash is persisted.

In `basic` mode, use your `admin.user` / `admin.password` as HTTP Basic Auth credentials:

```bash
curl -s -X POST http://localhost:8080/tokens \
  -u gimmeadmin:gimmeadmin \
  -H 'Content-Type: application/json' \
  -d '{"name": "my-token", "expirationDate": "2027-12-31"}'
```

In `oidc` mode, authenticate via the admin UI at `/admin` and use the token management interface.

 Response: `201 Created`

```json
{
  "id": "550e8400-e29b-41d4-a716-446655440000",
  "name": "my-token",
  "token": "gim_4a7b9c2d1e3f...",
  "createdAt": "2026-02-28T10:00:00Z",
  "expiresAt": "2027-12-31T00:00:00Z"
}
```

> The raw token (`gim_<hex>`, 68 chars) is returned **once** — store it securely. Only its SHA-256 hash is persisted.
>
> If `expirationDate` is omitted, the token expires in **90 days**.

### 2. Upload a package

A package is a ZIP archive. The `name` and `version` fields identify it in the CDN.
Names may contain only letters, digits, `.`, `_`, and `-`. Versions must be full semver versions such as `1.0.0`; prerelease and build metadata are accepted.

```bash
curl -s -X POST http://localhost:8080/packages \
  -H 'Authorization: Bearer <token>' \
  -F 'file=@awesome-lib.zip' \
  -F 'name=awesome-lib' \
  -F 'version=1.0.0'
```

Response: `201 Created`

Uploads are limited by request size, ZIP file-entry count, and cumulative declared decompressed size. Exceeding any configured limit returns `413 Payload Too Large` with an error naming the limit that was exceeded.

A failed upload is rolled back: the package either lands entirely or leaves nothing behind, so the same `name@version` can be retried immediately. If the rollback itself fails, the `500 Internal Server Error` says so and directs you to remove the partial package with `DELETE /packages/<pkg>@<version>` before retrying. A server killed outright (`kill -9`, OOM) has no chance to roll anything back and leaves a partial package that answers `409 Conflict` on retry; remove it with the same `DELETE /packages/<pkg>@<version>` request.

#### Publishing from CI

The upload Action downloads `gimme-cli`, archives the contents of the chosen directory, and publishes them. For example, `dist/app.js` becomes the archive entry `app.js` rather than `dist/app.js`:

```yaml
- uses: ziggornif/gimme/upload-action@v3
  with:
    url: https://cdn.example.com
    token: ${{ secrets.GIMME_TOKEN }}
    path: dist
    name: awesome-lib
    version: ${{ github.ref_name }} # optional
    cli-version: latest            # optional
```

For direct use, install `gimme-cli` from the platform assets attached to a GitHub Release, then keep the token out of the process list:

```bash
export GIMME_URL=https://cdn.example.com
export GIMME_TOKEN=...
gimme-cli push ./dist --name awesome-lib --version 1.2.0
```

When `--version` is omitted, the CLI uses the first value available from the current directory's `package.json`, a GitHub Actions tag, or the exact Git tag at `HEAD`. One leading `v` is removed. `gimme-cli` is attached to releases from v3.0.0 on.

Action inputs are `url`, `token`, `path`, and `name` (required), plus `version` (automatic when empty), `cli-version` (defaults to `latest`), and `download-base-url` (testing only; defaults to this repository's Releases URL). The Action runs on Linux and macOS runners; on Windows, use `gimme-cli` directly.

#### Archive layout

The paths inside the archive become the URLs, with one exception: when the archive wraps everything in a **single top-level folder**, that folder is stripped.

```text
awesome-lib/app.js          ->  /gimme/awesome-lib@1.0.0/app.js
awesome-lib/img/logo.svg    ->  /gimme/awesome-lib@1.0.0/img/logo.svg
```

Any file sitting at the archive root means there is no wrapper, and every path is kept as it is:

```text
app.js                      ->  /gimme/awesome-lib@1.0.0/app.js
img/logo.svg                ->  /gimme/awesome-lib@1.0.0/img/logo.svg
README.md                   ->  /gimme/awesome-lib@1.0.0/README.md
```

The same holds when the archive has several top-level folders — nothing is stripped.

macOS metadata is dropped and never published, and it does not count when looking for the wrapper folder — so an archive zipped from the Finder behaves like any other. Two patterns are removed: everything under a top-level `__MACOSX/`, and any `.DS_Store` at any depth. Everything else in the archive is uploaded as it is, unless a `.gimmeignore` says otherwise.

#### Excluding files with `.gimmeignore`

Put a `.gimmeignore` in the archive to keep files out of the package. It uses `.gitignore` syntax, and it is looked up in two places: the archive root, or — when the archive wraps everything in a single top-level folder — inside that folder. So both ways of building the archive work:

```bash
cd dist && zip -r ../pkg.zip .   # .gimmeignore sits at the archive root
zip -r pkg.zip dist              # .gimmeignore sits at dist/.gimmeignore
```

Patterns are written against the contents of your package, not against the archive, so the same file works either way:

```gitignore
*.map
node_modules/
/internal-notes.md
!keep/important.js
```

The `.gimmeignore` itself is not published. A `.gimmeignore` anywhere else in the tree is treated as an ordinary file — uploaded, with no effect.

An excluded file does not count when looking for the wrapper folder, which is how you publish a `dist/` folder alongside files you do not want served:

```text
dist/app.js, dist/css/style.css, README.md   with a .gimmeignore holding "README.md"
  ->  /gimme/awesome-lib@1.0.0/app.js
      /gimme/awesome-lib@1.0.0/css/style.css
```

A `.gitignore` is **not** honoured, deliberately: it usually lists `dist/`, so applying it would drop the very files you meant to publish. It is uploaded like any other file.

An archive whose entries are all excluded is rejected, like an empty one. Exclusions do not relax the upload limits — those apply to the archive as sent.

An archive is **rejected whole**, and nothing is uploaded, when an entry escapes the package namespace (`../`, absolute paths, empty names) or when two entries land on the same URL.

Entry names are normalised to Unicode NFC. Accented filenames are stored by macOS in a decomposed form (`e` followed by a combining accent) but requested by browsers in the composed one, so without normalisation a file like `café.js` would be stored under a key no URL could reach. Two entries differing only by that encoding are reported as the collision they are, rather than silently becoming two objects.

### 3. Serve a file

Once uploaded, files are served at:

```http
GET /gimme/<package>@<version>/<file>
HEAD /gimme/<package>@<version>/<file>
```

```bash
curl http://localhost:8080/gimme/awesome-lib@1.0.0/awesome-lib.min.js
```

**Semver aliases are supported** — `awesome-lib@1.0` serves the file from the highest stable `1.0.x` available, while `awesome-lib@latest` serves it from the highest stable version. If the resolved version does not contain the file, the request returns 404; aliases never fall back to a lower version.

> **CORS:** CORS is configurable via `cors.allowed_origins` in `gimme.yml`. If left empty (the default), all origins are allowed (`*`) — suitable for a public CDN. Set it to a list of trusted origins to restrict cross-origin access.

Use it directly in HTML:

```html
<link rel="stylesheet" href="http://localhost:8080/gimme/awesome-lib@1.0.0/awesome-lib.min.css">
<script src="http://localhost:8080/gimme/awesome-lib@1.0.0/awesome-lib.min.js" type="module"></script>
```

Every newly uploaded file carries a SHA-384 Subresource Integrity token in the `Gimme-Integrity` response header. The package listing provides an SRI copy button for JavaScript and CSS files, or you can retrieve the token without downloading the body with `curl -I`.

Objects uploaded by older gimme versions remain available but do not include this header. The generated snippets use `crossorigin="anonymous"`, which requires `Access-Control-Allow-Origin` on the response. Gimme defaults to `*`, so SRI works out of the box. An operator who sets `cors.allowed_origins` to a fixed list silently breaks SRI for cross-origin consumers whose origins are not included.

### 4. Browse package contents

```http
GET /gimme/<package>@<version>
```

Returns an HTML page listing the files in the package, 50 at a time. `?limit=` raises the page size up to 500, and the `Next` link carries a `?after=` cursor. Sending `Accept: application/json` returns the same listing as JSON, with the pagination cursor in a `Link` header.

`?limit=N` defaults to 50 and is clamped to `[1, 500]`; an absent or non-numeric value falls back to 50. `?after=<raw object key>` is the keyset cursor: the full S3 object key of the last item on the previous page, such as `my-lib@1.0.0/dist/app.js`.

The `Link` response header carries `rel="first"` and, when another page exists, `rel="next"`. The omission of `rel="prev"` and `rel="last"` is deliberate: neither is derivable from a keyset cursor, so the browser's Back button is Previous.

```json
{
  "package": "my-lib",
  "version": "1.0.0",
  "files": [
    {"name": "my-lib@1.0.0/app.js", "size": 1234}
  ],
  "pagination": {"limit": 50, "next": "my-lib@1.0.0/app.js", "has_more": true, "total": null}
}
```

In the JSON response, `name` is the full object key. `total` is `null` unless the whole listing fits in a single page, in which case it is the count. S3 exposes no object count for a prefix, and adding a counting pass would re-drain the listing that pagination exists to avoid.

Without `@<version>`, the same route lists the package's versions in semver descending order, newest first. A browser's `Accept`, and a bare `*/*`, return HTML; an unknown package answers `404`.

```bash
curl http://localhost:8080/gimme/awesome-lib@1.0.0
```

### 5. Delete a package

```bash
curl -s -X DELETE http://localhost:8080/packages/awesome-lib@1.0.0 \
  -H 'Authorization: Bearer <token>'
```

Only that exact version is deleted. Versions must be full semver; a partial or invalid version returns `400 Bad Request`.

Response: `204 No Content`

### API routes summary

| Method   | Route                        | Auth         | Description                          |
|----------|------------------------------|--------------|--------------------------------------|
| `GET`    | `/`                          | —            | HTML homepage                        |
| `GET`    | `/admin`                     | Admin auth   | Admin UI (token management)          |
| `POST`   | `/tokens`                    | Admin auth   | Create an opaque access token        |
| `DELETE` | `/tokens/:id`                | Admin auth   | Revoke an access token               |
| `POST`   | `/packages`                  | Bearer token | Upload a ZIP package                 |
| `DELETE` | `/packages/:package`         | Bearer token | Delete a package (`name@version`)    |
| `GET`    | `/gimme/:package`            | —            | List a package's versions (`name`), or its files paginated (`name@version`) — HTML or JSON |
| `GET`    | `/gimme/:package/*file`      | —            | Serve a file from a package          |
| `HEAD`   | `/gimme/:package/*file`      | —            | Read file headers without its body   |
| `GET`    | `/metrics`                   | —            | Prometheus / OpenMetrics endpoint    |
| `GET`    | `/docs`                      | —            | Interactive API documentation        |
| `GET`    | `/healthz`                   | —            | Liveness probe                       |
| `GET`    | `/readyz`                    | —            | Readiness probe (checks S3 bucket)   |

---

## Deployment Examples

The [`examples/deployment`](examples/deployment) directory contains ready-to-use configurations:

| Stack                       | Path                                                         | Description                                              |
|-----------------------------|--------------------------------------------------------------|----------------------------------------------------------|
| Docker Compose + managed S3 | [`with-managed-s3/`](examples/deployment/docker-compose/with-managed-s3/) | gimme + any cloud S3 provider (AWS, OVH, Scaleway, Cellar, …) + monitoring |
| Docker Compose + Garage     | [`with-garage/`](examples/deployment/docker-compose/with-garage/) | Self-provisioning stack with self-hosted Garage + monitoring |
| Kubernetes                  | [`kubernetes/`](examples/deployment/kubernetes/)             | Namespace, Deployment, Service, Ingress                  |
| systemd                     | [`systemd/`](examples/deployment/systemd/)                   | Linux systemd unit file                                  |

### Docker — single container

```bash
docker run -p 8080:8080 \
  -v "$(pwd)/gimme.yml:/config/gimme.yml" \
  ziggornif/gimme:latest
```

> The Docker image reads its config from `/config/gimme.yml`. Mount your local `gimme.yml` to that path as shown above.

---

## Compression

With `compression.enabled: true`, gimme generates sibling `.br` and `.gz` objects while uploading compressible files between 1 KiB and 8 MiB. A variant is kept only when it is at most 80% of the identity size. Existing archive entries such as `app.js.gz` are preserved and take precedence over generated variants.

File responses negotiate Brotli and gzip through `Accept-Encoding`. A precompressed response includes `Content-Encoding: br` or `Content-Encoding: gzip` alongside `Vary: Accept-Encoding`. When a requested variant is unavailable, gimme serves the identity object. Packages uploaded before compression support was enabled must be re-uploaded to gain precompressed variants.

If a client refuses the identity encoding — for example with `Accept-Encoding: br;q=1, identity;q=0` — and no stored variant matches an encoding it accepts, gimme answers `406 Not Acceptable` with `no acceptable content coding available for this file`. This is the correct HTTP response, not an error condition to work around.

## Caching Strategy

Gimme implements two independent, composable caching levels:

```text
Browser → [Level 1: external proxy / CDN] → [gimme + Level 2: internal Redis cache] → [S3]
```

### Level 1 — HTTP Cache-Control headers (zero dependency)

Gimme automatically emits `Cache-Control` headers on every file response, allowing any HTTP cache (browser, CDN, reverse proxy) to cache assets without any extra configuration.

| Version type | Example | `Cache-Control` header |
|---|---|---|
| Pinned (3-part semver) | `pkg@1.0.0` | `public, max-age=31536000, immutable` |
| Partial | `pkg@1.0` or `pkg@1` | `public, max-age=300` |
| Latest stable | `pkg@latest` | `public, max-age=300` |
| Not found (404) | any | `no-store` |

**Pinned versions** (`pkg@1.0.0`) are immutable by design — the same URL always resolves to exactly the same files. Browsers and proxies can cache them for up to 1 year with no revalidation.

**Mutable aliases** (`pkg@1.0` and `pkg@latest`) resolve to the highest matching stable version at request time, so they are only cached for 5 minutes and are never marked `immutable`.

**404 responses** are never cached, to avoid propagating transient misses.

**Every file response also carries `ETag` and `Last-Modified`.** A cache that revalidates with `If-None-Match` — or with `If-Modified-Since`, which is consulted only when `If-None-Match` is absent — gets a `304 Not Modified` with no body when the file has not changed. That is what makes the 5-minute revalidation of a partial version cost a set of headers instead of the whole file.

#### Using a reverse proxy or CDN

Any HTTP cache that honours `Cache-Control` headers will work in front of gimme — Nginx, Varnish, Caddy (with the [`cache-handler`](https://github.com/caddyserver/cache-handler) plugin), Cloudflare, Fastly, etc.

Configure your proxy to cache `/gimme/*` responses and pass the `Cache-Control` header through. The headers emitted by gimme are enough to drive the caching policy:

- Pinned versions (`pkg@1.0.0`) — `immutable`, safe to cache for 1 year.
- Partial versions (`pkg@1.0`) — `max-age=300`, revalidated every 5 minutes; an unchanged file answers `304` with no body.
- 404 / errors — `no-store`, never cached.

### Level 2 — Internal Redis cache (optional)

Gimme includes an optional internal cache backed by **Redis / Valkey**. When enabled, it caches the result of partial version resolution (`pkg@1.0` → `pkg@1.0.3`) so that listings of the package's versions (one entry per version, not per file) are avoided on repeated requests.

> The file body is always streamed directly from S3 — only the resolved S3 object path is cached.

#### How it works

1. A request arrives for `GET /gimme/pkg@1.0/file.js` (partial version).
2. Gimme looks up the key `pkg@1.0/file.js` in Redis.
3. **Cache hit** → the resolved path (e.g. `pkg@1.0.3/file.js`) is returned immediately; the package's versions are not listed in S3.
4. **Cache miss** → gimme resolves the latest version via S3, stores the result in Redis with the configured TTL, then streams the file.
5. When a package is deleted (`DELETE /packages/pkg@1.0.3`), cache entries whose key starts with `pkg@1.0.3` are invalidated. Partial-version entries (e.g. `pkg@1.0/file.js`) are not touched — they will naturally expire via the TTL and resolve to the next available version on the following request.

Pinned versions (`pkg@1.0.0`) are **not** stored in Redis — their path is deterministic and requires no resolution.

#### Redis cache configuration

```yaml
redis_url: redis://localhost:6379
cache:
  enabled: true
  type: redis          # only "redis" is supported; "memory" is reserved for future use
  ttl: 3600            # TTL in seconds (default: 3600)
```

| Key               | Description                              | Default                      |
|-------------------|------------------------------------------|------------------------------|
| `cache.enabled`   | Enable the internal cache                | `false`                      |
| `cache.type`      | Cache backend (`redis`)                  | `redis`                      |
| `cache.ttl`       | Entry TTL in seconds                     | `3600`                       |
| `redis_url`       | Redis/Valkey connection URL              | `redis://localhost:6379`     |

#### Docker Compose example

A ready-to-use stack with Garage + Valkey is available in [`examples/deployment/docker-compose/with-garage/`](examples/deployment/docker-compose/with-garage/). Add the following to your `gimme.yml` to enable the cache:

```yaml
redis_url: redis://valkey:6379
cache:
  enabled: true
  type: redis
  ttl: 3600
```

---

## Monitoring

Each gimme instance exposes a `/metrics` endpoint in [OpenMetrics](https://openmetrics.io/) format, compatible with Prometheus.

In addition to the standard Go runtime and process metrics (goroutines, memory, GC, CPU), gimme exposes the following **application-level metrics**:

### HTTP traffic

| Metric | Type | Labels | Description |
|--------|------|--------|-------------|
| `gimme_http_requests_total` | Counter | `route`, `method`, `status_code` | Total HTTP requests handled, partitioned by Gin route pattern (e.g. `/gimme/:package/*file`), HTTP method and response status code |

### S3 / object storage latency

| Metric | Type | Labels | Description |
|--------|------|--------|-------------|
| `gimme_s3_operation_duration_seconds` | Histogram | `operation` | Duration of S3 operations in seconds. `operation` values: `AddObject`, `AddBytes`, `GetObject`, `ListObjects`, `ObjectExists`, `RemoveObjects`, `Ping` |

### Internal cache (optional — requires `cache.enabled: true`)

| Metric | Type | Labels | Description |
|--------|------|--------|-------------|
| `gimme_cache_hits_total` | Counter | — | Cache hits on partial-version resolution (e.g. `pkg@1.0` → resolved path served from cache) |
| `gimme_cache_misses_total` | Counter | — | Cache misses on partial-version resolution |

### Package lifecycle

| Metric | Type | Labels | Description |
|--------|------|--------|-------------|
| `gimme_packages_uploaded_total` | Counter | — | Total packages successfully uploaded via `POST /packages` |
| `gimme_packages_deleted_total` | Counter | — | Total packages successfully deleted via `DELETE /packages/:package` |

---

A pre-configured Prometheus + Grafana stack is bundled in both Docker Compose examples (`with-garage/` and `with-managed-s3/`). Each stack includes its own `monitoring/` directory with the Prometheus config and Grafana dashboard.

Once a stack is running:

- Prometheus: <http://localhost:9090>
- Grafana: <http://localhost:3000> (anonymous access enabled)
