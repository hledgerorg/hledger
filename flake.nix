{
  description = "hledger, plain text accounting tools";

  # Uses default nixpkgs ghc version, which is currently older
  # than what hledger uses to build its releases
  #
  # This file may need updating when:
  # - stack.yaml's compiler changes: change the dev shell's GHC to match
  # - hledger needs a newer dependency than the pinned nixpkgs has: nix flake update
  # - embedded files link to a new place outside the package directories: add it to src

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    flake-utils.url = "github:numtide/flake-utils";
  };

  outputs = {
    self,
    nixpkgs,
    flake-utils,
  }:
    flake-utils.lib.eachSystem ["aarch64-darwin" "x86_64-darwin" "x86_64-linux" "aarch64-linux"] (system: let
      pkgs = nixpkgs.legacyPackages.${system};
      inherit (pkgs) lib;
      hlib = pkgs.haskell.lib.compose;

      # only the files the Haskell build needs, so editing docs or tests doesn't trigger a rebuild
      src = lib.fileset.toSource {
        root = ./.;
        fileset =
          lib.fileset.difference
          (lib.fileset.unions [
            ./hledger-lib
            ./hledger
            ./hledger-ui
            ./hledger-web
            ./doc/tldr # hledger/embeddedfiles links to these
          ])
          # local build output
          (lib.fileset.unions (lib.concatMap
            (p: map lib.fileset.maybeMissing [(p + "/.stack-work") (p + "/dist-newstyle")])
            [./hledger-lib ./hledger ./hledger-ui ./hledger-web]));
      };

      hs = pkgs.haskellPackages.override {
        overrides = hfinal: hprev: {
          # run the unit tests; not the doctest suite, which needs GHC environment files a nix build doesn't have
          hledger-lib =
            hlib.overrideCabal {testTargets = ["unittest"];}
            (hfinal.callCabal2nix "hledger-lib" "${src}/hledger-lib" {});
          hledger = hlib.overrideCabal (old: {
            # The files embedded in the executable include symlinks to files outside the package directory
            # (doc/tldr, hledger-ui, hledger-web), which break when the package is built on its own.
            # Replace them with the files they point to in the whole source tree.
            postPatch =
              (old.postPatch or "")
              + ''
                for f in embeddedfiles/*; do
                  if [ -L "$f" ]; then cp --remove-destination "$(readlink -f "${src}/hledger/$f")" "$f"; fi
                done
              '';
          }) (hfinal.callCabal2nix "hledger" "${src}/hledger" {});
          hledger-ui = hfinal.callCabal2nix "hledger-ui" "${src}/hledger-ui" {};
          hledger-web = hlib.overrideCabal (old: {
            # its tests create files in HOME, which doesn't exist in the build sandbox
            preCheck = (old.preCheck or "") + ''export HOME="$TMPDIR"'';
            # Its executable embeds the install paths of warp and yesod-core (from their Paths_ modules,
            # used only for version strings), which would make it depend on those libraries and GHC.
            # Remove the references, as nixpkgs does in such cases.
            postInstall =
              (old.postInstall or "")
              + ''
                remove-references-to -t ${hprev.warp} -t ${hprev.yesod-core} $out/bin/hledger-web
              '';
            buildTools = (old.buildTools or []) ++ [pkgs.removeReferencesTo];
          }) (hfinal.callCabal2nix "hledger-web" "${src}/hledger-web" {});
        };
      };

      exe = name: hlib.justStaticExecutables hs.${name};

      # stack that uses the shell's GHC, and fails rather than download another (stack's downloads don't run on NixOS)
      stackWithShellGhc = pkgs.writeShellScriptBin "stack" ''
        exec ${pkgs.stack}/bin/stack --system-ghc --no-install-ghc "$@"
      '';
    in {
      packages = {
        hledger-lib = hs.hledger-lib;
        hledger = exe "hledger";
        hledger-ui = exe "hledger-ui";
        hledger-web = exe "hledger-web";
        default = exe "hledger";
      };

      apps =
        lib.genAttrs ["hledger" "hledger-ui" "hledger-web"]
        (name: {
          type = "app";
          program = "${exe name}/bin/${name}";
        })
        // {
          default = {
            type = "app";
            program = "${exe "hledger"}/bin/hledger";
          };
        };

      # The tools for the usual workflows (see CLAUDE.md, Justfile): build with stack and stack.yaml, as the releases are.
      devShells.default = pkgs.mkShell {
        packages = with pkgs; [
          # stack.yaml says compiler: ghc-9.14, which stack resolves to the latest 9.14.x.
          # Keep this in step with it; the stack here won't use another version.
          haskell.compiler.ghc9142
          stackWithShellGhc
          cabal-install
          hpack
          just
          bashInteractive # the Justfile's recipes need a newer bash than macOS has
          watchexec
          haskellPackages.shelltestrunner
          hlint
          stylish-haskell
          ghcid
          python3
          gettext
          ripgrep
          m4
          zlib
          pkg-config
        ];
      };
    });
}
