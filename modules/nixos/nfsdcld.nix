# modules/nixos/nfsdcld.nix
#
# Stops nfsdcld, which tracks the NFS server's clients, along with the server.
#
# Upstream leaves it running. Without a server its pipe is gone, and it retries
# the read in a busy loop, logging "cld_pipe_read_msg: pipe read failed: Broken
# pipe" hundreds of times a second until the server is back (nfs-utils 3.2.1).
# nfs-server already wants nfsdcld, so starting the server brings it back.
{ config, lib, ... }:
{
  config = lib.mkIf config.services.nfs.server.enable {
    # A drop-in, because the unit itself comes from nfs-utils.
    systemd.units."nfsdcld.service" = {
      overrideStrategy = "asDropin";
      text = ''
        [Unit]
        PartOf=nfs-server.service
      '';
    };
  };
}
