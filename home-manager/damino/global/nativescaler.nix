{ config, lib, ... }:

let
  # One NativeScaler config for every game instead of one per executable. It has
  # to stay writable, since the menu's Save Settings writes back to this file
  configFile = "${config.xdg.configHome}/nativescaler/global.ini";
in
{
  home.sessionVariables.NATIVESCALER_CONFIG = configFile;

  # Seeded once, never overwritten, so changes saved from the menu stay
  home.activation.nativescalerConfig = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    if [[ ! -e "${configFile}" ]]; then
      run mkdir -p "$(dirname "${configFile}")"
      run tee "${configFile}" > /dev/null <<'EOF'
    [Menu]
    ; Home instead of Insert
    ShortcutKey=0x24
    EOF
    fi
  '';
}
