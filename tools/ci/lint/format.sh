#!/bin/sh

set -e

uv run shfmt -d packages scripts tests tools

uv run stylua -c packages scripts tests tools
