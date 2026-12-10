#!/usr/bin/env bash
set -euo pipefail

# Install the Swift toolchain via swiftly on Linux cloud environments.
# Note: Xcode and Apple SDKs (iOS/watchOS, SwiftUI, SpriteKit, CoreMotion,
# WatchConnectivity, WatchKit) require macOS; on Linux this installs Swift so
# pure-Swift packages, formatting, syntax checks, and unit tests can run.
if [ "$(uname -s)" = "Linux" ]; then
  SWIFTLY_ENV="$HOME/.local/share/swiftly/env.sh"

  if [ -f "$SWIFTLY_ENV" ]; then
    # shellcheck disable=SC1090
    . "$SWIFTLY_ENV"
  fi

  if ! command -v swift >/dev/null 2>&1; then
    if command -v apt-get >/dev/null 2>&1; then
      sudo env DEBIAN_FRONTEND=noninteractive apt-get update -qq
      sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends \
        binutils \
        gnupg2 \
        libc6-dev \
        libcurl4-openssl-dev \
        libedit2 \
        libgcc-13-dev \
        libncurses-dev \
        libpython3-dev \
        libsqlite3-0 \
        libstdc++-13-dev \
        libxml2-dev \
        libz3-dev \
        pkg-config \
        tzdata \
        unzip \
        zlib1g-dev
    fi

    if [ ! -x "$HOME/.local/share/swiftly/bin/swiftly" ]; then
      TMP_DIR="$(mktemp -d)"
      trap 'rm -rf "$TMP_DIR"' EXIT
      curl -fsSL "https://download.swift.org/swiftly/linux/swiftly-$(uname -m).tar.gz" -o "$TMP_DIR/swiftly.tar.gz"
      tar -zxf "$TMP_DIR/swiftly.tar.gz" -C "$TMP_DIR"
      "$TMP_DIR/swiftly" init --assume-yes --no-modify-profile --quiet-shell-followup
      rm -rf "$TMP_DIR"
      trap - EXIT
    fi

    if [ -f "$SWIFTLY_ENV" ]; then
      # shellcheck disable=SC1090
      . "$SWIFTLY_ENV"
    fi

    if [ ! -x "$HOME/.local/share/swiftly/bin/swift" ]; then
      swiftly link
    fi
  fi

  if [ -f "$SWIFTLY_ENV" ]; then
    touch "$HOME/.bashrc"
    sed -i '/case \$- in/,/esac/d' "$HOME/.bashrc" 2>/dev/null || true
    grep -qxF '. "$HOME/.local/share/swiftly/env.sh"' "$HOME/.bashrc" || \
      echo '. "$HOME/.local/share/swiftly/env.sh"' >> "$HOME/.bashrc"
  fi
fi

swift --version
