{
  description = "A simple file sharing service for home servers";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

    treefmt.url = "github:numtide/treefmt-nix";
    treefmt.inputs.nixpkgs.follows = "nixpkgs";
  };

  outputs = {
    self,
    nixpkgs,
    treefmt,
  }: let
    # Flask-WTF requires WTForms 3.3, which nixpkgs ships as a separate package.
    python3 = pkgs: let
      self = pkgs.python3.override {
        inherit self;
        packageOverrides = _final: prev: {
          wtforms = prev.wtforms_3_3;
        };
      };
    in
      self;

    overlay = final: prev: {
      homeshare-server = prev.callPackage ./server/package.nix {
        python3 = python3 prev;
        python3Packages = (python3 prev).pkgs;
        src = nixpkgs.lib.fileset.toSource {
          root = ./server;
          fileset = nixpkgs.lib.fileset.unions [
            ./server/homeshare
            ./server/migrations
            ./server/tests
            ./server/pyproject.toml
          ];
        };
      };

      homeshare-cli = prev.callPackage ./cli/package.nix {
        src = nixpkgs.lib.fileset.toSource {
          root = ./cli;
          fileset = nixpkgs.lib.fileset.unions [
            ./cli/homeshare_cli
            ./cli/tests
            ./cli/pyproject.toml
          ];
        };
      };
    };

    forEachSystem = nixpkgs.lib.genAttrs [
      "aarch64-darwin"
      "aarch64-linux"
      "x86_64-linux"
    ];
    importPkgs = system:
      import nixpkgs {
        inherit system;
        overlays = [overlay];
      };

    treefmtSettings = {
      projectRootFile = "flake.nix";
      programs = {
        alejandra.enable = true;
        prettier.enable = true;
        ruff-format.enable = true;
        taplo.enable = true;
      };
    };
  in {
    overlays = {
      default = overlay;
      homeshare = overlay;
    };

    nixosModules = {
      default = import ./nixos/module.nix;
      homeshare = import ./nixos/module.nix;
    };

    apps = forEachSystem (
      system: let
        pkgs = importPkgs system;
      in {
        default = {
          type = "app";
          program = nixpkgs.lib.getExe pkgs.homeshare-cli;
          inherit (pkgs.homeshare-cli) meta;
        };
      }
    );

    packages = forEachSystem (
      system: let
        pkgs = importPkgs system;
      in
        {inherit (pkgs) homeshare-cli;}
        // nixpkgs.lib.optionalAttrs pkgs.stdenv.isLinux {
          inherit (pkgs) homeshare-server;
        }
    );

    formatter = forEachSystem (
      system: (treefmt.lib.evalModule (importPkgs system) treefmtSettings).config.build.wrapper
    );

    devShells = forEachSystem (
      system: let
        pkgs = importPkgs system;
        pythonEnv = (python3 pkgs).withPackages (ps:
          with ps;
            [
              authlib
              click
              flask
              flask-migrate
              flask-session
              flask-sqlalchemy
              flask-wtf
              pytest
              pytest-cov
              pytest-flask
              requests
              requests-toolbelt
              responses
              rich
              ruff
              setuptools
              ty
            ]
            ++ nixpkgs.lib.optionals pkgs.stdenv.isLinux [
              systemd-python
            ]);
      in {
        default = pkgs.mkShell {
          packages =
            [
              pythonEnv
              pkgs.pkg-config
            ]
            ++ nixpkgs.lib.optionals pkgs.stdenv.isLinux [
              pkgs.systemd
            ];
          shellHook = ''
            export PYTHONPATH="${pythonEnv}/${pythonEnv.sitePackages}:$PWD/lib:$PWD/server:$PWD/cli:$PYTHONPATH"
          '';
        };
      }
    );

    checks = forEachSystem (
      system: let
        pkgs = importPkgs system;
      in
        {
          inherit (pkgs) homeshare-cli;

          formatting =
            ((treefmt.lib.evalModule pkgs (nixpkgs.lib.recursiveUpdate treefmtSettings
                {
                  programs.ruff-check.enable = true;
                }))
            .config
            .build
            .check)
            self;
        }
        // nixpkgs.lib.optionalAttrs pkgs.stdenv.isLinux {
          inherit (pkgs) homeshare-server;

          nixos-basic = pkgs.callPackage ./nixos/tests/basic.nix {inherit self;};
        }
    );
  };
}
