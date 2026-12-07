{
  description = "Docker Manager plugin for DankMaterialShell";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs =
    { nixpkgs, ... }:
    let
      inherit (nixpkgs) lib;
      forAllSystems = lib.genAttrs [
        "x86_64-linux"
        "aarch64-linux"
      ];
    in
    {
      packages = forAllSystems (system: {
        default = nixpkgs.legacyPackages.${system}.stdenvNoCC.mkDerivation {
          pname = "dms-docker-manager";
          version = (lib.importJSON ./plugin.json).version;

          src = lib.fileset.toSource {
            root = ./.;
            fileset = lib.fileset.unions [
              ./plugin.json
              ./qmldir
              ./DockerService.qml
              ./DockerSettings.qml
              ./DockerWidget.qml
              ./LICENSE
            ];
          };

          installPhase = ''
            runHook preInstall
            cp -r . $out
            runHook postInstall
          '';

          meta = {
            description = "Docker container monitoring and management plugin for DankMaterialShell";
            homepage = "https://github.com/LuckShiba/DmsDockerManager";
            license = lib.licenses.gpl3Only;
            platforms = lib.platforms.linux;
          };
        };
      });
    };
}
