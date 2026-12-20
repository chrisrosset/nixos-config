{ lib, mkSite, sshKeys }:

let
  hosts = import ../../data/hosts-166.nix;
  logging = import ../../data/logging.nix;
  common = mkSite {
    site = "166";
    inherit hosts;
    authorizedKeys = [ sshKeys.ctr.lemur sshKeys.ctr.ecolite ];
  };
  inherit (common) ipv4 mkReservation sharedManagement configurationOnlySteps attendedSysupgrade ntpServers;
  lan.domain = common.dnsmasq.domain;
  fqdn = host: "${host.hostname}.${lan.domain}";
  serviceAliases = [
    { name = "home-assistant-host"; host = hosts.ecolite; }
    { name = "mqtt-broker"; host = hosts.ecolite; }
    { name = "zigbee2mqtt-host"; host = hosts.ecolite; }
    { name = "zigbee-coordinator"; host = hosts.coordinator; }
  ];

  vlanInterface = id: {
    device = "br-lan.${toString id}";
    proto = "static";
    ipaddr = ipv4 { subnet = id; suffix = 1; };
    netmask = "255.255.255.0";
    ip6assign = "64";
  };
  vlanZone = name: {
    inherit name;
    network = [ name ];
    input = "REJECT";
    output = "ACCEPT";
    forward = "REJECT";
  };
  vlanClientRules = src: [
    { name = "Allow-${src}-DNS"; inherit src; proto = "tcp udp"; dest_port = "53"; target = "ACCEPT"; }
    { name = "Allow-${src}-DHCP"; inherit src; proto = "udp"; dest_port = "67"; family = "ipv4"; target = "ACCEPT"; }
    { name = "Allow-${src}-DHCPv6"; inherit src; proto = "udp"; dest_port = "547"; family = "ipv6"; target = "ACCEPT"; }
    {
      name = "Allow-${src}-ICMPv6";
      inherit src;
      proto = "icmp";
      family = "ipv6";
      icmp_type = [
        "router-solicitation" "neighbour-solicitation" "neighbour-advertisement"
        "destination-unreachable" "packet-too-big" "time-exceeded" "bad-header" "unknown-header-type"
      ];
      target = "ACCEPT";
    }
  ];

  # Shared clock and logging policy; hostnames, compatibility, and LEDs stay local.
  systemSettings = common.systemSettings // {
    log_remote = "1";
    log_ip = ipv4 logging.host;
    log_port = toString logging.ports.syslog;
    log_proto = "tcp";
    conloglevel = "8";
  };

  accessPoints = import ./access-points.nix {
    inherit
      lib
      hosts
      ipv4
      sharedManagement
      configurationOnlySteps
      attendedSysupgrade
      systemSettings
      ;
  };
