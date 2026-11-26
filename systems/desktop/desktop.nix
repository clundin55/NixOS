# This contains configuration settings for beefier / non-battery systems.
{ config, lib, pkgs, ... }:

{
  imports = [
    ./hardware-configuration.nix
  ];

  boot.loader.systemd-boot.enable = true;
  boot.loader.systemd-boot.configurationLimit = 20;
  boot.loader.efi.canTouchEfiVariables = true;

  # Tracking the latest kernel to chase amdgpu DC fixes for DP MST+DSC
  # tiled-display bring-up (Dell U3224KB 6K black-screen bug).
  boot.kernelPackages = pkgs.linuxPackages_latest;

  boot.kernelParams = [
    # Bit 0x400 enables HDMI 2.1 FRL, new in Linux 7.2 and off by default
    # until VRR-over-FRL lands. Without it amdgpu caps HDMI at the 600 MHz
    # TMDS ceiling and filters out every mode in the U3224KB's DisplayID
    # block, including 6144x3456@60 (1392.91 MHz). FRL 48G carries that
    # uncompressed at 8bpc (33.4 of 42.7 Gbps), so it sidesteps the DP
    # MST+DSC tiling path entirely. 0x2 is the driver default -- OR it in
    # rather than passing 0x400 alone, which would clear it.
    "amdgpu.dcfeaturemask=0x402"
  ];

  boot.binfmt.emulatedSystems = [ "aarch64-linux" ];
  networking.hostName = "loki";
  networking.networkmanager.enable = true;
  # loki streams games over Wi-Fi; power saving adds latency spikes.
  networking.networkmanager.wifi.powersave = false;

  # Moonshine creates virtual input devices through /dev/uinput and /dev/uhid.
  # Those are root:input, and the udev ACL only covers the active seat user.
  # When streaming headless (sddm greeter on seat0, nobody logged in), carl
  # isn't that user and Moonlight input gets EACCES, so grant it through the group.
  # kvm owns /dev/udmabuf; without it longshot falls back to host-pointer GPU
  # imports, which stall submissions on AMD (~10-20 fps instead of full speed).
  users.users.carl.extraGroups = [ "input" "kvm" ];

  # SDDM's Wayland greeter dies when HDMI-A-1 disconnects (monitor off or on
  # another input): with no outputs it configures a 0x0 fullscreen surface,
  # weston kills it with a protocol error, and SDDM never relaunches it,
  # leaving a bare console. A text greeter on the VT doesn't care about
  # outputs, and niri itself handles monitors coming and going.
  services.displayManager.sddm.enable = lib.mkForce false;
  services.greetd = {
    enable = true;
    useTextGreeter = true;
    settings.default_session.command = lib.concatStringsSep " " [
      (lib.getExe pkgs.tuigreet)
      "--time"
      "--remember"
      "--remember-session"
      "--sessions ${config.services.displayManager.sessionData.desktops}/share/wayland-sessions"
    ];
  };

  services.moonshine = {
    enable = true;
    user = "carl";
    uid = 1000;
    openFirewall = true;
    settings = {
      application = [
        {
          title = "Steam";
          command = [
            "/run/current-system/sw/bin/steam"
            "steam://open/bigpicture"
          ];
        }
        # Each app runs in Moonshine's own headless compositor, not on the
        # physical niri session. Plain `niri` (not niri-session) runs nested
        # without touching the desktop's graphical-session.target.
        {
          title = "Niri Desktop";
          command = [ "/run/current-system/sw/bin/niri" ];
        }
        {
          title = "Terminal";
          command = [ "/run/current-system/sw/bin/alacritty" ];
        }
      ];
    };
  };

  environment.systemPackages = with pkgs; [
    nvtopPackages.amd
    gdb
    clang
    go
    gopls
    ccls
    gnumake
  ];

  services.openssh.enable = true;
  services.openssh.settings.PasswordAuthentication = false;
  services.openssh.settings.X11Forwarding = true;

  nixpkgs.config.allowUnfree = true;
  nixpkgs.config.rocmSupport = true;
  services.ollama = {
    enable = true;
    rocmOverrideGfx = "10.3.0";
    package = pkgs.ollama-rocm;
    environmentVariables = {
      HSA_OVERRIDE_GFX_VERSION = "11.0.2";
    };
  };

  services.desktopManager.plasma6.enable = false;
  services.flatpak.enable = true;

  age.secrets.namecheap = {
    file = ../../secrets/namecheap-api.age;
    mode = "400";
    owner = "acme";
    group = "acme";
  };

  security.acme = {
    acceptTerms = true;
    defaults.email = "carllundin55@gmail.com";
    certs."clundin.dev" = {
      dnsProvider = "namecheap";
      extraDomainNames = [ "*.clundin.dev" ];
      environmentFile = "${pkgs.writeText "namecheap-creds" ''
        NAMECHEAP_API_KEY_FILE=${config.age.secrets.namecheap.path}
        NAMECHEAP_API_USER=clundin55
      ''}";
    };
  };

  systemd.services.rsync-certs = {
    path = [ pkgs.openssh ];
    script = ''
      #!${pkgs.bash}/bin/bash
      ${pkgs.rsync}/bin/rsync /var/lib/acme/clundin.dev/key.pem odin:home-cluster/key.pem
      ${pkgs.rsync}/bin/rsync /var/lib/acme/clundin.dev/full.pem odin:home-cluster/cert.pem
    '';
    serviceConfig = {
      Type = "oneshot";
      User = "carl";
    };
    after = [ "acme-clundin.dev.service" ];
    wants = [ "acme-clundin.dev.service" ];
  };

  hardware.amdgpu.opencl.enable = true;
  hardware.graphics.enable = true;
  hardware.graphics.enable32Bit = true;
  hardware.bluetooth.enable = false;
  services.blueman.enable = false;

  virtualisation.docker = {
    enable = true;
    rootless = {
      enable = true;
      setSocketVariable = true;
    };
  };

  # Bridge networking for microvms
  systemd.network.enable = true;
  systemd.network.netdevs."10-microvm-br" = {
    netdevConfig = {
      Kind = "bridge";
      Name = "microvm-br";
    };
  };
  systemd.network.networks."10-microvm-br" = {
    matchConfig.Name = "microvm-br";
    networkConfig.Address = "10.0.100.1/24";
  };
  systemd.network.networks."10-vm-claude" = {
    matchConfig.Name = "vm-claude";
    networkConfig.Bridge = "microvm-br";
  };
  # Keep NetworkManager from managing the bridge and TAP
  networking.networkmanager.unmanaged = [ "microvm-br" "vm-claude" ];

  # NAT so the VM can reach the internet
  networking.nat.enable = true;
  networking.nat.internalInterfaces = [ "microvm-br" ];
  networking.nat.externalInterface = "wlp14s0";
  boot.kernel.sysctl."net.ipv4.ip_forward" = 1;
}
