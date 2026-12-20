final: prev: let
  #handbrakeNixpkgs = import (prev.fetchFromGitHub {
  #  owner = "NixOS";
  #  repo = "nixpkgs";
  #  rev = "00c33702baa387c313bcfa919ef1c9565ec45c20"; # https://github.com/NixOS/nixpkgs/pull/541043/changes
  #  hash = "sha256-eUMGcLcT4qk0lMexokWJjKJbw+wwrNQ6y46TArgN89Y=";
  #}) {
  #  inherit (prev) system config;
  #};
in {
  #handbrake = handbrakeNixpkgs.handbrake;

  # nixpkgs backports circular scroll support onto the sway 1.12 release, but sway-git
  # already has it, so the patch fails to apply. Drop once nixpkgs removes it.
  sway-unwrapped = prev.sway-unwrapped.overrideAttrs (old: {
    patches = builtins.filter
      (p: !(prev.lib.hasInfix "handle-libinput-config-scroll-circular" (toString p)))
      (old.patches or []);
  });

  # wlroots 0.20.3's c4ee2f0f gives NULL-region pointer confines the whole surface region at creation instead of
  # leaving it empty, which gamescope treated as "no confine". With --force-grab-cursor, motion then gets dropped and
  # a captured hidden cursor never reappears. Upstream gamescope pins 0.20.2 as a submodule; nixpkgs builds it against
  # system wlroots. Drop once gamescope handles the new region.
  gamescope = prev.gamescope.override {
    wlroots_0_20 = prev.wlroots_0_20.overrideAttrs (old: {
      patches = (old.patches or []) ++ [
        (prev.fetchpatch {
          url = "https://gitlab.freedesktop.org/wlroots/wlroots/-/commit/c4ee2f0f1a3af59c3fc2e5841c612c14f74ec601.diff";
          revert = true;
          hash = "sha256-/Rw1dMWMQCzDMgpuCp2jttyQQ5pq5I85LG+OZxD9qeY=";
        })
      ];
    });
  };
}
