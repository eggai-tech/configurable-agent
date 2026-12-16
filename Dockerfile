# syntax=docker/dockerfile:1.7
# Standalone build — configurable-agent has no workspace dependencies.
# Earlier versions of this Dockerfile assumed a sibling workspace package
# was required at build time; that is no longer the case (verify via
# `pnpm ls --depth -1` from this directory: no workspace siblings).
#
# Build command:
#   docker build -t eggai-configurable-agent:dev .

FROM node:22-bookworm-slim AS deps
WORKDIR /app
RUN corepack enable && corepack prepare pnpm@11.11.0 --activate
COPY package.json pnpm-lock.yaml ./
# pnpm-workspace.yaml is consulted by pnpm even in single-project mode for
# supply-chain settings (allowBuilds); copy if present.
COPY pnpm-workspace.yaml* ./
RUN --mount=type=cache,id=pnpm,target=/root/.local/share/pnpm/store \
    pnpm install --frozen-lockfile --ignore-scripts && \
    pnpm rebuild @biomejs/biome esbuild protobufjs

FROM deps AS build
COPY tsconfig.json tsconfig.build.json ./
COPY src ./src
RUN pnpm run build

FROM node:22-bookworm-slim AS runtime
# Debian point-release fixes the base tag may not have picked up yet (the ACR scan flags the
# OS packages of the shipped image; the builder stages are not shipped).
RUN apt-get update && apt-get upgrade -y && rm -rf /var/lib/apt/lists/*
WORKDIR /app
ENV NODE_ENV=production \
    PORT=3000 \
    CONFIG_PATH=/etc/configurable-agent/config.yaml
RUN corepack enable && corepack prepare pnpm@11.11.0 --activate
COPY package.json pnpm-lock.yaml ./
COPY pnpm-workspace.yaml* ./
RUN --mount=type=cache,id=pnpm,target=/root/.local/share/pnpm/store \
    pnpm install --frozen-lockfile --prod --ignore-scripts
# The bundled npm is never used at runtime (plain `node` CMD; installs above run through pnpm),
# but ships tar, pacote, sigstore, ip-address and undici into every vulnerability scan: drop it.
# Same for corepack and the pnpm dist it caches under /root/.cache/node: pnpm's dist vendors its
# own tar and undici copies, which scanners flag; neither is needed once the install above ran.
RUN rm -rf /usr/local/lib/node_modules/npm /usr/local/bin/npm /usr/local/bin/npx \
    /usr/local/lib/node_modules/corepack /usr/local/bin/corepack /usr/local/bin/pnpm /usr/local/bin/pnpx \
    /root/.cache/node
COPY --from=build /app/dist ./dist
USER node
EXPOSE 3000
CMD ["node", "dist/index.js", "serve"]
