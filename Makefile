.PHONY: audit
audit:
	gosec ./...

.PHONY: lint
lint:
	golangci-lint run ./...

.PHONY: fmt
fmt:
	go fmt ./...

.PHONY: build build-cli
build: build-cli
	go build -ldflags "-w -s" -o dist/gimme ./cmd/server/main.go

build-cli:
	go build -ldflags "-w -s" -o dist/gimme-cli ./cmd/gimme-cli

.PHONY: upload-action-sim
upload-action-sim:
	scripts/upload-action-sim.sh

# GOOS/GOARCH can be overridden on the command line or via environment variables.
# When invoked from the Dockerfile, they are set via ARG/ENV so the build
# automatically targets the correct platform (e.g. linux/arm64 for multi-arch).
GOOS  ?= linux
GOARCH ?= amd64

.PHONY: release
release:
	rm -rf dist
	mkdir dist
	env GOOS=$(GOOS) GOARCH=$(GOARCH) go build -ldflags "-w -s" -o dist/gimme ./cmd/server/main.go
	cp -R docs templates assets ./dist

.PHONY: test
test: s3-start
	@TEST_S3_URL=$(S3_TEST_ENDPOINT) TEST_S3_KEY="$(RUSTFS_ACCESS_KEY)" TEST_S3_SECRET="$(RUSTFS_SECRET_KEY)" \
	 TEST_S3_BUCKET=gimme TEST_S3_LOCATION=us-east-1 \
	 go test ./... -coverprofile=coverage.out; \
	 TEST_EXIT=$$?; \
	 grep -v "github.com/ziggornif/gimme/test/" coverage.out > coverage.tmp && mv coverage.tmp coverage.out; \
	 $(MAKE) s3-stop; \
	 exit $$TEST_EXIT

.PHONY: coverage
coverage:
	go tool cover -func coverage.out

.PHONY: html_coverage
html_coverage:
	go tool cover -html=coverage.out

.PHONY: test_coverage
test_coverage: test coverage

.PHONY: test_coverage_html
test_coverage_html: test html_coverage

.PHONY: watch
watch:
	air -c .air.toml

RUSTFS_VERSION ?= 1.0.7
RUSTFS_CONTAINER ?= gimme-rustfs-test
RUSTFS_ACCESS_KEY ?= gimme-test-key
RUSTFS_SECRET_KEY ?= gimme-test-secret-for-integration-only
S3_TEST_PORT ?= 9000
S3_TEST_ENDPOINT = 127.0.0.1:$(S3_TEST_PORT)

# Keep Docker as the default when its daemon is available.
S3_MODE ?= auto

.PHONY: s3-start s3-stop
s3-start s3-stop:
	@S3_MODE="$(S3_MODE)" S3_TEST_PORT="$(S3_TEST_PORT)" \
		RUSTFS_VERSION="$(RUSTFS_VERSION)" RUSTFS_CONTAINER="$(RUSTFS_CONTAINER)" \
		RUSTFS_ACCESS_KEY="$(RUSTFS_ACCESS_KEY)" RUSTFS_SECRET_KEY="$(RUSTFS_SECRET_KEY)" \
		sh scripts/s3-test.sh $(@:s3-%=%)

.PHONY: test-integration
test-integration: test

.PHONY: helm-test
helm-test:
	helm unittest scripts/helm/gimme

.PHONY: helm-lint
helm-lint:
	helm lint scripts/helm/gimme \
	  --set s3.url=http://fake:3900 \
	  --set credentials.secret=x \
	  --set credentials.admin.user=x \
	  --set credentials.admin.password=x \
	  --set credentials.s3.key=x \
	  --set credentials.s3.secret=x

DOC_PORT ?= 8000

.PHONY: docs-serve
docs-serve:
	@echo "Linking assets..."
	@rm -rf docs/site/assets
	@ln -s ../../assets docs/site/assets
	@echo "Starting doc server at http://localhost:$(DOC_PORT) (Ctrl+C to stop)"
	@trap 'echo "Unlinking assets..."; rm -f docs/site/assets; echo "Done."' EXIT INT TERM; \
	 cd docs/site && python3 -m http.server $(DOC_PORT)
