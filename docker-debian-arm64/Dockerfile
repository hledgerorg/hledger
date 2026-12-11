# hledger for Raspberry Pi (64-bit Raspberry Pi OS / Debian 13 "Trixie", arm64).
# Builds hledger, hledger-ui and hledger-web from this source tree with stack and GHC 9.8,
# dynamically linked against Debian 13's libraries.
# Run these from the repo root, on an arm64 machine (or use buildx/QEMU, which is very slow).
# Macs with Apple Silicon are arm64 too, so Docker Desktop builds this natively there;
# add --platform linux/arm64 to the docker build commands if your default platform is amd64.
#
#   Runtime image serving hledger-web on port 5000, with your journal in /data/master.journal:
#     docker build -f docker-debian-arm64/Dockerfile -t hledger .
#     docker run --rm -p 5000:5000 -v /path/to/journals:/data hledger
#
#   Just the binaries, to install on a Debian 13 arm64 system (needs libgmp10 libncurses6 zlib1g):
#     docker build -f docker-debian-arm64/Dockerfile --target binaries --output out .

FROM debian:13-slim AS builder

ENV LANG=C.UTF-8
ENV LC_ALL=C.UTF-8

RUN apt-get update && apt-get install -y --no-install-recommends \
    build-essential \
    haskell-stack \
    libgmp-dev \
    libncurses-dev \
    zlib1g-dev \
    ca-certificates \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /src

# Parallel build jobs; GHC is memory-hungry, so keep this low on small boards.
# Override with --build-arg JOBS=N.
ARG JOBS=2

# Build the dependencies first, so they stay cached when only the sources change.
RUN mkdir hledger-lib hledger hledger-ui hledger-web
COPY stack98.yaml ./
COPY hledger-lib/package.yaml hledger-lib/
COPY hledger/package.yaml hledger/
COPY hledger-ui/package.yaml hledger-ui/
COPY hledger-web/package.yaml hledger-web/
RUN stack update && \
    stack build --stack-yaml=stack98.yaml --dependencies-only -j "$JOBS" hledger hledger-ui hledger-web

COPY . .
RUN stack install --stack-yaml=stack98.yaml -j "$JOBS" --local-bin-path /opt/hledger/bin \
    hledger hledger-ui hledger-web

# The binaries alone, for export with --output.
FROM scratch AS binaries
COPY --from=builder /opt/hledger/bin/ /

# The runtime image (the default target).
FROM debian:13-slim

# A UTF-8 locale, so hledger can read non-ASCII journals.
ENV LANG=C.UTF-8
ENV LC_ALL=C.UTF-8

RUN apt-get update && apt-get install -y --no-install-recommends \
    libgmp10 \
    libncurses6 \
    zlib1g \
    ca-certificates \
    && rm -rf /var/lib/apt/lists/*

COPY --from=builder /opt/hledger/bin/ /usr/local/bin/

RUN useradd --system --create-home --user-group hledger && \
    mkdir /data && chown hledger:hledger /data
USER hledger

WORKDIR /data
VOLUME /data

EXPOSE 5000

ENV HLEDGER_JOURNAL_FILE=/data/master.journal

CMD ["sh", "-c", "exec hledger-web --serve --host=0.0.0.0 --port=5000 --file=$HLEDGER_JOURNAL_FILE"]
