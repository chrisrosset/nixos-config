{ lib, mkSite, sshKeys }:

let
  hosts = import ../../data/hosts-39.nix;
  common = mkSite {
    site = "39";
    inherit hosts;
    authorizedKeys = [ sshKeys.ctr.lemur sshKeys.ctr.tiamat ];
  };
  routerIp = common.ipv4 hosts.router;
  domain = "39.home.arpa";
  switchLed = name: port_mask: {
    inherit name port_mask;
    sysfs = "green:${lib.toLower name}";
    trigger = "switch0";
  };
in
common.sharedManagement // {
  deploy = {
    host = routerIp;
    user = "root";
    rebootAllowance = 120;
    rollbackTimeout = 120;
  };
  deploySteps = common.configurationOnlySteps;
  uci.retain = [ "luci" "rpcd" "ubootenv" "uhttpd" ];

  uci.settings = {
    attendedsysupgrade = common.attendedSysupgrade;
    network = {
      interface = {
        loopback = {
          device = "lo";
          proto = "static";
          ipaddr = [ "127.0.0.1/8" ];
        };
        lan = {
          device = "br-lan";
          proto = "static";
          ipaddr = [ "${routerIp}/24" ];
          ip6assign = "60";
        };
        wan = { device = "eth0.2"; proto = "dhcp"; };
        wan6 = { device = "eth0.2"; proto = "dhcpv6"; };
      };
      globals.globals = {
        dhcp_default_duid = "00045d07064a86374eecb02555cd11d20047";
        ula_prefix = "fdc1:2147:78c3::/48";
      };
      device = [
        { name = "br-lan"; type = "bridge"; ports = [ "eth0.1" ]; }
        { name = "eth0.2"; macaddr = "84:16:f9:e8:93:31"; }
      ];
      # The WR1043ND v4 uses internal switch VLANs to separate LAN and WAN
      # on the CPU port. All four external LAN ports are untagged.
      switch = [
        { name = "switch0"; reset = "1"; enable_vlan = "1"; }
      ];
      switch_vlan = [
        { device = "switch0"; vlan = "1"; ports = "1 2 3 4 0t"; }
        { device = "switch0"; vlan = "2"; ports = "5 0t"; }
      ];
    };

    firewall = {
      defaults = [
        {
          syn_flood = "1";
          input = "REJECT";
          output = "ACCEPT";
          forward = "REJECT";
        }
      ];
      zone = [
        {
          name = "lan";
          network = [ "lan" ];
          input = "ACCEPT";
          output = "ACCEPT";
          forward = "ACCEPT";
        }
        {
          name = "wan";
          network = [ "wan" "wan6" ];
          input = "REJECT";
          output = "ACCEPT";
          forward = "DROP";
          masq = "1";
          mtu_fix = "1";
        }
      ];
      forwarding = [ { src = "lan"; dest = "wan"; } ];
      rule = common.wanRules { };
    };

    dhcp = {
      dnsmasq = [
        (common.dnsmasq // {
          inherit domain;
          local = "/${domain}/";
          boguspriv = "1";
          filterwin2k = "0";
          nonegcache = "0";
          cachesize = "1000";
          nonwildcard = "1";
          filter_aaaa = "0";
          filter_a = "0";
        })
      ];
      dhcp.lan = common.dhcpServer "lan" // {
        leasetime = "1h";
        # Tenda APs can answer DHCP while the router is rebooting.
        force = "1";
      };
      dhcp.wan = { interface = "wan"; ignore = "1"; };
      inherit (common) odhcpd;
      host = map common.mkReservation (lib.filter (host: host ? mac) (builtins.attrValues hosts));
    };

    system = {
      system = [ (common.systemSettings // { inherit (hosts.router) hostname; }) ];
      timeserver.ntp = {
        enabled = "1";
        enable_server = "0";
        server = common.ntpServers;
      };
      led = {
        led_wan = switchLed "WAN" "0x20";
        led_lan1 = switchLed "LAN1" "0x10";
        led_lan2 = switchLed "LAN2" "0x08";
        led_lan3 = switchLed "LAN3" "0x04";
        led_lan4 = switchLed "LAN4" "0x02";
      };
    };

    dropbear.dropbear.main = {
      enable = "1";
      PasswordAuth = "off";
      RootPasswordAuth = "off";
      Port = "22";
    };
    wireless.wifi-device.radio0 = {
      type = "mac80211";
      path = "platform/ahb/18100000.wmac";
      band = "2g";
      channel = "1";
      htmode = "HT20";
      disabled = "1";
    };
  };
}
