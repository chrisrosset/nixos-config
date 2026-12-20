{ lib, pkgs }:
{ site, hosts, authorizedKeys }:

let
  ipv4 = host: "10.${site}.${toString (host.subnet or 0)}.${toString host.suffix}";
  mkReservation = host: {
    name = host.hostname;
    ip = ipv4 host;
    inherit (host) mac;
    dns = "1";
  };
in
{
  inherit ipv4 mkReservation;

  systemSettings = {
    timezone = "EST5EDT,M3.2.0,M11.1.0";
    zonename = "America/New_York";
    log_size = "128";
    cronloglevel = "5";
    ttylogin = "0";
    urandom_seed = "0";
  };

  ntpServers = [
    "0.openwrt.pool.ntp.org"
    "1.openwrt.pool.ntp.org"
    "2.openwrt.pool.ntp.org"
    "3.openwrt.pool.ntp.org"
  ];

  # Configuration-only adoption: do not refresh feeds or reconcile packages.
  # These are internal Dewclaw options, so default.nix pins its revision.
  configurationOnlySteps = {
    distfeeds.apply = lib.mkForce ":";
    packages = {
      prepare = lib.mkForce "";
      copy = lib.mkForce "";
      apply = lib.mkForce ":";
    };
  };

  # Keep firmware upgrades manual; rebuild images with installed packages.
  # Automatic search is only a UI check, not automatic installation.
  attendedSysupgrade = {
    server.server.url = "https://sysupgrade.openwrt.org";
    client.client = {
      upgrade_packages = "1";
      # Explicitly decline Status/Overview checks to suppress the prompt.
      login_check_for_upgrades = "0";
      auto_search = "0";
      advanced_mode = "0";
    };
    owut.owut = { };
  };

  sharedManagement = {
    assertions = [
      {
        assertion = builtins.all (
          host: builtins.isInt host.suffix && host.suffix >= 1 && host.suffix <= 254
        ) (builtins.attrValues hosts);
        message = "Site ${site} host suffixes must be integers from 1 to 254.";
      }
      {
        assertion =
          let
            names = map (host: host.hostname) (builtins.attrValues hosts);
            suffixes = map (host: host.suffix) (builtins.attrValues hosts);
          in
          builtins.length (lib.unique names) == builtins.length names
          && builtins.length (lib.unique suffixes) == builtins.length suffixes;
        message = "Site ${site} hostnames and IPv4 suffixes must be unique.";
      }
    ];

    # Replaces the entire file: include every required public key here.
    etc."dropbear/authorized_keys".text = lib.concatStringsSep "\n" authorizedKeys + "\n";

    # All devices share this password; SSH policy stays per-device.
    # Generate locally with `openssl passwd -6`; encrypt the complete $6$ hash.
    users.root.hashedPasswordSecret = "root_password_hash";

    # Decrypt the shared secrets file only at deployment time; Wi-Fi is AP-only.
    # The deploying user needs the SOPS key; plaintext must not enter Git/store.
    # Validate the hash before any device changes, rather than pass null to Dewclaw.
    secretsCommand = lib.getExe (
      pkgs.writeShellApplication {
        name = "openwrt-ap-secrets";
        runtimeInputs = [ pkgs.sops pkgs.jq ];
        text = ''
          : "''${DEWCLAW_SECRETS_FILE:?Set DEWCLAW_SECRETS_FILE to the encrypted SOPS file}"
          secrets=$(sops --decrypt --output-type json "$DEWCLAW_SECRETS_FILE")
          if ! printf '%s' "$secrets" | jq --exit-status '
            .root_password_hash |
            if type == "string" then
              test("^\\$6\\$(rounds=[0-9]+\\$)?[./A-Za-z0-9]{1,16}\\$[./A-Za-z0-9]{86}$")
            else
              false
            end
          ' >/dev/null; then
            echo "root_password_hash must contain a SHA-512 crypt password hash" >&2
            exit 1
          fi
          printf '%s\n' "$secrets"
        '';
      }
    );
  };

  wanRules = dhcpv6Restrictions: [
    {
      name = "Allow-DHCP-Renew";
      src = "wan";
      proto = "udp";
      dest_port = "68";
      target = "ACCEPT";
      family = "ipv4";
    }
    {
      name = "Allow-Ping";
      src = "wan";
      proto = "icmp";
      icmp_type = "echo-request";
      family = "ipv4";
      target = "ACCEPT";
    }
    {
      name = "Allow-IGMP";
      src = "wan";
      proto = "igmp";
      family = "ipv4";
      target = "ACCEPT";
    }
    ({
      name = "Allow-DHCPv6";
      src = "wan";
      proto = "udp";
      dest_port = "546";
      family = "ipv6";
      target = "ACCEPT";
    } // dhcpv6Restrictions)
    {
      name = "Allow-MLD";
      src = "wan";
      proto = "icmp";
      src_ip = "fe80::/10";
      icmp_type = [ "130/0" "131/0" "132/0" "143/0" ];
      family = "ipv6";
      target = "ACCEPT";
    }
    {
      name = "Allow-ICMPv6-Input";
      src = "wan";
      proto = "icmp";
      icmp_type = [
        "echo-request"
        "echo-reply"
        "destination-unreachable"
        "packet-too-big"
        "time-exceeded"
        "bad-header"
        "unknown-header-type"
        "router-solicitation"
        "neighbour-solicitation"
        "router-advertisement"
        "neighbour-advertisement"
      ];
      limit = "1000/sec";
      family = "ipv6";
      target = "ACCEPT";
    }
    {
      name = "Allow-ICMPv6-Forward";
      src = "wan";
      dest = "*";
      proto = "icmp";
      icmp_type = [
        "echo-request"
        "echo-reply"
        "destination-unreachable"
        "packet-too-big"
        "time-exceeded"
        "bad-header"
        "unknown-header-type"
      ];
      limit = "1000/sec";
      family = "ipv6";
      target = "ACCEPT";
    }
    {
      name = "Allow-IPSec-ESP";
      src = "wan";
      dest = "lan";
      proto = "esp";
      target = "ACCEPT";
    }
    {
      name = "Allow-ISAKMP";
      src = "wan";
      dest = "lan";
      dest_port = "500";
      proto = "udp";
      target = "ACCEPT";
    }
  ];

  dnsmasq = {
    domainneeded = "1";
    localise_queries = "1";
    rebind_protection = "1";
    rebind_localhost = "1";
    domain = "lan";
    expandhosts = "1";
    authoritative = "1";
    readethers = "1";
    leasefile = "/tmp/dhcp.leases";
    resolvfile = "/tmp/resolv.conf.d/resolv.conf.auto";
    localservice = "1";
    ednspacket_max = "1232";
  };

  dhcpServer = interface: {
    inherit interface;
    start = "100";
    limit = "150";
    leasetime = "12h";
    dhcpv4 = "server";
    dhcpv6 = "server";
    ra = "server";
    ra_slaac = "1";
    ra_flags = [ "managed-config" "other-config" ];
  };

  odhcpd.odhcpd = {
    maindhcp = "0";
    leasefile = "/tmp/odhcpd.leases";
    leasetrigger = "/usr/sbin/odhcpd-update";
    loglevel = "4";
    hostsdir = "/tmp/hosts";
    piodir = "/tmp/odhcpd-piodir";
  };
}
