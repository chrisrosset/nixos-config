# nixos-config

NixOS configurations for the machines in `hosts/`, and Dewclaw configurations for the OpenWrt routers and access points in `openwrt/`.

Each host directory is an importable NixOS module:

- `default.nix` contains the host's intentional configuration.
- `hardware-configuration.nix` contains generated machine facts such as filesystems and boot-time kernel modules.
- Additional host-specific files, such as networking configuration, live beside those files.

Reusable configuration lives in `modules/`. Hardware that can move between hosts, such as a keyboard, belongs there rather than in a host's generated hardware configuration.

For example, a channel-based rebuild can use the current host's directory directly:

```console
sudo nixos-rebuild switch -I "nixos-config=./hosts/$(hostname)"
```

## OpenWrt devices

OpenWrt configuration is separate from the NixOS modules because the network
devices don't actually run Nix. Instead, I use [DewClaw](https://github.com/MakiseKurisu/dewclaw)
to expressing the setup in Nix. DewClaw compiles those into scripts which do
the actual setup.

Build the deployment scripts from the repository root on an `x86_64-linux` machine:

```console
nix-build ./openwrt
```

This creates the deployment scripts in `result/bin/`.

Both sites use the same SOPS-encrypted [secrets file](./openwrt/secrets.json):

- `wifi_password`: the existing shared Wi-Fi password, used only by the APs.
- `root_password_hash`: a shared SHA-512 crypt root password hash for both routers and both APs.

Site [166](./openwrt/166/) uses `deploy-router`, `deploy-gl-b3000-a` and
`deploy-gl-b3000-b`.

Site [39](./openwrt/39/router.nix) uses `deploy-router-39` for the wired-only
TL-WR1043ND v4. Its LAN is `10.39.0.0/24`, with gateway `10.39.0.1` and local
DNS domain `39.home.arpa` (e.g. `tiamat.39.home.arpa`). DHCP issues one-hour
leases from `.100` through `.249`. Add reservations with a hostname, suffix and
MAC in [`data/hosts-39.nix`](./data/hosts-39.nix).
SSH is key-only for the keys from `tiamat` and `lemur`.

For initial adoption, run `result/bin/deploy-router-39 --target 192.168.1.1`
from a trusted machine with access to both subnets. Arrange a second LAN address
such as `10.39.0.3/24` on that machine first and verify the router's SSH host key
at both addresses. Dewclaw connects to the old address but confirms the change
at `10.39.0.1`; loss of connectivity there triggers rollback.

Once `tiamat` is on `10.39.0.0/24` with gateway `10.39.0.1`, switch it to the
updated NixOS configuration. It advertises the reserved site prefix `10.39.0.0/16`
to Tailscale, matching `ecolite`'s role for site 166. Approve the route in the
Tailscale admin console unless it is auto-approved.

Set `DEWCLAW_SECRETS_FILE` to the encrypted file's path. The deploying user also needs access to the SOPS decryption key. Secrets are decrypted at deployment time, not embedded in Nix outputs. Do not commit plaintext credentials, decryption keys, or unencrypted router backups.

## Logging

```
NixOS servers (including ecolite)       Router + access points
  system logs + Docker logs*            Zigbee coordinator
             |                          Zigbee2MQTT (native syslog)
          journald                                 |
             |                                     |
    systemd-journal-upload                         |
             |                                     |
             | HTTP :9428                          | TCP/UDP syslog
             |                                     |
       +-----|--------------- ecolite -------------|-------+
       |     |                                     |       |
       |     v                                     v       |
       |  VictoriaLogs <--- HTTP/JSON --- Vector :1514     |
       |       ^                                           |
       |       |                                           |
       |     nginx                                         |
       +-------|-------------------------------------------+
               |
    https://logs.home.rosset.pl
           UI / query API

* Only containers using Docker's journald logging driver.
```
