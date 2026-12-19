#!/bin/sh
set -eu

TOP="$(git rev-parse --show-toplevel)"
cd "$TOP"

if ! docker buildx version >/dev/null 2>&1; then
  echo "Error: docker buildx is required to export binaries with --output." >&2
  exit 1
fi

PLATFORM=""

while [ "$#" -gt 0 ]; do
  case "$1" in
    --platform)
      PLATFORM="$2"
      shift
      ;;
    *)
      echo "Usage: $0 [--platform arch]" >&2
      exit 1
      ;;
  esac
  shift
done

if [ -n "$PLATFORM" ]; then
  echo "Building hledger binaries using --platform $PLATFORM"
fi
docker image build --rm ${PLATFORM:+--platform "$PLATFORM"} --tag hledger --target binaries --output out .
echo "hledger binaries built and exported to $TOP/out"
