# Scry dev toolchain. Everything `./dev` runs happens inside this image, so the
# toolchain is identical on Linux, WSL, Windows (Docker Desktop) and CI.
# The image is rebuilt automatically by ./dev when anything in tools/docker/ changes.
FROM debian:bookworm-slim

ARG TARGETARCH
ARG LUALS_VERSION=3.19.2
ARG STYLUA_VERSION=2.6.0
ARG LUACHECK_VERSION=1.2.0
ARG BUSTED_VERSION=2.2.0

RUN apt-get update \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      ca-certificates curl git unzip build-essential ripgrep \
      lua5.1 liblua5.1-0-dev luarocks \
      python3 python3-jsonschema \
 && rm -rf /var/lib/apt/lists/*

RUN luarocks install luacheck ${LUACHECK_VERSION} \
 && luarocks install busted ${BUSTED_VERSION}

RUN set -eu; \
    case "${TARGETARCH:-amd64}" in \
      arm64) ls_arch=arm64; sl_arch=aarch64 ;; \
      *)     ls_arch=x64;   sl_arch=x86_64 ;; \
    esac; \
    mkdir -p /opt/luals; \
    curl -fsSL "https://github.com/LuaLS/lua-language-server/releases/download/${LUALS_VERSION}/lua-language-server-${LUALS_VERSION}-linux-${ls_arch}.tar.gz" \
      | tar -xz -C /opt/luals; \
    printf '#!/bin/sh\nexec /opt/luals/bin/lua-language-server "$@"\n' > /usr/local/bin/lua-language-server; \
    chmod +x /usr/local/bin/lua-language-server; \
    curl -fsSL -o /tmp/stylua.zip "https://github.com/JohnnyMorganz/StyLua/releases/download/v${STYLUA_VERSION}/stylua-linux-${sl_arch}.zip"; \
    unzip -q /tmp/stylua.zip -d /usr/local/bin; chmod +x /usr/local/bin/stylua; rm /tmp/stylua.zip

# --- PowerShell, for the player installer (installer/Install-Scry.ps1) -------
# Pester runs its tests and PSScriptAnalyzer checks that it stays compatible
# with Windows PowerShell 5.1, which is what players have. Modules come from the
# gallery's CDN host (www.powershellgallery.com resets connections from some
# Docker networks); every download is pinned by SHA-256. The PowerShell hashes
# are the ones in its GitHub release notes.
ARG PWSH_VERSION=7.4.6
ARG PWSH_SHA256_X64=6f6015203c47806c5cc444c19d8ed019695e610fbd948154264bf9ca8e157561
ARG PWSH_SHA256_ARM64=c0159b03e85f44ae1e7697818a011558da6c813d0aae848bf5ac13bf435d8624
ARG PESTER_VERSION=5.6.1
ARG PESTER_SHA256=37b3749f69accead67c366d81508977f62afc7cbb9c4db88c3a255a1f0b20da5
ARG PSSA_VERSION=1.23.0
ARG PSSA_SHA256=b9969345f78251112fb75bdddc789be8689a343472a2e09762303aa03287afab
RUN set -eu; \
    apt-get update; \
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends libicu72 libssl3 zip; \
    rm -rf /var/lib/apt/lists/*; \
    fetch() { curl -fsSL --retry 5 --retry-all-errors -o "$1" "$2"; echo "$3  $1" | sha256sum -c -; }; \
    case "${TARGETARCH:-amd64}" in \
      arm64) ps_arch=arm64; ps_sha="${PWSH_SHA256_ARM64}" ;; \
      *)     ps_arch=x64;   ps_sha="${PWSH_SHA256_X64}" ;; \
    esac; \
    fetch /tmp/pwsh.tar.gz "https://github.com/PowerShell/PowerShell/releases/download/v${PWSH_VERSION}/powershell-${PWSH_VERSION}-linux-${ps_arch}.tar.gz" "$ps_sha"; \
    mkdir -p /opt/microsoft/powershell/7; \
    tar -xzf /tmp/pwsh.tar.gz -C /opt/microsoft/powershell/7; rm /tmp/pwsh.tar.gz; \
    chmod +x /opt/microsoft/powershell/7/pwsh; \
    ln -s /opt/microsoft/powershell/7/pwsh /usr/local/bin/pwsh; \
    module() { \
      d="/usr/local/share/powershell/Modules/$1/$2"; mkdir -p "$d"; \
      fetch /tmp/m.nupkg "https://cdn.powershellgallery.com/packages/$(echo "$1" | tr 'A-Z' 'a-z').$2.nupkg" "$3"; \
      unzip -q /tmp/m.nupkg -d "$d"; rm -rf /tmp/m.nupkg "$d/_rels" "$d/package" "$d/[Content_Types].xml"; \
    }; \
    module Pester "${PESTER_VERSION}" "${PESTER_SHA256}"; \
    module PSScriptAnalyzer "${PSSA_VERSION}" "${PSSA_SHA256}"; \
    chmod -R a+rX /usr/local/share/powershell; \
    pwsh -NoLogo -NoProfile -NonInteractive -Command \
      "Import-Module Pester -RequiredVersion ${PESTER_VERSION}; Import-Module PSScriptAnalyzer -RequiredVersion ${PSSA_VERSION}"

# --- WoW API reference data (pinned; bump with `./dev api-update`) ----------
# WOW_UI_BRANCH selects the game flavor: forever = WoW: Forever, live = Retail, classic, ...
ARG WOW_UI_BRANCH=forever
ARG WOW_UI_REF=734f065329cff4992835b01a84f210a297db91b6
ARG WOW_ANNOTATIONS_REF=d0b5b51fac4c52c493371b9b18e66ce604ea4326

RUN set -eu; \
    fetch() { mkdir -p "$2"; cd "$2"; git init -q; git fetch -q --depth 1 "$1" "$3"; git checkout -q FETCH_HEAD; rm -rf .git; }; \
    fetch https://github.com/Gethe/wow-ui-source /opt/wow-api/ui-source "${WOW_UI_REF}"; \
    fetch https://github.com/Ketho/vscode-wow-api /tmp/ketho "${WOW_ANNOTATIONS_REF}"; \
    mv /tmp/ketho/Annotations /opt/wow-api/annotations; \
    mv /tmp/ketho/LICENSE /opt/wow-api/annotations/LICENSE; \
    rm -rf /tmp/ketho

COPY gen_api.lua /opt/wow-api/gen_api.lua
RUN cd /opt/wow-api && lua5.1 gen_api.lua && chmod -R a+rX /opt/wow-api

ENV SCRY_IN_CONTAINER=1 \
    WOW_API_DIR=/opt/wow-api \
    HOME=/tmp
WORKDIR /work
