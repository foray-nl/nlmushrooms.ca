#!/usr/bin/env bash
# Builds the pages in place. Netlify (netlify.toml), CI and local previews all run this:
#   bundle exec bash scripts/build.sh
set -euo pipefail
cd "$(dirname "$0")/.."

ruby scripts/apply_layout.rb
ruby sitemap.rb
ruby scripts/apply_layout.rb --check
