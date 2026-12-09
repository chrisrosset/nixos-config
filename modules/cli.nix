# Command line utilities that should be present on all systems.

{ pkgs, ... }:
{
  programs.fuse.enable = true;

  environment.systemPackages = with pkgs; [
    bat
    coreutils
    curl
    direnv
    dnsutils
    fdupes
    file
    fswatch
    git
    gnumake
    hdparm
    htop
    inotify-tools
    iotop
    iperf
    iperf3
    jq
    killall
    mosh
    ms-sys
    ncdu
    nmap
    parallel
    parted
    pv
    python3
    qrencode
    ripgrep
    rsync
    smartmontools
    sshfs
    strace
    tcpdump
    tokei
    tmux
    tree
    unar
    unzip
    vim
    w3m
    wget
    which
  ];
}
