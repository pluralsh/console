# syntax=docker/dockerfile:1

# Update the PostgreSQL source digest from its upstream .tar.bz2.sha256 file.
ARG POSTGRES_MAJOR_VERSION=15
ARG POSTGRES_VERSION=15.20
ARG POSTGRES_SHA256=30e65cbbb771a39b553ed2df7e65622e65647aed55dbc19bd0fe853ff0a08442
ARG WOLFI_BASE=cgr.dev/chainguard/wolfi-base:latest@sha256:2e22ccbdda930c47e6b315a6a41a7480c595fc0a0ddfadda0fad58b1edb86e54

FROM ${WOLFI_BASE} AS postgres

ARG POSTGRES_MAJOR_VERSION
ARG POSTGRES_VERSION
ARG POSTGRES_SHA256

RUN apk add --no-cache \
      bison \
      build-base \
      curl \
      flex \
      icu-dev \
      lz4-dev \
      openssl-dev \
      perl \
      pkgconf \
      util-linux-dev \
      zlib-dev \
      zstd-dev

WORKDIR /src

RUN curl -fsSLo postgresql.tar.bz2 \
      "https://ftp.postgresql.org/pub/source/v${POSTGRES_VERSION}/postgresql-${POSTGRES_VERSION}.tar.bz2" \
 && echo "${POSTGRES_SHA256}  postgresql.tar.bz2" | sha256sum -c - \
 && tar -xjf postgresql.tar.bz2 --strip-components=1 \
 && rm postgresql.tar.bz2

# Match the conventions of the previous (DHI/Debian) image and the official
# postgres images: sockets in /var/run/postgresql and listen on all interfaces.
RUN sed -i 's|^#define DEFAULT_PGSOCKET_DIR.*|#define DEFAULT_PGSOCKET_DIR "/var/run/postgresql"|' src/include/pg_config_manual.h \
 && grep -q '^#define DEFAULT_PGSOCKET_DIR "/var/run/postgresql"' src/include/pg_config_manual.h \
 && sed -ri "s|^#?(listen_addresses)\s*=\s*\S+.*|\1 = '*'|" src/backend/utils/misc/postgresql.conf.sample \
 && grep -q "^listen_addresses = '\*'" src/backend/utils/misc/postgresql.conf.sample

# Feature set is intentionally narrower than the DHI build (no libxml, LDAP,
# GSSAPI, PAM, LLVM, ...): nothing in cloud-query uses them and each one adds
# runtime libraries to patch. ltree and the rest of contrib are still built.
RUN ./configure \
      --prefix=/opt/postgresql/${POSTGRES_MAJOR_VERSION} \
      --with-icu \
      --with-lz4 \
      --with-ssl=openssl \
      --with-uuid=e2fs \
      --with-zstd \
      --without-readline \
      CFLAGS="-O2 -fstack-protector-strong -D_FORTIFY_SOURCE=3 -fPIC" \
      LDFLAGS="-Wl,-z,relro,-z,now" \
 && make -j"$(nproc)" world-bin \
 && make install-world-bin \
 && rm -rf /opt/postgresql/${POSTGRES_MAJOR_VERSION}/include \
 && find /opt/postgresql -name '*.a' -delete \
 && find /opt/postgresql -type f -exec sh -c 'for f; do head -c4 "$f" | grep -q ELF && strip --strip-unneeded "$f"; done; true' sh {} +

# Record the shared libraries the build links against so the runtime stage
# installs exactly the matching sonames (e.g. ICU's versioned libraries).
RUN find /opt/postgresql -type f \( -perm -u+x -o -name '*.so*' \) -exec readelf -d {} + 2>/dev/null \
      | sed -n 's/.*(NEEDED).*\[\(.*\)\]/\1/p' | sort -u \
      | grep -v -E '^(libpq|libecpg|libecpg_compat|libpgtypes)\.so' \
      | sed 's/^/so:/' > /opt/postgresql/runtime-deps \
 && cat /opt/postgresql/runtime-deps

