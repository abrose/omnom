# syntax=docker/dockerfile:1

# Build stage: the Go toolchain and gcc (CGO for mattn/go-sqlite3).
FROM golang:1.26 AS build

WORKDIR /src

COPY go.mod go.sum ./
RUN go mod download

COPY . .

# A static binary (as in .goreleaser.yml), so the runtime image needs no libc.
# netgo and osusergo replace the cgo resolver and user lookup with pure Go.
# sqlite_omit_load_extension drops dlopen, which a static glibc binary cannot use safely.
# -w drops DWARF only; the symbol table stays for `govulncheck -mode=binary`.
RUN CGO_ENABLED=1 go build -trimpath \
    -tags netgo,osusergo,sqlite_omit_load_extension \
    -ldflags '-w -extldflags -static' \
    -o /rootfs/omnom/omnom .

# Modify config.yml to provide some needed default values for running inside the container
COPY config.yml_sample /rootfs/omnom/config.yml
RUN sed -i -E \
    # Listen to any address by default
    -e 's/address: "127\.0\.0\.1:7331"/address: "0.0.0.0:7331"/' \
    # No browser is installed, disable bookmark creation by default
    -e 's/create_bookmark_from_webapp: true/create_bookmark_from_webapp: false/' \
    # Move database and keys to config/ by default to allow users to bind mount this directory
    -e 's@connection: "\./db\.sqlite3"@connection: "./config/db.sqlite3"@' \
    # Move the activity pub keys to config/ by default to allow users to bind mount this directory
    -e 's#(pubkey|privkey): "\./([^"]+)"#\1: "./config/\2"#g' /rootfs/omnom/config.yml \
    # Fail the build if config.yml_sample changed and a substitution no longer applies
    && grep -q 'address: "0.0.0.0:7331"' /rootfs/omnom/config.yml \
    && grep -q 'connection: "./config/db.sqlite3"' /rootfs/omnom/config.yml \
    && grep -q 'pubkey: "./config/public.pem"' /rootfs/omnom/config.yml \
    && grep -q 'privkey: "./config/private.pem"' /rootfs/omnom/config.yml \
    && ! grep -q 'create_bookmark_from_webapp: true' /rootfs/omnom/config.yml

# The runtime user (1000:1000), its writable directories, CA certificates and time zones
RUN mkdir -p /rootfs/omnom/config /rootfs/omnom/static/data /rootfs/tmp /rootfs/etc/ssl/certs /rootfs/usr/share \
    && chown 1000:1000 /rootfs/omnom/config /rootfs/omnom/static/data \
    && chmod 1777 /rootfs/tmp \
    && echo 'omnom:x:1000:1000:omnom:/omnom:/sbin/nologin' > /rootfs/etc/passwd \
    && echo 'omnom:x:1000:' > /rootfs/etc/group \
    && cp /etc/ssl/certs/ca-certificates.crt /rootfs/etc/ssl/certs/ \
    && cp -r /usr/share/zoneinfo /rootfs/usr/share/

# Runtime stage: no shell, no package manager, only the files above.
FROM scratch

COPY --from=build /rootfs/ /

ENV HOME=/omnom
WORKDIR /omnom
USER 1000:1000

VOLUME /omnom/config
VOLUME /omnom/static/data

EXPOSE 7331

CMD ["/omnom/omnom", "listen"]
