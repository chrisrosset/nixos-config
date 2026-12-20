{ lib, pkgs, ... }:

let
  siteArgs = {
    inherit lib;
    mkSite = import ./common.nix { inherit lib pkgs; };
    sshKeys = import ../data/ssh-keys.nix;
  };
  home = import ./166/router.nix siteArgs;
in
{
  openwrt = home.openwrt // {
    router-39 = import ./39/router.nix siteArgs;
  };
}
