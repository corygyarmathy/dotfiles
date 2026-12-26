# Caddy starts with the generated config, and routes to a backend over TLS.
#
# Every publicly reachable service on this fleet sits behind this module, and
# a routing regression is completely invisible to a build: reverse-proxy.nix
# assembles a Caddyfile out of options, and Caddy only reads it at activation.
# A malformed directive, a plugin that stopped providing `rate_limit`, a
# header block that no longer parses - all of them build perfectly and take
# every service on the host down when they land.
#
# The only substitution this test makes is the certificate issuer. Production
# gets an individual Let's Encrypt certificate per vhost over the ACME DNS-01
# challenge against Cloudflare, which needs the network the sandbox does not
# have; `tls internal` puts Caddy's own CA in its place, through the module's
# existing per-service `extraConfig` rather than by overriding anything. So
# the sites are still served over HTTPS on 443, and everything except
# issuance is the configuration the hosts actually run.
#
# `auto_https off` was the first attempt and is the wrong tool: it stops
# certificate provisioning but does not move the listener, so Caddy sits on
# 443 with no certificate and every request fails. Worth recording, since the
# option name suggests otherwise.
{
  name = "reverse-proxy";

  nodes.machine =
    { config, pkgs, ... }:
    let
      backendPort = 8123;

      # Echoes the request headers back as JSON, so the test can assert on
      # what the proxy actually forwarded rather than only on a status code.
      # The `header_up` lines in mkProxyHost are the part of that module most
      # likely to be edited by someone with no easy way to check the result.
      backend = pkgs.writeText "backend.py" ''
        import json
        from http.server import BaseHTTPRequestHandler, HTTPServer


        class Handler(BaseHTTPRequestHandler):
            def do_GET(self):
                body = json.dumps({
                    "path": self.path,
                    "headers": {k.lower(): v for k, v in self.headers.items()},
                }).encode()
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                # Stricter than the proxy's own value, as miniflux's is.
                if self.path == "/strict":
                    self.send_header("X-Frame-Options", "DENY")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)

            do_POST = do_GET

            def log_message(self, *args):
                pass


        HTTPServer(("127.0.0.1", ${toString backendPort}), Handler).serve_forever()
      '';

      # 40 characters of [A-Za-z0-9_-], because that is the shape of a
      # Cloudflare API token and caddy-dns/cloudflare validates it while
      # provisioning the TLS app - before any request is served, and even
      # though nothing here will ever call the API with it. A placeholder that
      # does not parse takes Caddy down at startup, which is worth knowing
      # about the real secret too.
      token = "TESTONLY-not-a-real-cloudflare-token-abc";
    in
    {
      imports = [
        ../modules/services/reverse-proxy.nix
        ../modules/nixos/publish.nix
        (import ./stub-secrets.nix {
          secrets."cloudflare/api-token" = token;
          templates."caddy-cloudflare-env" = "CF_API_TOKEN=${token}\n";
        })
      ];

      # A fleet that is not this one. reverse-proxy.nix takes the domain it
      # serves and the LAN it lets through from `config.cg.fleet`, and the
      # option carries the real fleet as its default - so overriding it here
      # is what keeps this test about the module rather than about
      # gyarmathy.co, and it is why that option is not `readOnly`
      # (modules/nixos/fleet.nix explains what that would have cost).
      cg.fleet = {
        domain = "example.test";
        lan.cidr = "10.0.0.0/24";
        hosts = { };
        roles = { };
      };

      cg.service.reverse-proxy = {
        enable = true;
        email = "test@example.invalid";
        # Exactly how the hosts wire it, so the test breaks if that
        # indirection changes.
        cloudflareTokenFile = config.sops.templates."caddy-cloudflare-env".path;
      };

      # What Caddy serves comes from `cg.publish`, contributed to on a real
      # host by the modules that run the services. Written by hand here for
      # the same reason `cg.fleet` is overridden above: this test is about the
      # proxy, not about which services this fleet happens to run.
      cg.publish = {
        # The common case: a LAN-only service. mkProxyHost's allowlist
        # includes 127.0.0.1, so a request from inside the VM is permitted.
        internal = {
          port = backendPort;
          localOnly = true;
          extraConfig = "tls internal";
        };

        # An internet-facing service, which takes the other branch of
        # mkProxyHost entirely: security headers and the rate_limit
        # directive - the latter being the one thing here that depends on
        # the Caddy build actually carrying the caddy-ratelimit plugin.
        public = {
          port = backendPort;
          localOnly = false;
          rateLimitProfile = "admin";
          loginPaths = [ "/login" ];
          # As miniflux's API is.
          refuseFromInternet = ''
            path /v1/*
            header_regexp Authorization (?i)^basic
          '';
          extraConfig = "tls internal";
        };

        # A second one with the same profile, to show the two do not share a
        # budget.
        other = {
          port = backendPort;
          localOnly = false;
          rateLimitProfile = "admin";
          extraConfig = "tls internal";
        };
      };

      systemd.services.test-backend = {
        wantedBy = [ "multi-user.target" ];
        serviceConfig.ExecStart = "${pkgs.python3}/bin/python3 ${backend}";
      };
    };

  testScript = { nodes, ... }: ''
    import json

    # A LAN client: it dials the VM's own LAN address, so that is also the
    # address Caddy sees it come from. Loopback is the tunnel's side.
    LAN = "${nodes.machine.networking.primaryIPAddress}"

    # --resolve rather than a Host header: the vhosts are matched on SNI, and
    # -H 'Host:' does not set it. -k because the certificate is issued by
    # Caddy's own CA, which is the whole point of `tls internal` here.
    def curl(host, args="", path="/", address=LAN):
        return "curl -sk {} --resolve {}:443:{} https://{}{}".format(
            args, host, address, host, path
        )

    def get(host, path="/"):
        return json.loads(machine.succeed(curl(host, "-f", path)))

    # Lowercased, because these vhosts are served over TLS and therefore
    # HTTP/2, where header names are lowercase on the wire. Comparing against
    # the mixed case written in reverse-proxy.nix does not merely fail - the
    # "these headers are absent" subtest below would pass for every input,
    # which is worse.
    def headers_of(host):
        return machine.succeed(curl(host, "-o /dev/null -D -")).lower()

    machine.wait_for_unit("test-backend.service")
    machine.wait_for_open_port(${toString 8123})

    with subtest("caddy accepts the generated config"):
        # The assertion that pays for this whole test. Caddy validates its
        # config at startup and refuses to run on a bad one, so a unit that
        # reaches active means every directive the module emitted parsed -
        # including the ones reachable only through a rate limit profile.
        machine.wait_for_unit("caddy.service")
        machine.wait_for_open_port(443)

        # An open 443 does not mean a certificate exists. `tls internal` has
        # Caddy issue one per vhost from its own CA, and that happens after the
        # listener comes up - so a request sent in between fails the handshake
        # with curl exit 35, several subtests before anything about routing is
        # actually wrong. Waiting on a real handshake is the readiness signal;
        # the port is only the start of one.
        #
        # Every vhost, because Caddy issues their certificates independently
        # and any one can be the straggler.
        #
        # Without -f, so this waits on TLS alone and does not quietly double as
        # an assertion about the response.
        for host in [
            "internal.example.test",
            "public.example.test",
            "other.example.test",
        ]:
            machine.wait_until_succeeds(curl(host, "-o /dev/null"), timeout=60)

    with subtest("a LAN-only service routes to its backend"):
        body = get("internal.example.test", "/some/path")
        assert body["path"] == "/some/path", body

    with subtest("the upstream sees the headers mkProxyHost sets"):
        headers = get("internal.example.test")["headers"]
        # header_up Host {host}: the backend must see the original vhost, not
        # 127.0.0.1. Getting this wrong breaks every service that builds an
        # absolute URL, which is most of them.
        assert headers["host"] == "internal.example.test", headers
        assert headers["x-forwarded-proto"] == "https", headers
        assert "x-real-ip" in headers, headers
        assert "x-forwarded-for" in headers, headers

    with subtest("an internet-facing service gets the security headers"):
        response = headers_of("public.example.test")
        for expected in [
            "x-frame-options: sameorigin",
            "x-content-type-options: nosniff",
            "referrer-policy: strict-origin-when-cross-origin",
            "strict-transport-security:",
        ]:
            assert expected in response, f"{expected!r} missing from:\n{response}"

    with subtest("a LAN-only service does not get them"):
        # Not pedantry: localOnly selects between two branches of mkProxyHost,
        # so a service silently flipping branch shows up as headers appearing
        # or disappearing rather than as anything failing outright.
        response = headers_of("internal.example.test")
        assert "x-frame-options" not in response, response

    with subtest("a header the service sets itself is neither replaced nor doubled"):
        response = machine.succeed(
            curl("public.example.test", "-o /dev/null -D -", "/strict")
        ).lower()
        assert response.count("x-frame-options") == 1, response
        assert "x-frame-options: deny" in response, response

    # The tunnel path (ADR 0016). cloudflared cannot run here, but all Caddy
    # sees of it is a connection from loopback carrying Cf-Connecting-Ip, so
    # that is what these requests are. Addresses are from the documentation
    # ranges, and each subtest has its own so that no budget carries over.
    def visitor(ip, host="public.example.test", args="", path="/"):
        return curl(host, f"-H 'Cf-Connecting-Ip: {ip}' {args}", path, "127.0.0.1")

    # Status codes of n requests, as a list. One curl process with a globbed
    # URL, since hundreds of separate handshakes would outlast the window.
    def statuses(ip, n, host="public.example.test", args="", path="/"):
        return machine.succeed(
            visitor(ip, host, f"-o /dev/null -w '%{{http_code}}\\n' {args}", f"{path}?n=[1-{n}]")
        ).split()

    with subtest("the service sees the visitor's address, not the tunnel's"):
        headers = json.loads(machine.succeed(visitor("203.0.113.1", args="-f")))["headers"]
        assert headers["x-forwarded-for"] == "203.0.113.1", headers
        assert headers["x-real-ip"] == "203.0.113.1", headers

    with subtest("a visitor is limited, on its own budget and per service"):
        codes = statuses("203.0.113.2", 310)
        assert codes.count("200") == 300, codes
        assert codes.count("429") == 10, codes
        machine.succeed(visitor("203.0.113.3", args="-f"))
        machine.succeed(visitor("203.0.113.2", "other.example.test", "-f"))

    with subtest("a refused visitor is named in the log"):
        machine.wait_until_succeeds(
            "journalctl -u caddy -o cat | grep 'rate limit exceeded' | grep -F 203.0.113.2",
            timeout=30,
        )

    with subtest("password guessing hits a far lower limit"):
        codes = statuses("203.0.113.4", 25, args="-X POST", path="/login")
        assert codes.count("200") == 20, codes
        assert codes.count("429") == 5, codes
        # A trailing slash is the same login to the service, so to the limit.
        assert statuses("203.0.113.4", 1, args="-X POST", path="/login/") == ["429"]
        # The rest of the service still answers, and so does the login page.
        machine.succeed(visitor("203.0.113.4", args="-f"))
        machine.succeed(visitor("203.0.113.4", args="-f", path="/login"))

    with subtest("an IPv6 visitor cannot escape a limit by changing network"):
        # Each request comes from a different /64 of one /56.
        codes = [
            machine.succeed(
                visitor(
                    f"2001:db8:0:{n:x}::1",
                    args="-X POST -o /dev/null -w '%{http_code}'",
                    path="/login",
                )
            )
            for n in range(1, 26)
        ]
        assert codes.count("200") == 20, codes
        assert codes.count("429") == 5, codes
        # The next network is another visitor.
        machine.succeed(visitor("2001:db8:0:100::1", args="-f -X POST", path="/login"))

    with subtest("a flood that restarts caddy cannot keep it down"):
        limit = machine.succeed("systemctl show caddy -P StartLimitIntervalUSec").strip()
        assert limit == "0", limit

    with subtest("a refused route is refused to the internet only"):
        code = "-o /dev/null -w '%{http_code}'"
        basic = f"{code} -H 'Authorization: basic dTpw'"
        assert machine.succeed(visitor("203.0.113.7", args=basic, path="/v1/me")) == "403"
        # Neither the rest of the API nor the rest of the service is affected.
        assert machine.succeed(visitor("203.0.113.7", args=code, path="/v1/me")) == "200"
        assert machine.succeed(visitor("203.0.113.7", args=basic)) == "200"
        assert machine.succeed(curl("public.example.test", basic, "/v1/me")) == "200"

    with subtest("a LAN client is not limited"):
        codes = machine.succeed(
            curl("public.example.test", "-o /dev/null -w '%{http_code}\\n'", "/?n=[1-310]")
        ).split()
        assert set(codes) == {"200"}, codes

    with subtest("a LAN-only service refuses a visitor from the internet"):
        # The tunnel has no route to one. If it ever gets one, loopback must
        # not be what lets the visitor in.
        code = machine.succeed(
            visitor("203.0.113.5", "internal.example.test", "-o /dev/null -w '%{http_code}'")
        )
        assert code == "403", code

    with subtest("a tunnel request that names no visitor is not local"):
        # What arrives if Cloudflare ever stops sending the header.
        code = machine.succeed(
            curl("internal.example.test", "-o /dev/null -w '%{http_code}'", address="127.0.0.1")
        )
        assert code == "403", code
        codes = machine.succeed(
            curl(
                "public.example.test",
                "-o /dev/null -w '%{http_code}\\n'",
                "/?n=[1-310]",
                "127.0.0.1",
            )
        ).split()
        assert codes.count("429") == 10, codes

    with subtest("only loopback may name the visitor"):
        # From the LAN the header is a client's claim. If it were believed,
        # this service would see 203.0.113.6.
        body = json.loads(machine.succeed(
            curl("public.example.test", "-f -H 'Cf-Connecting-Ip: 203.0.113.6'")
        ))
        assert body["headers"]["x-forwarded-for"] == LAN, body

    with subtest("a response the service left uncompressed is compressed"):
        response = machine.succeed(
            curl(
                "public.example.test",
                "-f -o /dev/null -D - -H 'Accept-Encoding: gzip'",
                "/?" + "x" * 1000,
            )
        ).lower()
        assert "content-encoding: gzip" in response, response

    with subtest("an unconfigured host is not routed anywhere"):
        machine.fail(curl("nothing-here.example.test", "-f"))
  '';
}
