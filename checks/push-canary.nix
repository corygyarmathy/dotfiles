# checks/push-canary.nix
#
# The push canary pings only when a message really made the round trip, and
# takes the public path to make it.
#
# /etc/hosts stands in for the fleet's resolver and gives an address nothing
# listens on; only the DoH stub gives the one that works. So any ping at all
# means the canary did not use the local answer.
{ pkgs, ... }:
let
  dohCert = pkgs.runCommand "doh-cert" { nativeBuildInputs = [ pkgs.openssl ]; } ''
    mkdir $out
    openssl req -x509 -newkey rsa:2048 -nodes -days 36500 -subj /CN=doh \
      -addext subjectAltName=IP:127.0.0.1 -keyout $out/key.pem -out $out/cert.pem
  '';

  # Answers every A query with 127.0.0.1 over HTTPS, and counts GETs on :8080.
  stubs = pkgs.writers.writePython3 "stubs" { doCheck = false; } ''
    import http.server
    import ssl
    import struct
    import threading


    class Doh(http.server.BaseHTTPRequestHandler):
        def do_POST(self):
            query = self.rfile.read(int(self.headers["Content-Length"]))
            end = query.index(b"\0", 12) + 5
            qtype = struct.unpack("!H", query[end - 4:end - 2])[0]
            answer = b""
            if qtype == 1:
                answer = b"\xc0\x0c" + struct.pack("!HHIH", 1, 1, 60, 4) + bytes([127, 0, 0, 1])
            header = query[:2] + struct.pack("!HHHHH", 0x8180, 1, bool(answer), 0, 0)
            body = header + query[12:end] + answer
            self.send_response(200)
            self.send_header("Content-Type", "application/dns-message")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)


    class Ping(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            with open("/run/pings", "a") as f:
                f.write(self.path + "\n")
            self.send_response(200)
            self.send_header("Content-Length", "0")
            self.end_headers()


    doh = http.server.ThreadingHTTPServer(("127.0.0.1", 443), Doh)
    tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    tls.load_cert_chain("${dohCert}/cert.pem", "${dohCert}/key.pem")
    doh.socket = tls.wrap_socket(doh.socket, server_side=True)
    threading.Thread(target=doh.serve_forever).start()
    http.server.ThreadingHTTPServer(("127.0.0.1", 8080), Ping).serve_forever()
  '';
in
{
  name = "push-canary";

  nodes.machine =
    { lib, ... }:
    {
      imports = [
        ../modules/services/ntfy.nix
        ../modules/services/monitoring/monitoring.nix
        ../modules/services/monitoring/push-canary.nix
        { options.cg.service.reverse-proxy.enable = lib.mkOption { default = true; }; }
        (import ./stub-secrets.nix {
          secrets."monitoring/heartbeat/push-canary-url" = "http://ping.test:8080/canary";
        })
      ];

      cg.service.ntfy.enable = true;
      cg.service.monitoring = {
        pushCanary = {
          enable = true;
          dohUrl = "https://127.0.0.1/dns-query";
        };
        alertmanager.ntfy.baseUrl = "http://ntfy.test:2586";
      };

      # ntfy mints the token, so it only exists once the machine is running.
      sops.secrets."monitoring/ntfy/alerts-token".path = lib.mkForce "/run/ntfy-token";

      # The test starts the canary itself, and counts what each run did.
      systemd.timers.push-canary.wantedBy = lib.mkForce [ ];

      networking.hosts."127.0.0.9" = [
        "ntfy.test"
        "ping.test"
      ];
      security.pki.certificateFiles = [ "${dohCert}/cert.pem" ];

      systemd.services.stubs = {
        wantedBy = [ "multi-user.target" ];
        serviceConfig.ExecStart = stubs;
      };
    };

  testScript = ''
    machine.wait_for_unit("ntfy-sh.service")
    machine.wait_for_open_port(2586)
    machine.wait_for_open_port(8080)
    machine.wait_for_open_port(443)
    machine.succeed(
        "NTFY_PASSWORD=test-password sudo -E -u ntfy-sh "
        "ntfy user add --role=admin cory --config /etc/ntfy/server.yml"
    )
    machine.succeed(
        "sudo -u ntfy-sh ntfy token add cory --config /etc/ntfy/server.yml 2>&1 "
        "| grep -o 'tk_[a-z0-9]*' | head -n1 | tr -d '\\n' > /run/good-token"
    )
    machine.succeed("test -s /run/good-token && cp /run/good-token /run/ntfy-token && touch /run/pings")

    def pings_after_run():
        # Never a failed unit, whatever happened: see the module's header.
        machine.succeed("systemctl start push-canary.service")
        return int(machine.succeed("wc -l < /run/pings"))

    with subtest("a completed round trip pings, over the public path"):
        machine.succeed("getent hosts ntfy.test | grep -q 127.0.0.9")
        assert pings_after_run() == 1
        machine.succeed("grep -qx /canary /run/pings")

    with subtest("a rejected token stops the pings"):
        machine.succeed("printf tk_wrong > /run/ntfy-token")
        assert pings_after_run() == 1
        machine.succeed("cp /run/good-token /run/ntfy-token")

    with subtest("ntfy being down stops the pings"):
        machine.succeed("systemctl stop ntfy-sh.service")
        assert pings_after_run() == 1

    with subtest("pings resume by themselves"):
        machine.succeed("systemctl start ntfy-sh.service")
        machine.wait_for_open_port(2586)
        assert pings_after_run() == 2

    with subtest("neither secret reaches the journal"):
        journal = machine.succeed("journalctl -u push-canary --no-pager")
        assert "not pinging" in journal, journal
        assert "tk_" not in journal and "ping.test" not in journal, journal
  '';
}
