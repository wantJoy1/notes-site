{
  description = "Publish Obsidian notes to Cloudflare Workers Static Assets";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    quartz = {
      url = "github:jackyzha0/quartz/v5";
      flake = false;
    };
  };

  outputs =
    {
      nixpkgs,
      quartz,
      ...
    }:
    let
      supportedSystems = [ "x86_64-linux" ];
      forAllSystems = nixpkgs.lib.genAttrs supportedSystems;
      makeNotesSite =
        pkgs:
        let
          notesSiteScript = pkgs.writeTextDir "notes-site" (builtins.readFile ./notes-site.nu);
        in
        pkgs.writeShellScriptBin "notes-site" ''
          export PATH="${
            pkgs.lib.makeBinPath [
              pkgs.cf
              pkgs.coreutils
              pkgs.nodejs_latest
            ]
          }''${PATH:+:$PATH}"
          export NOTES_SITE_CACHE_KEY=${pkgs.lib.escapeShellArg "${quartz}:${pkgs.nodejs_latest}"}
          export NOTES_SITE_CLOUDFLARE_CONFIG=${pkgs.lib.escapeShellArg ./cloudflare.config.ts}
          export NOTES_SITE_QUARTZ_CONFIG=${pkgs.lib.escapeShellArg ./quartz.config.yaml}
          export NOTES_SITE_QUARTZ_SOURCE=${pkgs.lib.escapeShellArg quartz}

          exec ${pkgs.lib.escapeShellArg (pkgs.lib.getExe pkgs.nushell)} --no-config-file ${pkgs.lib.escapeShellArg "${notesSiteScript}/notes-site"} "$@"
        '';
    in
    {
      formatter = forAllSystems (system: nixpkgs.legacyPackages.${system}.nixfmt);

      packages = forAllSystems (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
          notesSite = makeNotesSite pkgs;
        in
        {
          default = notesSite;
          notes-site = notesSite;
        }
      );

      apps = forAllSystems (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
          notesSite = makeNotesSite pkgs;
        in
        {
          default = {
            type = "app";
            program = pkgs.lib.getExe notesSite;
            meta.description = "Publish Obsidian notes to Cloudflare Workers Static Assets";
          };
        }
      );

      devShells = forAllSystems (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
        in
        {
          default = pkgs.mkShell {
            packages = [
              pkgs.cf
              pkgs.nixfmt
              pkgs.nodejs_latest
              pkgs.nushell
            ];
          };
        }
      );
    };
}
