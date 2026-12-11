FROM oven/bun:1.4.3@sha256:ec06c3b6cea04192ae6770c434f668ca41d343ad19fa6472216c7b48be39c598 AS base
WORKDIR /app

# Digest-pinned base never picks up distro fixes; bake trixie security/point
# updates at build time so all installed distro packages get patched versions.
# DL3008 (pin apt versions) is intentionally ignored: this layer exists to
# pick up the latest security updates at build time.
# APT_CACHE_BUST (CI passes the run id) stops a restored layer cache from replaying old packages.
ARG APT_CACHE_BUST=manual
# hadolint ignore=DL3008
RUN echo "deb http://deb.debian.org/debian-security trixie-security main" > /etc/apt/sources.list.d/trixie-security.list \
    && echo "APT cache bust: ${APT_CACHE_BUST}" \
    && apt-get update \
    && DEBIAN_FRONTEND=noninteractive apt-get upgrade -y \
    && apt-get install -y --no-install-recommends libssl3t64 openssl-provider-legacy \
    && rm -rf /var/lib/apt/lists/* /etc/apt/sources.list.d/trixie-security.list

FROM base AS deps
COPY package.json bun.lock* ./
RUN bun install --frozen-lockfile --production

FROM base AS dev
COPY --from=deps /app/node_modules ./node_modules
COPY . .

EXPOSE 5173

CMD ["bun", "run", "dev", "--host"]