# Track upstream PostgreSQL separately from Wolfi's installed packages.
RUN cat > /opt/postgresql/postgresql.cdx.json <<EOF
{
  "bomFormat": "CycloneDX",
  "specVersion": "1.5",
  "version": 1,
  "components": [{
    "type": "application",
    "name": "postgresql",
    "version": "${POSTGRES_VERSION}",
    "purl": "pkg:generic/postgresql@${POSTGRES_VERSION}",
    "cpe": "cpe:2.3:a:postgresql:postgresql:${POSTGRES_VERSION}:*:*:*:*:*:*:*",
    "externalReferences": [{
      "type": "distribution",
      "url": "https://ftp.postgresql.org/pub/source/v${POSTGRES_VERSION}/postgresql-${POSTGRES_VERSION}.tar.bz2",
      "hashes": [{"alg": "SHA-256", "content": "${POSTGRES_SHA256}"}]
    }]
  }]
}
EOF

FROM ${WOLFI_BASE} AS libraries

ARG TARGETARCH

RUN apk add --no-cache bash curl
WORKDIR /workspace
COPY hack/postgres.sh hack/steampipe-extensions.lock hack/
RUN set -eu; while read -r provider version amd64 arm64; do \
      case "$provider" in '#'*|'') continue ;; esac; \
      case "$TARGETARCH" in amd64) sha=$amd64 ;; arm64) sha=$arm64 ;; *) exit 1 ;; esac; \
      hack/postgres.sh -p "$provider" -v "$version" -d /workspace/lib -a "$TARGETARCH" -s "${sha:?missing checksum}"; \
    done < hack/steampipe-extensions.lock

FROM ${WOLFI_BASE}

ARG POSTGRES_MAJOR_VERSION
ARG POSTGRES_VERSION

COPY --from=postgres /opt/postgresql /opt/postgresql

# Runtime dependencies: shared libraries discovered from the build plus the
# tools used by startup.sh.
RUN apk add --no-cache bash glibc-locale-en $(cat /opt/postgresql/runtime-deps) \
 && rm /opt/postgresql/runtime-deps \
 && addgroup -g 70 postgres \
 && adduser -D -u 70 -G postgres -h /home/postgres -s /bin/sh postgres \
 && mkdir -p /var/lib/postgresql/${POSTGRES_MAJOR_VERSION}/data /var/run/postgresql \
 && chown -R postgres:postgres /var/lib/postgresql /var/run/postgresql \
 && chmod 0700 /var/lib/postgresql/${POSTGRES_MAJOR_VERSION}/data \
 && chmod 2775 /var/run/postgresql

# Copy extension libraries
COPY --from=libraries /workspace/lib/steampipe_postgres_*.so /opt/postgresql/${POSTGRES_MAJOR_VERSION}/lib/

# Copy extension SQL and control files
COPY --from=libraries /workspace/lib/steampipe_postgres_*.sql /opt/postgresql/${POSTGRES_MAJOR_VERSION}/share/extension/
COPY --from=libraries /workspace/lib/steampipe_postgres_*.control /opt/postgresql/${POSTGRES_MAJOR_VERSION}/share/extension/

COPY --chmod=755 hack/init.sh /usr/local/bin/startup.sh

ENV PATH=/opt/postgresql/${POSTGRES_MAJOR_VERSION}/bin:$PATH \
    PGDATA=/var/lib/postgresql/${POSTGRES_MAJOR_VERSION}/data \
    PG_MAJOR=${POSTGRES_MAJOR_VERSION} \
    PG_VERSION=${POSTGRES_VERSION} \
    LANG=en_US.UTF-8 \
    LANGUAGE=en_US:en \
    LC_ALL=en_US.UTF-8

USER postgres

EXPOSE 5432

# startup.sh only starts the TCP listener after all extensions are created,
# so pg_isready succeeding implies the database is fully initialized.
HEALTHCHECK --interval=10s --timeout=5s --start-period=60s --retries=5 \
  CMD pg_isready -U "${POSTGRES_USER:-postgres}" -d "${POSTGRES_DB:-postgres}" || exit 1

STOPSIGNAL SIGINT

ENTRYPOINT ["/usr/local/bin/startup.sh"]
CMD ["postgres"]
