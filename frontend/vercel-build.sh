#!/usr/bin/env bash
# Builds the Flutter web app on Vercel (which has no Flutter SDK of its own).
# Env (Project Settings > Environment Variables), all optional:
#   API_BASE_URL     backend URL baked into the app (default below)
#   GOOGLE_CLIENT_ID web OAuth client id for "Sign in with Google"
#   FLUTTER_VERSION  git tag/branch of Flutter to use (default: stable)
set -euo pipefail

API_BASE_URL="${API_BASE_URL:-https://klyro-app-omega.vercel.app}"
FLUTTER_VERSION="${FLUTTER_VERSION:-stable}"

git config --global --add safe.directory '*'
if [ ! -x "$HOME/flutter/bin/flutter" ]; then
  git clone --depth 1 --branch "$FLUTTER_VERSION" https://github.com/flutter/flutter.git "$HOME/flutter"
fi
export PATH="$HOME/flutter/bin:$PATH"

flutter config --no-analytics >/dev/null 2>&1 || true
flutter --version
flutter pub get

defines=(--dart-define="API_BASE_URL=$API_BASE_URL")
if [ -n "${GOOGLE_CLIENT_ID:-}" ]; then
  defines+=(--dart-define="GOOGLE_CLIENT_ID=$GOOGLE_CLIENT_ID")
else
  echo "::warning:: GOOGLE_CLIENT_ID is not set - the app will say 'Google sign-in isn't available yet'." >&2
  echo "           Add it under Project Settings > Environment Variables (Production) and redeploy." >&2
fi
# The Flutter app is served under /app/; the marketing site (landing/) lives at the root.
flutter build web --release --no-tree-shake-icons --base-href /app/ "${defines[@]}"
rm -rf site
mkdir -p site
mv build/web site/app
cp landing/index.html landing/landing.css landing/logo.png site/
