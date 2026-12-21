# Edit this configuration file to define what should be installed on
# your system.  Help is available in the configuration.nix(5) man page
# and in the NixOS manual (accessible by running ‘nixos-help’).

{ inputs, outputs, config, lib, pkgs, ... }:
let
  ifTheyExist = groups: builtins.filter (group: builtins.hasAttr group config.users.groups) groups;
  gst_plugins = (with pkgs.gst_all_1; [
  	gstreamer
  	gst-plugins-base
	gst-plugins-good
	gst-plugins-bad
	gst-plugins-ugly
	gst-libav
  ]);
in
{
  imports =
    [ # Include the results of the hardware scan.
      ./hardware-configuration.nix
      ./media.nix
      ./routing
      ./storage.nix
      ./backup.nix
    ];

  # Bootloader.
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;
  boot.tmp.useTmpfs = true;

  networking.hostName = "etheirys"; # Define your hostname.
  # networking.wireless.enable = true;  # Enables wireless support via wpa_supplicant.

  # Configure network proxy if necessary
  # networking.proxy.default = "http://user:password@proxy:port/";
  # networking.proxy.noProxy = "127.0.0.1,localhost,internal.domain";

  # Enable networking
  networking = {
  	networkmanager = {
  	  enable = true;
  	  wifi.backend = "iwd";
  	};
  	interfaces.enp1s0.wakeOnLan.enable = true;
  };

  # Set your time zone.
  time = {
  	timeZone = "America/New_York";
  	# hardwareClockInLocalTime = true;
  };

  # Select internationalisation properties.
  i18n.defaultLocale = "en_US.UTF-8";

  i18n.extraLocaleSettings = {
    LC_ADDRESS = "en_US.UTF-8";
    LC_IDENTIFICATION = "en_US.UTF-8";
    LC_MEASUREMENT = "en_US.UTF-8";
    LC_MONETARY = "en_US.UTF-8";
    LC_NAME = "en_US.UTF-8";
    LC_NUMERIC = "en_US.UTF-8";
    LC_PAPER = "en_US.UTF-8";
    LC_TELEPHONE = "en_US.UTF-8";
    LC_TIME = "en_US.UTF-8";
  };

  services = {
    power-profiles-daemon.enable = true;
    fwupd.enable = true;

    openssh = {
      enable = true;
      settings = {
      	X11Forwarding = true;
      	PasswordAuthentication = false;
      };
    };

    gnome.gnome-keyring.enable = true;
    gvfs.enable = true;
    fstrim.enable = true;

    apcupsd = {
      enable = true;
      configText = ''
        UPSTYPE usb
        NISIP 127.0.0.1
        ONBATTERYDELAY 6
        BATTERYLEVEL 10
        MINUTES 3
        TIMEOUT 0
        ANNOY 300
        ANNOYDELAY 60
        BEEPSTATE T
      '';
    };
  };

  systemd.services.power-profiles-daemon.wantedBy = [ "multi-user.target" ];

  hardware = {
  	graphics.extraPackages = with pkgs; [ vpl-gpu-rt ];
  	intel-gpu-tools.enable = true;
  };

  security.rtkit.enable = true;

  # Define a user account. Don't forget to set a password with ‘passwd’.
  users.users.elpis = {
    description = "elpis";
    isNormalUser = true;
    linger = true;
    extraGroups = [ 
      "networkmanager"
      "wheel"
      "video"
      "audio"
      "render"
      "input"
      "kvm"
    ] ++ ifTheyExist [
      "docker"
      "libvirtd"
      "plugdev"
      "jellyfin"
    ];
    shell = pkgs.zsh;
    packages = with pkgs; [
      home-manager
      mesa-demos
      vulkan-tools
      nvtopPackages.full
      rclone
      handbrake
      firefox
      (chromium.override { enableWideVine = true; })
      kitty
      ffmpeg-full
      libva-utils
      steam-run
      fastfetch
      zsh
      oh-my-zsh
      mission-center
      iwgtk
      fd
      btop
      killall
	  nix-index
	  pavucontrol
	  pulseaudio # Needed for pactl
	  remmina
	  filezilla
	  warpinator
	  gnome-disk-utility
	  gnome-system-monitor
	  libnotify
	  xeyes
	  corefonts
	  vista-fonts
      wol
	  zip
    ];
  };

  # Allow unfree packages
  nixpkgs.config.allowUnfree = true;

  nix = {
    settings = {
      auto-optimise-store = true;
      experimental-features = [ "nix-command" "flakes" ];
      #build-dir = "/var/tmp";
  	};
  	gc = {
  	  automatic = !(config.programs.nh.enable && config.programs.nh.clean.enable);
  	  dates = "weekly";
  	  options = "--delete-older-than 7d";
  	};
  };

  nixpkgs.config.input-fonts.acceptLicense = true;

  programs = {
    nh = {
      enable = true;
      flake = "/etc/nixos";
      clean = {    
        enable = true;
        extraArgs = "--keep-since 7d --keep 10";
      };
    };
	dconf.enable = true;
	seahorse.enable = true;
	ssh = {
	  enableAskPassword = true;
	  askPassword = pkgs.lib.mkForce "${pkgs.seahorse.out}/libexec/seahorse/ssh-askpass";
	};

    zsh.enable = true;
    virt-manager.enable = true;

    msmtp = {
      enable = true;
      accounts = {
      	default = {
      	  auth = true;
      	  tls = true;
      	  tls_starttls = false;
      	  from = "dom32400@gmail.com";
      	  host = "smtp.gmail.com";
      	  user = "dom32400";
      	  passwordeval = "cat /var/secrets/msmtp";
      	};
      };
    };
  };

  virtualisation = {
  	libvirtd.enable = true;
  	docker.enable = true;
  };

  # nixpkgs libvirtd always puts cloud-hypervisor in virtchd's PATH; 53.1 is
  # marked insecure (GHSA-v7p5-939x-236r) and I only use QEMU guests
  systemd.services.virtchd.path = lib.mkForce [ ];

  # List packages installed in system profile. To search, run:
  # $ nix search wget
  environment.systemPackages = with pkgs; [
  #  vim # Do not forget to add an editor to edit configuration.nix! The Nano editor is also installed by default.
    wget
    git
    micro
    x11vnc
    wayvnc
    lsof
    file
    sshfs
    libarchive
    p7zip
    unzip
    duperemove
    xdotool
    ethtool
    wineWow64Packages.waylandFull
    winetricks
    pciutils
    libgcc
    bison
    flex
    OVMFFull
    python3
    distrobox
    waypipe
  ] ++ gst_plugins;

  #variables = {
  #	"GST_PLUGIN_SYSTEM_PATH_1_0" = lib.makeSearchPathOutput "lib" "lib/gstreamer-1.0" gst_plugins;
  #};

  #extraInit = "source ${config.users.users.elpis.home}/.nix-profile/etc/profile.d/hm-session-vars.sh";

  # Some programs need SUID wrappers, can be configured further or are
  # started in user sessions.
  # programs.mtr.enable = true;
  # programs.gnupg.agent = {
  #   enable = true;
  #   enableSSHSupport = true;
  # };

  networking.firewall = {
  	allowedTCPPorts = [
  	  80
  	  443
  	];
  };

  # This value determines the NixOS release from which the default
  # settings for stateful data, like file locations and database versions
  # on your system were taken. It‘s perfectly fine and recommended to leave
  # this value at the release version of the first install of this system.
  # Before changing this value read the documentation for this option
  # (e.g. man configuration.nix or on https://nixos.org/nixos/options.html).
  system.stateVersion = "26.05"; # Did you read the comment?
}
