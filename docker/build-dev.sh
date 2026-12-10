#!/bin/sh
set -eu
cd "$(git rev-parse --show-toplevel)"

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
  echo "Building hledger dev image using --platform $PLATFORM"
else
  echo "Building hledger dev image"
fi
docker image build --rm ${PLATFORM:+--platform "$PLATFORM"} --tag hledger --target dev .
echo "hledger dev image built"
