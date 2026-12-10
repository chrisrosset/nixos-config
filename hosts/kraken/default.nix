{ config, pkgs, ... }:
{
  imports =
    [
      ./hardware-configuration.nix
      ../../modules/base.nix
    ];

  roles.server = true;

  networking = rec {
    firewall.enable = true;
    hostName = "kraken";
  };

  services = {
    syncthing = {
      enable = true;
      key = "/root/syncthing/key.pem";
      cert = "/root/syncthing/cert.pem";
    };

  };

  time.timeZone = "UTC";

  # TODO: Revisit these overrides after nixpkgs updates; restore Fish when fixed.
  # Fish 4.9.3's chacha20 0.10.0 dependency executes SSE4.1 instructions in its
  # SSE2 backend, causing SIGILL on Kraken's AMD Turion II Neo N40L.
  # Fixed in chacha20 0.10.2: https://github.com/RustCrypto/stream-ciphers/pull/580
  # Check whether the channel's Fish includes that fix or a backport, then test
  # that package ON KRAKEN: `fish --no-config -c random` and an interactive
  # session that runs commands and saves history. If both work, remove BOTH
  # overrides below to restore the shared Fish defaults.
  programs.fish.enable = false;
  users.users.ctr.shell = pkgs.bashInteractive;

  system.stateVersion = "22.11";
}
