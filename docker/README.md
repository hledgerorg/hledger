## Instructions

Build slim container with binaries only:
```
./build.sh [--platform <arch>]
```

Build binaries only and export to `./out` (requires `buildx`):
Note: Building arm64 on an x86 machine runs under QEMU emulation and is very slow for a GHC build.
      Also the exported binaries are dynamically linked and need libgmp10 and libtinfo6 on the target machine.
```
./build-export-binaries.sh [--platform <arch>]
```

Build container suitable for development:
```
./build-dev.sh [--platform <arch>]
```

Run hledger-web in the container:
```
./run.sh /path/to/your.journal web
```

Run shell in the container (your files will be in /data):
```
./run.sh /path/to/your.journal bash
```

Run hledger command in the container:
```
./run.sh /path/to/your.journal hledger [ARGS]
```

Script `start.sh` is included inside container and used to start `hledger-web`, there is no need to run it manually.
