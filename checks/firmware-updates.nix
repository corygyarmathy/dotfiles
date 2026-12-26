# checks/firmware-updates.nix
#
# The firmware units, run as the servers run them: the packaged fwupdmgr with
# its real arguments, against fwupd's own fake device and local metadata. An
# option this fwupd does not have, or a changed exit code, fails here.
#
# The fake device can take an update at once, refuse it, or stage it for a
# reboot and then not have it afterwards, which is what a failed BIOS update
# looks like.
#
# What fwupd reports for a drive and for a BIOS comes from its real plugins: a
# recording of a Samsung SSD that fwupd ships for its own tests, and a made-up
# table of the machine's firmware (the ESRT). Neither can be written to, so
# "not installed" is proven on the fake device, and these prove which side of
# the line each kind falls on.
let
  # Metadata for devices fwupd's own test remote does not cover. The files it
  # names do not exist: nothing here should ever fetch them, except the BIOS.
  metadata =
    pkgs: components:
    pkgs.writeText "firmware.xml" ''
      <?xml version="1.0" encoding="UTF-8"?>
      <components version="0.9" origin="lvfs">
      ${pkgs.lib.concatMapStrings (c: ''
        <component type="firmware">
          <id>test.${c.name}</id>
          <name>${c.name}</name>
          <summary>${c.name}</summary>
          <developer_name>Test</developer_name>
          <provides><firmware type="flashed">${c.guid}</firmware></provides>
          <custom><value key="LVFS::UpdateProtocol">${c.protocol}</value></custom>
          <releases>
            <release version="${c.version}" timestamp="1700000000">
              <location>./${c.name}.cab</location>
              <checksum filename="${c.name}.cab" target="container" type="sha1">${
                c.sha1 or (builtins.hashString "sha1" c.name)
              }</checksum>
            </release>
          </releases>
        </component>
      '') components}
      </components>
    '';

  ssd = {
    name = "ssd";
    guid = "e0518d76-10bc-5c2d-9693-ee18a7e91881";
    version = "SVT99B6Q";
    protocol = "org.t13.ata";
  };
  # A capsule like the BIOS, for some other part of the machine.
  otherCapsule = {
    name = "other-capsule";
    guid = "671d19d0-d43c-4852-98d9-1ce16f9967e4";
    version = "3090287970";
    protocol = "org.uefi.capsule";
  };
  bios = {
    name = "bios";
    guid = "ddc0ee61-e7f0-4e7d-acc5-c070a398838e";
    version = "65600";
    protocol = "org.uefi.capsule";
  };
  # A part of the fake webcam, updated from the same file as the webcam.
  webcamModule = {
    name = "webcam-module";
    guid = "7fddead7-12b5-4fb9-9fa0-6d30305df755";
    version = "2";
    protocol = "com.acme";
    sha1 = "fc0aabcf98bf3546c91270f2941f0acd0395dd79";
  };
