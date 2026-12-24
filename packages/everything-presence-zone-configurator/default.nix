# Everything Presence Zone Configurator, as its upstream "standalone" build.
#
# Upstream ships it as a Home Assistant add-on, which needs the Supervisor, or
# as a container image. This is the image's `standalone` stage built from
# source instead, so that a VM check can start it (checks/default.nix: nothing
# there can pull an image) and the service can be confined by systemd.
{
  lib,
  buildNpmPackage,
  fetchFromGitHub,
  makeWrapper,
  nodejs,
  nix-update,
}:

buildNpmPackage rec {
  pname = "everything-presence-zone-configurator";
  version = "2.2.10";

  src = fetchFromGitHub {
    owner = "EverythingSmartHome";
    repo = "everything-presence-addons";
    tag = "v${version}";
    hash = "sha256-wsNxltrwrQ7IabxtEqdBVydXFWmIpFRXf5bUT7DDKJw=";
  };

  sourceRoot = "${src.name}/everything-presence-mmwave-configurator";

  npmDepsHash = "sha256-+n3wPjA8fDgYNejL6hqbVNRsomnCXFrF27Z2BH8Gq0U=";

  # The UI and its API have no authentication, and upstream binds them to
  # every interface with no option to change that. The firmware server, which
  # devices do have to reach, is a separate listener and is left alone.
  postPatch = ''
    substituteInPlace backend/src/index.ts \
      --replace-fail "httpServer.listen(config.port, () =>" "httpServer.listen(config.port, '127.0.0.1', () =>"
  '';

  npmBuildFlags = [ "--workspaces" ];

  nativeBuildInputs = [ makeWrapper ];

  installPhase = ''
    runHook preInstall

    npm prune --omit=dev --workspaces --include-workspace-root --no-audit --no-fund
    # Workspace links, which would dangle outside the build tree.
    find node_modules -maxdepth 1 -type l -delete

    app=$out/share/${pname}
    mkdir -p $app/backend $app/frontend
    cp -r package.json node_modules config.yaml config $app/
    cp -r backend/package.json backend/dist $app/backend/
    if [ -d backend/node_modules ]; then cp -r backend/node_modules $app/backend/; fi
    cp -r frontend/dist $app/frontend/

    # Device profiles and the version are looked up relative to the working
    # directory.
    makeWrapper ${lib.getExe nodejs} $out/bin/${pname} \
      --set-default NODE_ENV production \
      --chdir $app \
      --add-flags $app/backend/dist/index.js

    runHook postInstall
  '';

  passthru = {
    # Opt in to .github/workflows/package-update.yml; see packages/comskip for
    # why this is explicit and why nix-update is wrapped.
    autoUpdate = true;
    updateScript = [
      "packages/update-via-nix-update.sh"
      (lib.getExe nix-update)
      pname
    ];
  };

  meta = {
    description = "Zone editor for Everything Presence mmWave sensors in Home Assistant";
    homepage = "https://github.com/EverythingSmartHome/everything-presence-addons";
    # Upstream publishes no licence.
    license = lib.licenses.unfree;
    platforms = lib.platforms.linux;
    mainProgram = pname;
  };
}
