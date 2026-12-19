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
}