in
{
  name = "firmware-updates";

  nodes =
    let
      common =
        { lib, pkgs, ... }:
        {
          imports = [
            ../modules/nixos/firmware-updates.nix
            ../modules/services/ntfy.nix
            ../modules/services/monitoring/monitoring.nix
            { options.cg.service.reverse-proxy.enable = lib.mkOption { default = true; }; }
            (import ./stub-secrets.nix { })
          ];

          cg.firmware-updates.enable = true;
          cg.service.ntfy.enable = true;
          cg.service.monitoring.alertmanager.ntfy.baseUrl = "http://127.0.0.1:2586";
          # ntfy mints the token, so it only exists once the machine is running.
          sops.secrets."monitoring/ntfy/alerts-token".path = lib.mkForce "/var/lib/ntfy-token";

          system.autoUpgrade.rebootWindow = {
            lower = "04:00";
            upper = "05:00";
          };

          services.fwupd.daemonSettings.TestDevices = true;
          environment.etc."fwupd/remotes.d/more.conf".text = ''
            [fwupd Remote]
            Enabled=true
            Title=More devices
            MetadataURI=file:///var/lib/firmware.xml
          '';
          # A copy, for the test to replace.
          systemd.tmpfiles.rules = [
            "C /var/lib/firmware.xml 0644 root root - ${
              metadata pkgs [
                ssd
                otherCapsule
              ]
            }"
          ];

          # The test starts the units itself.
          systemd.timers.firmware-check.wantedBy = lib.mkForce [ ];
          systemd.timers.firmware-install.wantedBy = lib.mkForce [ ];
          systemd.timers.fwupd-refresh.wantedBy = lib.mkForce [ ];
        };
    in
    {
      reports = common;
      installs = { pkgs, ... }: {
        imports = [ common ];
        cg.firmware-updates.installOn = "Sat";
        # Stands in for the BIOS, as the one device here that can be written.
        cg.firmware-updates.automatic = [
          {
            Plugin = "test";
            Name = "Integrated Webcam™";
          }
        ];
        environment.systemPackages = [ pkgs.sqlite ];
      };
      # Installs, with the list the servers have, on a machine with a BIOS.
      server =
        { config, pkgs, ... }:
        {
          imports = [ common ];
          cg.firmware-updates.installOn = "Sat";
          systemd.services.fwupd.environment = {
            FWUPD_SYSFSFWDIR = "${pkgs.runCommand "firmware-table" { } ''
              cp -r --no-preserve=mode ${config.services.fwupd.package.src}/plugins/uefi-capsule/tests $out
              mkdir -p $out/efi/efivars
            ''}";
            FWUPD_UEFI_TEST = "1";
            FWUPD_UEFI_ESP_PATH = "/boot";
          };
          systemd.tmpfiles.rules = [ "d /boot" ];
        };
    };

  testScript = { nodes, ... }: ''
    import json

    DEVICE = "08d460be0f1f9f128413f816022a6439e0078018"

    def prepare(node):
        node.wait_for_unit("ntfy-sh.service")
        node.wait_for_open_port(2586)
        node.succeed(
            "NTFY_PASSWORD=test-password sudo -E -u ntfy-sh "
            "ntfy user add --role=admin cory --config /etc/ntfy/server.yml"
        )
        node.succeed(
            "sudo -u ntfy-sh ntfy token add cory --config /etc/ntfy/server.yml 2>&1 "
            "| grep -o 'tk_[a-z0-9]*' | head -n1 | tr -d '\\n' > /var/lib/ntfy-token"
        )
        node.succeed("test -s /var/lib/ntfy-token")

    def messages(node):
        out = node.succeed(
            "curl -sf -u cory:test-password 'http://127.0.0.1:2586/alerts/json?poll=1&since=all'"
        )
        return [json.loads(line) for line in out.splitlines()]

    def fwupdmgr(command, node=installs):
        # On a terminal it stops to ask questions.
        node.succeed(f"fwupdmgr {command} --json < /dev/null")

    def version(node):
        devices = json.loads(node.succeed("fwupdmgr get-devices --json"))["Devices"]
        return next(d["Version"] for d in devices if d["DeviceId"] == DEVICE)

    def connect_ssd(node):
        # Gone again once fwupd restarts.
        fwupdmgr("emulation-load ${nodes.server.services.fwupd.package.installedTests}/share/installed-tests/fwupd/enumeration-data/samsung-ssd-870-evo-setup.json", node)

    def offer(node, metadata):
        node.succeed(f"cp {metadata} /var/lib/firmware.xml && systemctl restart fwupd.service")

    def announced(node):
        # The newest message, as {device name: what it says about it}.
        lines = messages(node)[-1]["message"].splitlines()
        return dict(line.split(": ", 1) for line in lines)

    def journal(node, unit):
        return node.succeed(f"journalctl -b -u {unit} --no-pager")

    start_all()
    prepare(reports)
    prepare(installs)
    prepare(server)

    with subtest("a host that only reports has no way to install"):
        reports.fail("systemctl cat firmware-install.service")

    with subtest("an available update is announced once"):
        reports.succeed("systemctl start firmware-check.service")
        sent = messages(reports)
        assert len(sent) == 1, sent
        assert "1.2.2 -> 1.2.4" in sent[0]["message"], sent
        assert "needs a person" in sent[0]["message"], sent
        assert "by itself" not in sent[0]["message"], sent

        reports.succeed("systemctl start firmware-check.service")
        assert len(messages(reports)) == 1
        assert version(reports) == "1.2.2"

    with subtest("an announcement that did not get through is sent the next time"):
        reports.succeed("rm -r /var/lib/firmware-updates/* && systemctl stop ntfy-sh.service")
        reports.fail("systemctl start firmware-check.service")
        reports.succeed("systemctl start ntfy-sh.service")
        reports.wait_for_open_port(2586)
        reports.succeed("systemctl start firmware-check.service")
        assert len(messages(reports)) == 2

    with subtest("fwupd not answering fails the check"):
        # Masking the unit is not enough: D-Bus starts the daemon by itself.
        daemon = reports.succeed("systemctl show -P ExecStart fwupd.service | grep -o 'path=[^ ]*' | cut -d= -f2").strip()
        reports.succeed("systemctl stop fwupd.service")
        reports.succeed(f"mount --bind $(readlink -f $(which false)) {daemon}")
        reports.fail("systemctl start firmware-check.service")
        reports.succeed(f"umount {daemon}")

    with subtest("only updates that need a person: announced, and nothing to install"):
        connect_ssd(server)
        server.succeed("systemctl start firmware-check.service")
        said = announced(server)
        for name in ["SSD 870 EVO 2TB", "UEFI Device Firmware", "Integrated Webcam™"]:
            assert "needs a person" in said[name], said
        assert "by itself" not in messages(server)[-1]["message"], said

        server.succeed("systemctl start firmware-install.service")
        assert version(server) == "1.2.2"
        server.fail("test -e /run/systemd/shutdown/scheduled")

    with subtest("an update a person has staged is left for them to finish"):
        fwupdmgr("modify-config test NeedsReboot true", server)
        fwupdmgr(f"update {DEVICE} --assume-yes --no-reboot-check", server)
        fwupdmgr("check-reboot-needed", server)
        server.succeed("systemctl start firmware-install.service")
        server.fail("test -e /run/systemd/shutdown/scheduled")

    with subtest("the BIOS is what installs by itself"):
        offer(server, "${
          metadata nodes.server.nixpkgs.pkgs [
            ssd
            otherCapsule
            bios
          ]
        }")
        connect_ssd(server)
        server.succeed("systemctl start firmware-check.service")
        said = announced(server)
        assert list(said) == ["System Firmware"], said
        assert "installs by itself" in said["System Firmware"], said
        assert "Sat 04:00" in said["System Firmware"], said

        # As far as this goes without real firmware: it asks for that one file.
        server.fail("systemctl start firmware-install.service")
        log = journal(server, "firmware-install.service")
        assert "bios.cab" in log, log
        assert "ssd.cab" not in log and "other-capsule.cab" not in log, log

    with subtest("an update that would also change a device not on the list needs a person"):
        # Not modify-config: fwupd forgets that for a test device on a restart.
        installs.succeed("mkdir -p /var/etc/fwupd && printf '[test]\nCompositeChild=true\n' > /var/etc/fwupd/fwupd.conf")
        offer(installs, "${metadata nodes.server.nixpkgs.pkgs [ webcamModule ]}")
        installs.succeed("systemctl start firmware-check.service")
        said = announced(installs)
        assert "Integrated Webcam™ (Module1)" in said, said
        assert "needs a person" in said["Integrated Webcam™"], said
        installs.succeed("systemctl start firmware-install.service")
        assert version(installs) == "1.2.2"
        installs.succeed("rm /var/etc/fwupd/fwupd.conf")
        offer(installs, "${metadata nodes.server.nixpkgs.pkgs [ ssd ]}")

    with subtest("the installing host says which it installs, and when"):
        connect_ssd(installs)
        installs.succeed("systemctl start firmware-check.service")
        said = announced(installs)
        assert "installs by itself on Sat 04:00" in said["Integrated Webcam™"], said
        assert "needs a person" in said["SSD 870 EVO 2TB"], said

    with subtest("a refused update fails the unit, and is not tried again"):
        fwupdmgr("modify-config test WriteSupported false")
        installs.fail("systemctl start firmware-install.service")
        assert "device was not in supported mode" in journal(installs, "firmware-install.service")

        fwupdmgr("modify-config test WriteSupported true")
        installs.fail("systemctl start firmware-install.service")
        installs.fail("systemctl start firmware-check.service")
        assert "needs a person" in announced(installs)["Integrated Webcam™"], messages(installs)
        assert version(installs) == "1.2.2"

    with subtest("a failure stops counting once the device is gone"):
        # clear-results only takes a device that is there, so a drive that was
        # pulled after its update failed could never be cleared.
        installs.succeed("sed -i s/TestDevices=true/TestDevices=false/ /etc/fwupd/fwupd.conf")
        installs.succeed("systemctl restart fwupd.service")
        installs.succeed("systemctl start firmware-check.service")
        installs.succeed("sed -i s/TestDevices=false/TestDevices=true/ /etc/fwupd/fwupd.conf")
        installs.succeed("systemctl restart fwupd.service")
        installs.fail("systemctl start firmware-check.service")

    with subtest("once the failure is cleared it is tried again, and reboots to finish"):
        fwupdmgr(f"clear-results {DEVICE}")
        fwupdmgr("modify-config test NeedsReboot true")
        installs.succeed("systemctl start firmware-install.service")
        installs.succeed("test -e /run/systemd/shutdown/scheduled")
        installs.succeed("shutdown -c")

    with subtest("an update that is gone after the reboot is reported"):
        installs.succeed("systemctl start firmware-check.service")
        installs.shutdown()
        installs.start()
        installs.wait_for_open_port(2586)
        installs.fail("systemctl start firmware-check.service")
        assert "failed to run update on reboot" in journal(installs, "firmware-check.service")
        installs.fail("systemctl start firmware-install.service")

    with subtest("an update that needs no reboot does not cause one, and the drive is left alone"):
        connect_ssd(installs)
        fwupdmgr(f"clear-results {DEVICE}")
        fwupdmgr("modify-config test NeedsReboot false")
        installs.succeed("systemctl start firmware-install.service")
        assert version(installs) == "1.2.4"
        installs.fail("test -e /run/systemd/shutdown/scheduled")

    with subtest("nothing to install is not a failure"):
        installs.succeed("systemctl start firmware-install.service")
        installs.succeed("systemctl start firmware-check.service")

    with subtest("a failure stops counting once the device has the new version"):
        # A drive can take its new firmware only at the next power cycle. By
        # then fwupd has recorded a failure, and does not look again.
        installs.succeed("sqlite3 /var/lib/fwupd/pending.db 'UPDATE history SET update_state = 3'")
        assert '"UpdateState": 3' in installs.succeed("fwupdmgr get-history --json").replace('" :', '":')
        installs.succeed("systemctl start firmware-check.service")
  '';
}