in
{
  openwrt = accessPoints // {
    router = sharedManagement // {
      deploy = {
        host = ipv4 hosts.router;
        user = "root";
        rebootAllowance = 120;
        rollbackTimeout = 120;
      };
      deploySteps = configurationOnlySteps;

      # Share the AP management credentials while preserving service boot state.
      # The shared root password also controls LuCI through retained rpcd settings.
      # Retain UI, wake-on-LAN, and hardware defaults; declared UCI files replace
      # their entire contents, and undeclared/unretained UCI files are deleted.
      uci.retain = [
        "etherwake"
        "luci"
        "rpcd"
        "ubihealthd"
        "ubootenv"
        "ucitrack"
        "uhttpd"
      ];

      uci.settings = {
        attendedsysupgrade = attendedSysupgrade;

        network = {
          interface = {
            loopback = {
              device = "lo";
              proto = "static";
              ipaddr = "127.0.0.1";
              netmask = "255.0.0.0";
            };
            lan = {
              device = "br-lan.1";
              proto = "static";
              netmask = "255.255.255.0";
              ip6assign = "64";
              ip6hint = "0";
              ipaddr = ipv4 hosts.router;
            };
            guest = vlanInterface 10;
            lanonly = vlanInterface 20 // { ip6class = [ "local" ]; };
            wan = {
              proto = "dhcp";
              device = "wan";
              peerdns = "0";
              dns = [ "1.1.1.1" "8.8.8.8" ];
            };
            wan6 = {
              proto = "dhcpv6";
              device = "wan";
              reqaddress = "try";
              reqprefix = "auto";
              peerdns = "0";
              dns = [ "2606:4700:4700::1111" ];
            };
          };
          globals.globals = {
            ula_prefix = "fdb9:c400:c979::/48";
            # Preserve the DHCPv6 client identity generated during upgrade.
            dhcp_default_duid = "0004e55b3651c66f4ea3bf58b70b9eac74ba";
          };
          device = [
            {
              name = "br-lan";
              type = "bridge";
              ports = [ "lan1" "lan2" "lan3" "lan4" ];
            }
            {
              name = "wan";
              # Preserve the existing ISP-facing identity.
              macaddr = "5a:ef:68:0f:24:6c";
              ipv6 = "1";
            }
          ];
          # Only lan4 (switch port 8) carries the two tagged Wi-Fi networks.
          bridge-vlan = [
            { device = "br-lan"; vlan = "1"; ports = [ "lan1:u*" "lan2:u*" "lan3:u*" "lan4:u*" ]; }
            { device = "br-lan"; vlan = "10"; ports = [ "lan4:t" ]; }
            { device = "br-lan"; vlan = "20"; ports = [ "lan4:t" ]; }
          ];
        };

        firewall = {
          defaults = [
            {
              syn_flood = "1";
              input = "ACCEPT";
              output = "ACCEPT";
              forward = "REJECT";
            }
          ];
          zone = [
            {
              name = "lan";
              input = "ACCEPT";
              output = "ACCEPT";
              forward = "ACCEPT";
              network = [ "lan" ];
            }
            {
              name = "wan";
              input = "REJECT";
              output = "ACCEPT";
              forward = "REJECT";
              masq = "1";
              mtu_fix = "1";
              network = [ "wan" "wan6" ];
            }
            (vlanZone "guest")
            (vlanZone "lanonly")
          ];
          forwarding = [
            {
              src = "lan";
              dest = "wan";
            }
            { src = "lan"; dest = "lanonly"; }
            { src = "guest"; dest = "wan"; }
            { src = "lanonly"; dest = "lan"; }
          ];
          rule = [
            {
              name = "Block-LANOnly-Switch";
              src = "lanonly";
              dest = "lan";
              dest_ip = ipv4 hosts.switch;
              proto = "all";
              target = "REJECT";
            }
            {
              name = "Block-Switch-WAN";
              src = "lan";
              dest = "wan";
              src_mac = hosts.switch.mac;
              family = "any";
              proto = "all";
              target = "REJECT";
            }
          ] ++ common.wanRules {
            src_ip = "fc00::/6";
            dest_ip = "fc00::/6";
          } ++ vlanClientRules "guest" ++ vlanClientRules "lanonly";
        };

        # Unlike the APs, the router serves DHCPv4, DHCPv6, RA, and local DNS.
        dhcp = {
          dnsmasq = [
            (common.dnsmasq // {
              # Keep AAAA and other queries from returning public home-domain CNAMEs.
              local = "/${lan.domain}/home.rosset.pl/";
              address = [
                "/*.home.rosset.pl/${ipv4 hosts.ecolite}"
                "/use-application-dns.net/"
              ];
            })
          ];
          dhcp = lib.genAttrs [ "lan" "guest" "lanonly" ] common.dhcpServer;
          inherit (common) odhcpd;
          host = map mkReservation [
            hosts.morgoth
            hosts.ecolite
            hosts.switch
            hosts.apA
            hosts.apB
            hosts.coordinator
            hosts.bravia
            hosts.denon
            hosts.camera
          ];
          # Service aliases follow the named reservations' IPv4/IPv6 records.
          cname = map (alias: {
            cname = "${alias.name}.${lan.domain}";
            target = fqdn alias.host;
          }) serviceAliases;
        };

        system = {
          system = [
            (systemSettings // {
              hostname = hosts.router.hostname;
              compat_version = "1.1";
            })
          ];
          timeserver.ntp = {
            server = ntpServers;
            # Preserve the router's local NTP-server role; APs are clients only.
            enable_server = "1";
          };
          led = {
            led_wan = {
              name = "WAN";
              sysfs = "pca963x:caiman:white:wan";
              trigger = "netdev";
              mode = "link tx rx";
              dev = "wan";
            };
            led_usb1 = {
              name = "USB 1";
              sysfs = "pca963x:caiman:white:usb2";
              trigger = "usbport";
              port = [ "usb1-port1" ];
            };
            led_usb2 = {
              name = "USB 2";
              sysfs = "pca963x:caiman:white:usb3_1";
              trigger = "usbport";
              port = [ "usb2-port1" "usb3-port1" ];
            };
            led_usb2_ss = {
              name = "USB 2 SS";
              sysfs = "pca963x:caiman:white:usb3_2";
              trigger = "usbport";
              port = [ "usb3-port1" ];
            };
          };
        };

        # Preserve key-only SSH authentication, distinct from the AP policy.
        dropbear.dropbear = [
          {
            PasswordAuth = "off";
            Port = "22";
            RootPasswordAuth = "off";
          }
        ];

        # Keep only disabled radio identities; discard historical SSIDs and keys.
        wireless.wifi-device = {
          radio0 = {
            type = "mac80211";
            path = "soc/soc:pcie/pci0000:00/0000:00:01.0/0000:01:00.0";
            disabled = "1";
          };
          radio1 = {
            type = "mac80211";
            path = "soc/soc:pcie/pci0000:00/0000:00:02.0/0000:02:00.0";
            disabled = "1";
          };
        };
      };
    };
  };
}
