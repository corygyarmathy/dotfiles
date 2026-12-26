# checks/recyclarr-config.nix
#
# The packaged recyclarr accepts the configuration homelab01 gives it. It exits
# 0 when it cannot parse a file or skips an instance, so after a release that
# changed the schema the nightly sync would stop with the unit still green.
#
# There is no server or network here. Reaching an instance and failing to
# connect is a pass; never getting to it is the failure being looked for. The
# guide repositories it fetches first are replaced by empty ones.
{ pkgs, self }:
let
  inherit (pkgs) lib;
  services = lib.mapAttrs (
    _: lib.mapAttrs (_: instance: instance // { api_key = "x"; })
  ) self.nixosConfigurations.homelab01.config.services.recyclarr.configuration;

  json = name: value: pkgs.writeText name (builtins.toJSON value);
  good = json "good.yml" services;
  unknownProperty = json "unknown-property.yml" (
    lib.recursiveUpdate services { sonarr.shows.no_such_property = 1; }
  );
  # recyclarr drops both instances and says so only in its debug log.
  sameUrl = json "same-url.yml" (
    lib.recursiveUpdate services { radarr.movies.base_url = services.sonarr.shows.base_url; }
  );
in
pkgs.runCommand "check-recyclarr-config"
  {
    nativeBuildInputs = [
      self.nixosConfigurations.homelab01.config.services.recyclarr.package
      pkgs.gitMinimal
    ];
  }
  ''
    export HOME=$PWD
    repo() {
      mkdir -p "$1"
      cp "$3" "$1/$4"
      git -C "$1" init -q -b "$2"
      git -C "$1" add .
      git -C "$1" -c user.name=x -c user.email=x@example.com commit -qm x
    }
    repo github/TRaSH-Guides/Guides.git master ${
      json "metadata.json" {
        json_paths = lib.genAttrs [ "radarr" "sonarr" ] (_: {
          custom_formats = [ ];
          qualities = [ ];
          naming = [ ];
        });
      }
    } metadata.json
    repo github/recyclarr/config-templates.git v8 ${
      json "templates.json" {
        radarr = [ ];
        sonarr = [ ];
      }
    } templates.json
    git config --global url."file://$PWD/github/".insteadOf https://github.com/

    # reaches <config> <instance> [service]: naming a service hides a clash with
    # the other one, and without one the first server to refuse ends the run.
    reaches() {
      rm -rf data
      mkdir data
      RECYCLARR_CONFIG_DIR=$PWD/data RECYCLARR_DATA_DIR=$PWD/data \
        recyclarr sync ''${3:+"$3"} --log debug --config "$1" >out 2>&1 || true
      grep -q "$2: Processing .* server" out
    }
    fail() { echo "FAIL: $*" >&2; cat out >&2; exit 1; }

    reaches ${good} ".*" || fail "recyclarr skipped every instance"
    ${lib.concatStrings (
      lib.concatLists (
        lib.mapAttrsToList (
          service:
          lib.mapAttrsToList (
            instance: _: ''
              reaches ${good} ${instance} ${service} || fail "recyclarr never got to ${service} ${instance}"
              echo "ok: ${service} ${instance}"
            ''
          )
        ) services
      )
    )}
    # Without these, a change in recyclarr's wording could make the above pass
    # for the wrong reason.
    if reaches ${unknownProperty} shows sonarr; then fail "an unknown property was accepted"; fi
    if reaches ${sameUrl} ".*"; then fail "two instances with one URL were accepted"; fi
    echo "ok: broken configurations are noticed"
    touch $out
  ''
