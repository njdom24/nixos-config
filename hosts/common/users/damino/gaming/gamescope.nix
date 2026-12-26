# Edit this configuration file to define what should be installed on
# your system.  Help is available in the configuration.nix(5) man page
# and in the NixOS manual (accessible by running ‘nixos-help’).

{ inputs, outputs, config, lib, pkgs, ... }:
let
  addIfMissing = existing: p: if builtins.any (x: x == p) existing then [] else [p];

  get_vrr = pkgs.writeShellScript "get_vrr.sh" ''
    # Account for nested case
    desktop="$XDG_CURRENT_DESKTOP"
    display="$DISPLAY"
    wdisplay="$WAYLAND_DISPLAY"
    session="$XDG_SESSION_TYPE"

    if [[ "$XDG_CURRENT_DESKTOP" = "gamescope" ]]; then
      XDG_CURRENT_DESKTOP="$_GSC_PARENT_DESKTOP"
      DISPLAY="$_GSC_PARENT_DISPLAY"
      WAYLAND_DISPLAY="$_GSC_PARENT_WAYLAND_DISPLAY"
      XDG_SESSION_TYPE="$_GSC_PARENT_SESSION_TYPE"
    fi

    if [[ "$XDG_CURRENT_DESKTOP" = "sway" ]]; then
      vrr_status=$(swaymsg -t get_outputs | ${pkgs.jq}/bin/jq -r '.[] | select(.focused==true) | .adaptive_sync_status')
      echo "$vrr_status"
    elif [[ "$XDG_CURRENT_DESKTOP" = "jay" ]]; then
      primary_display="$(DISPLAY=$DISPLAY ${pkgs.xrandr}/bin/xrandr 2>/dev/null | ${pkgs.gawk}/bin/awk '/ connected/&&!f{f=$1}/ connected primary/{print $1;found=1;exit}END{if(!found)print f}')"
      vrr_mode=$(WAYLAND_DISPLAY=$WAYLAND_DISPLAY ${pkgs.jay}/bin/jay randr | ${pkgs.gawk}/bin/awk "
        /^      $primary_display:/{found=1}
        found && /VRR mode:/{print \$3; exit}
      ")
      echo "$vrr_mode"
    elif [[ "$XDG_CURRENT_DESKTOP" = "mango" ]]; then
      focused=$(${pkgs.mango}/bin/mmsg get all-monitors | ${pkgs.jq}/bin/jq -r '
        .monitors[]
        | select(.active == true)
        | .name
      ')
      result=$(WAYLAND_DISPLAY=$WAYLAND_DISPLAY ${pkgs.wlr-randr}/bin/wlr-randr --json | ${pkgs.jq}/bin/jq -r --arg focused "$focused" \
        '.[] | select(.name == $focused) | (.adaptive_sync | if . then "1" else "0" end)')
      echo "$result"
    elif [[ "$XDG_CURRENT_DESKTOP" = "Hyprland" ]]; then
      vfr_status=$(LD_LIBRARY_PATH="" hyprctl -j getoption misc:vrr | ${pkgs.jq}/bin/jq '.int')
      echo "$vfr_status"
    elif [[ "$XDG_CURRENT_DESKTOP" = "KDE" ]]; then
      primary_display=$(WAYLAND_DISPLAY=$WAYLAND_DISPLAY ${pkgs.kdePackages.libkscreen}/bin/kscreen-doctor -j | ${pkgs.jq}/bin/jq -r '
        [.outputs[] | select(.enabled == true)] | min_by(.priority) | .name
      ')
      ${pkgs.kdePackages.libkscreen}/bin/kscreen-doctor -j | ${pkgs.jq}/bin/jq -r --arg name "$primary_display" '.outputs[] | select(.name==$name) | .vrrPolicy'
    else
      echo "0"
    fi

    XDG_CURRENT_DESKTOP="$desktop"
    DISPLAY="$display"
    WAYLAND_DISPLAY="$wdisplay"
    XDG_SESSION_TYPE="$session"
  '';

  set_vrr = pkgs.writeShellScript "set_vrr.sh" ''
    vrr_mode="$1"

    # Hyprland workaround (resets bit depth to 8 on VRR change)
    get_bitdepth_from_format() {
      local fmt="$1"
      case "$fmt" in
        *8888*)
          echo 8
          ;;
        *101010*)
          echo 10
          ;;
        *)
          echo 10
          ;;
      esac
    }

    # Account for nested case
    desktop="$XDG_CURRENT_DESKTOP"
    display="$DISPLAY"
    wdisplay="$WAYLAND_DISPLAY"
    session="$XDG_SESSION_TYPE"

    if [[ "$XDG_CURRENT_DESKTOP" = "gamescope" ]]; then
      XDG_CURRENT_DESKTOP="$_GSC_PARENT_DESKTOP"
      DISPLAY="$_GSC_PARENT_DISPLAY"
      WAYLAND_DISPLAY="$_GSC_PARENT_WAYLAND_DISPLAY"
      XDG_SESSION_TYPE="$_GSC_PARENT_SESSION_TYPE"
    fi

    if [[ "$XDG_CURRENT_DESKTOP" = "Hyprland" ]]; then
      monitor=$(LD_LIBRARY_PATH="" hyprctl monitors -j | ${pkgs.jq}/bin/jq -r ".[] | select(.focused==true).name")
      mon_json=$(LD_LIBRARY_PATH="" hyprctl monitors -j | ${pkgs.jq}/bin/jq --arg m "$monitor" '.[] | select(.name==$m)')
      fmt=$(echo "$mon_json" | ${pkgs.jq}/bin/jq -r '.currentFormat')
      bitdepth=$(get_bitdepth_from_format "$fmt")
      scanout=$(LD_LIBRARY_PATH="" hyprctl getoption render:direct_scanout -j | jq -r '.int')
      animations=$(LD_LIBRARY_PATH="" hyprctl getoption animations:enabled -j | ${pkgs.jq}/bin/jq -r 'if has("bool") then (if .bool then 1 else 0 end) else .int end')
      LD_LIBRARY_PATH="" hyprctl keyword "render:direct_scanout" "0"
      sleep 1
      if [[ "$vrr_mode" = "1" ]]; then
        vrr_mode=2
      fi
      # CMonitorRule::compare() ignores vrr, so nudge a soft prop
      # (sdrsaturation) alongside it to force a soft re-apply (no modeset)
      sat=$(echo "$mon_json" | ${pkgs.jq}/bin/jq -r '.sdrSaturation // 1')
      sat_nudge=$(${pkgs.gawk}/bin/awk -v s="$sat" 'BEGIN { printf "%.4f", (s > 0.5 ? s - 0.001 : s + 0.001) }')
      LD_LIBRARY_PATH="" hyprctl eval "hl.config({ misc = { vrr = 2 } })"
      LD_LIBRARY_PATH="" hyprctl eval "hl.monitor({ output = \"$monitor\", vrr = $vrr_mode, sdrsaturation = $sat_nudge })"
      # Fullscreen toggles force frames (rule re-apply runs on render) and re-run ensureVRR
      sleep 0.2
      LD_LIBRARY_PATH="" hyprctl eval "hl.monitor({ output = \"$monitor\", sdrsaturation = $sat })"
      LD_LIBRARY_PATH="" hyprctl eval "hl.config({ render = { direct_scanout = $scanout } })"
    elif [[ "$XDG_CURRENT_DESKTOP" = "sway" ]]; then
      focused_display=$(swaymsg -t get_outputs | ${pkgs.jq}/bin/jq -r '.[] | select(.focused==true) | .name')

      # Communicate with sway VRR fullscreen script to prevent it from overriding
      if [[ "$vrr_mode" = "0" ]]; then
        touch "$XDG_RUNTIME_DIR"/sway_vrr_lock
      else
        rm "$XDG_RUNTIME_DIR"/sway_vrr_lock
      fi
      swaymsg output $focused_display adaptive_sync "$vrr_mode"
    elif [[ "$XDG_CURRENT_DESKTOP" = "jay" ]]; then
      primary_display="$(DISPLAY=$_GSC_PARENT_DISPLAY ${pkgs.xrandr}/bin/xrandr 2>/dev/null | ${pkgs.gawk}/bin/awk '/ connected/&&!f{f=$1}/ connected primary/{print $1;found=1;exit}END{if(!found)print f}')"

      if [[ "$vrr_mode" = "1" ]]; then
        vrr_mode="variant1"
      elif [[ "$vrr_mode" = "0" ]]; then
        vrr_mode="never"
      fi
      WAYLAND_DISPLAY=$WAYLAND_DISPLAY ${pkgs.jay}/bin/jay randr output "$primary_display" vrr set-mode "$vrr_mode"
    elif [[ "$XDG_CURRENT_DESKTOP" = "mango" ]]; then
      focused=$(${pkgs.mango}/bin/mmsg get all-monitors | ${pkgs.jq}/bin/jq -r '
        .monitors[]
        | select(.active == true)
        | .name
      ')
      case "$vrr_mode" in
        1) state="enabled" ;;
        0) state="disabled" ;;
        *) echo "Error: state must be '1' or '0'" >&2; exit 1 ;;
      esac

      if [[ "$vrr_mode" = "0" ]]; then
        touch "$XDG_RUNTIME_DIR"/mango_vrr_lock
      else
        rm "$XDG_RUNTIME_DIR"/mango_vrr_lock
      fi

      WAYLAND_DISPLAY=$WAYLAND_DISPLAY ${pkgs.wlr-randr}/bin/wlr-randr --output "$focused" --adaptive-sync "$state"
    elif [[ "$XDG_CURRENT_DESKTOP" = "KDE" ]]; then
      primary_display=$(WAYLAND_DISPLAY=$WAYLAND_DISPLAY ${pkgs.kdePackages.libkscreen}/bin/kscreen-doctor -j | ${pkgs.jq}/bin/jq -r '
        [.outputs[] | select(.enabled == true)] | min_by(.priority) | .name
      ')

      # Normalize numeric input to the string kscreen-doctor expects
      case "$vrr_mode" in
        never|0)     vrr_mode="never" ;;
        always|1)    vrr_mode="always" ;;
        automatic|2) vrr_mode="automatic" ;;
        *)
          echo "set_vrr: Unrecognized VRR option: $vrr_mode" >&2
          ;;
      esac

      ${pkgs.kdePackages.libkscreen}/bin/kscreen-doctor "output.''${primary_display}.vrrpolicy.''${vrr_mode}"
    fi

    XDG_CURRENT_DESKTOP="$desktop"
    DISPLAY="$display"
    WAYLAND_DISPLAY="$wdisplay"
    XDG_SESSION_TYPE="$session"
  '';

  novrr = pkgs.writeShellScriptBin "novrr" ''
    vrr_start="$(${get_vrr})"
    ${set_vrr} 0

    cleanup() {
      local ec=$?
      if ! ${pkgs.procps}/bin/pgrep -f "novrr" --ignore-ancestors >/dev/null; then
        ${set_vrr} $vrr_start
      fi
      if [[ -v SWAYSOCK ]]; then
        rm "$XDG_RUNTIME_DIR"/sway_vrr_lock
      elif [[ -v MANGO_INSTANCE_SIGNATURE ]]; then
        rm "$XDG_RUNTIME_DIR"/mango_vrr_lock
      fi
      exit "$ec"
    }

    trap cleanup EXIT INT TERM HUP QUIT

    # Drop leading '--' if present
    if [[ "''${1-}" == "--" ]]; then
      shift
    fi
    # "''$()"

    "$@"
  '';

  # Resolution & refresh detection
  get_display_mode = pkgs.writeShellScript "get-display-mode.sh" ''
    # Account for nested case
    desktop="$XDG_CURRENT_DESKTOP"
    display="$DISPLAY"
    wdisplay="$WAYLAND_DISPLAY"
    session="$XDG_SESSION_TYPE"

    if [[ "$XDG_CURRENT_DESKTOP" = "gamescope" ]]; then
      XDG_CURRENT_DESKTOP="$_GSC_PARENT_DESKTOP"
      DISPLAY="$_GSC_PARENT_DISPLAY"
      WAYLAND_DISPLAY="$_GSC_PARENT_WAYLAND_DISPLAY"
      XDG_SESSION_TYPE="$_GSC_PARENT_SESSION_TYPE"
    fi

    # Sway 1.11 sets this OOTB now
    if [[ "$XDG_CURRENT_DESKTOP" = "sway" ]]; then
      ${pkgs.sway}/bin/swaymsg -t get_outputs | ${pkgs.jq}/bin/jq -r '
        .[] | select(.focused) | "\(.current_mode.width) \(.current_mode.height) \(.current_mode.refresh / 1000)"
      '
    elif [ "$XDG_CURRENT_DESKTOP" = "jay" ]; then
      # Jay has no way to detect focused display. Just choose primary or first display in xrandr...
      primary_display="$(DISPLAY=$DISPLAY ${pkgs.xrandr}/bin/xrandr 2>/dev/null | ${pkgs.gawk}/bin/awk '/ connected/&&!f{f=$1}/ connected primary/{print $1;found=1;exit}END{if(!found)print f}')"
      WAYLAND_DISPLAY=$WAYLAND_DISPLAY ${pkgs.jay}/bin/jay randr | ${pkgs.gawk}/bin/awk -v display="$primary_display" '
        $0 ~ display":$" { found=1; next }
        found && /^ +mode:/ && !/VRR/ { match($0, /([0-9]+) x ([0-9]+) @ ([0-9.]+)/, m); print m[1], m[2], m[3]; exit }
      '
    elif [ "$XDG_CURRENT_DESKTOP" = "mango" ]; then
      focused=$(${pkgs.mango}/bin/mmsg get all-monitors | ${pkgs.jq}/bin/jq -r '
        .monitors[]
        | select(.active == true)
        | .name
      ')
      result=$(${pkgs.wlr-randr}/bin/wlr-randr --json | ${pkgs.jq}/bin/jq -r --arg focused "$focused" \
        '.[] | select(.name == $focused) | .modes[] | select(.current == true) | "\(.width) \(.height) \(.refresh)"')
      echo "$result"
    elif [ "$XDG_CURRENT_DESKTOP" = "Hyprland" ]; then
      read width height refresh <<< $(LD_LIBRARY_PATH="" hyprctl -j monitors | ${pkgs.jq}/bin/jq -r '
        .[] 
        | select(.focused == true) 
        | [.width, .height, (.refreshRate | floor)] 
        | @tsv
      ')
      echo "$width $height $refresh"
    elif [ "$XDG_CURRENT_DESKTOP" = "KDE" ]; then
      read width height refresh < <(
        env WAYLAND_DISPLAY=$WAYLAND_DISPLAY ${pkgs.kdePackages.libkscreen}/bin/kscreen-doctor -j | ${pkgs.jq}/bin/jq -r '
          (.outputs | map(select(.enabled == true)) | sort_by(.priority))[0] as $out |
          ($out.currentModeId) as $curId |
          ($out.modes[] | select(.id == $curId)) |
          "\(.size.width) \(.size.height) \(.refreshRate)"
        '
      )
      echo "$width $height $refresh"
      
    # XWayland / X11 fallback (nested gamescope)
    elif ${pkgs.xrandr}/bin/xrandr >/dev/null 2>&1; then
      # Get primary or first
      primary="$(xrandr | ${pkgs.gawk}/bin/awk '/ connected/&&!f{f=$1}/ connected primary/{print $1;found=1;exit}END{if(!found)print f}')"

      read resolution refresh_raw < <(
        ${pkgs.xrandr}/bin/xrandr | ${pkgs.gawk}/bin/awk -v primary="$primary" '
          $1 == primary {in_primary=1; next}
          in_primary && /\*/ {
            print $1, $2
            exit
          }
        '
      )

      # Parse width and height from resolution (e.g., 2560x1440)
      width="''${resolution%x*}"
      height="''${resolution#*x}"
      
      # Clean refresh rate (e.g., remove *+)
      refresh="''${refresh_raw//[^0-9.]}"

      # echo "''$()"
      echo "$width $height $refresh"
    fi

    XDG_CURRENT_DESKTOP="$desktop"
    DISPLAY="$display"
    WAYLAND_DISPLAY="$wdisplay"
    XDG_SESSION_TYPE="$session"
  '';

  optifg-min = pkgs.writeShellScriptBin "optifg-min" ''
    # Enables / Disabled FG in OptiScaler depending on refresh rate
    # Assumes other FG settings are set manually
    #  Intended for OptiFG (injected) input, but should work with anything
    vrr=true
    
    while [ $# -gt 0 ]; do
      case "$1" in
        --vrr)
          vrr=true
          shift
          ;;
        --novrr)
          vrr=false
          shift
          ;;
        --)
          shift
          break
          ;;
        -*)
          echo "Unknown option: $1" >&2
          exit 1
          ;;
        *)
          break
          ;;
      esac
    done
    
    if [ $# -lt 1 ]; then
      echo "Usage: $(basename "$0") [--novrr, --vrr] <min_refresh_rate> <command...>" >&2
      exit 1
    fi
    
    min="$1"
    shift

    opti_file="$(${pkgs.coreutils}/bin/timeout 5 ${pkgs.findutils}/bin/find "$PWD" -type f -name 'OptiScaler.ini' | ${pkgs.coreutils}/bin/head -n 1)"
    if [ ! -e "$opti_file" ]; then
      exec "$@"
    fi

    if mode="$(${get_display_mode})"; then
      read width height refresh <<< "$mode"
    else
      width=1920 height=1080 refresh=60
    fi
    refresh=$(echo $refresh | ${pkgs.num-utils}/bin/round)
    if [ "$refresh" -ge "$min" ]; then
      fg=true
    else
      fg=false
      vrr=true
    fi

    ${pkgs.gnused}/bin/sed -i "/^\[FrameGen\]/,/^\[/ s/^\s*Enabled\s*=\s*.*/Enabled = ''${fg:-false}/" "$opti_file"
    if [ "$fg" = "false" ]; then
      ${pkgs.gnused}/bin/sed -i "/^\[V-Sync\]/,/^\[/ s/^\s*ForceVsync\s*=\s*.*/ForceVsync = true/" "$opti_file"
      exec "$@"
    fi

    # "''$()"
    # Helps general frame pacing
    ${pkgs.gnused}/bin/sed -i "/^\[FSRFG\]/,/^\[/ s/^\s*AllowAsync\s*=\s*.*/AllowAsync = true/" "$opti_file"
    ${pkgs.gnused}/bin/sed -i "/^\[FSRFG\]/,/^\[/ s/^\s*FPTHybridSpin\s*=\s*.*/FPTHybridSpin = true/" "$opti_file"
    ${pkgs.gnused}/bin/sed -i "/^\[FSRFG\]/,/^\[/ s/^\s*FPTWaitForSingleObjectOnFence\s*=\s*.*/FPTWaitForSingleObjectOnFence = true/" "$opti_file"
    ${pkgs.gnused}/bin/sed -i "/^\[V-Sync\]/,/^\[/ s/^\s*ForceVsync\s*=\s*.*/ForceVsync = false/" "$opti_file"
    # XeFG + XeLL performs better without VSync (at least for UE5)
    # Note: UE5 games without *-Win64-Shipping.exe may require VKD3D_CONFIG="no_staggered_submit"
    ${pkgs.gnused}/bin/sed -i "/^\[V-Sync\]/,/^\[/ s/^\s*SyncInterval\s*=\s*.*/SyncInterval = 1/" "$opti_file"

    if [ "$vrr" = "true" ]; then
      exec env -u MESA_VK_WSI_PRESENT_MODE "$@"
    else
      exec env -u MESA_VK_WSI_PRESENT_MODE ${novrr}/bin/novrr "$@"
    fi
  '';

  # LSFG helper (place after FPS limits to be smart about them)
  # Only activate above a set refresh rate
  lsfg-min = pkgs.writeShellScriptBin "lsfg-min" ''
    #!/usr/bin/env bash
    set -eo pipefail
    TEST="$2"
    
    if [ $# -lt 2 ]; then
      echo "Usage: $(basename "$0") <min_refresh_rate> <command> [args...]" >&2
      exit 1
    fi

    min="$1"
    shift

    # Early exit if explicitly disabled
    if [[ "$DISABLE_LSFGVK" = "1" || "$LSFGVK_ENV" = "0" ]]; then
      exec "$@"
    fi

    if mode="$(${get_display_mode})"; then
      read width height refresh <<< "$mode"
    else
      width=1920 height=1080 refresh=60
    fi

    refresh=$(echo $refresh | ${pkgs.num-utils}/bin/round)
    
    if [ "$refresh" -ge "$min" ]; then
      export LSFGVK_ENV=1
      export LSFGVK_MULTIPLIER="''${LSFGVK_MULTIPLIER:-2}"

      # Scale relative to 1440p
      flow_scale=$(echo "scale=2; s = 1440 / $height; if (s > 1) s = 1; s" | ${pkgs.bc}/bin/bc)
      export LSFGVK_FLOW_SCALE=$(echo "$flow_scale" | ${pkgs.gnused}/bin/sed -E 's/^(-?)\./\10./')
      echo "Using LSFG flow scale: $LSFGVK_FLOW_SCALE"

      # Default to non-performance mode
      export LSFGVK_PERFORMANCE_MODE="''${LSFGVK_PERFORMANCE_MODE:-0}"
      # "''$()

      # FPS limits apply before LSFG multiplies frames, so cap them at refresh / multiplier
      max_fps=$((refresh / LSFGVK_MULTIPLIER))

      # MangoHud limits are disabled until lsfg-vk can apply frame generation after them
      # # Clamp each entry of a MangoHud "+"-separated limit list (0 = unlimited, kept as-is)
      # clamp_fps() {
      #   local out="" v vals
      #   IFS='+' read -ra vals <<< "$1"
      #   for v in "''${vals[@]}"; do
      #     if [[ "$v" =~ ^[0-9]+$ ]] && (( v > max_fps )); then v=$max_fps; fi
      #     out+="''${out:++}$v"
      #   done
      #   echo "$out"
      # }

      # # --- MANGOHUD_FPS_LIMIT ---
      # if [[ -n "$MANGOHUD_FPS_LIMIT" ]]; then
      #   new_limit=$(clamp_fps "$MANGOHUD_FPS_LIMIT")
      #   if [[ "$new_limit" != "$MANGOHUD_FPS_LIMIT" ]]; then
      #     export MANGOHUD_FPS_LIMIT="$new_limit"
      #     echo "Clamped MANGOHUD_FPS_LIMIT: $MANGOHUD_FPS_LIMIT"
      #   fi
      # fi

      # # --- MANGOHUD_CONFIG ---
      # if [[ "$MANGOHUD_CONFIG" =~ fps_limit= ]]; then
      #   IFS=',' read -ra cfg_parts <<< "$MANGOHUD_CONFIG"
      #   new_cfg=()
      #   for part in "''${cfg_parts[@]}"; do
      #     if [[ "$part" =~ ^fps_limit=(.*)$ ]]; then
      #       part="fps_limit=$(clamp_fps "''${BASH_REMATCH[1]}")"
      #     fi
      #     new_cfg+=("$part")
      #   done
      #   new_config=$(IFS=','; echo "''${new_cfg[*]}")
      #   if [[ "$new_config" != "$MANGOHUD_CONFIG" ]]; then
      #     export MANGOHUD_CONFIG="$new_config"
      #     echo "Clamped MANGOHUD_CONFIG: $MANGOHUD_CONFIG"
      #   fi
      # fi

      # --- DXVK_CONFIG ---
      # Cap DXVK's own limiter instead, keeping any lower existing limit and other options
      dxvk_limit=$max_fps
      dxvk_parts=()
      IFS=';' read -ra cfg_parts <<< "$DXVK_CONFIG"
      for part in "''${cfg_parts[@]}"; do
        if [[ "$part" =~ ^[[:space:]]*dxgi\.maxFrameRate[[:space:]]*=[[:space:]]*([0-9]+)[[:space:]]*$ ]]; then
          v=''${BASH_REMATCH[1]}
          if (( v > 0 && v < dxvk_limit )); then dxvk_limit=$v; fi
        elif [[ -n "''${part//[[:space:]]/}" ]]; then
          dxvk_parts+=("$part")
        fi
      done
      dxvk_parts+=("dxgi.maxFrameRate = $dxvk_limit")
      export DXVK_CONFIG=$(IFS=';'; echo "''${dxvk_parts[*]}")
      echo "Using DXVK_CONFIG: $DXVK_CONFIG"
    else
      echo "Refresh rate $refresh below minimum. Not enabling LSFG"
    fi

    exec "$@"
    #exec ${novrr}/bin/novrr "$@"
  '';

  # Gamescope helper to auto-fill mode, HDR, update settings
  gsc = pkgs.writeShellScriptBin "gsc" ''
    #!/usr/bin/env bash

    export _GSC_PARENT_DESKTOP="''${_GSC_PARENT_DESKTOP:-$XDG_CURRENT_DESKTOP}"
    export _GSC_PARENT_DISPLAY="''${_GSC_PARENT_DISPLAY:-$DISPLAY}"
    export _GSC_PARENT_WAYLAND_DISPLAY="''${_GSC_PARENT_WAYLAND_DISPLAY:-$WAYLAND_DISPLAY}"
    export _GSC_PARENT_SESSION_TYPE="''${_GSC_PARENT_SESSION_TYPE:-$XDG_SESSION_TYPE}"

    strip_ansi() {
      # Removes ANSI escape sequences
      ${pkgs.gnused}/bin/sed -r "s/\x1B\[[0-9;]*[mK]//g"
    }

    get_hdr() {
      # Account for nested case
      desktop="$XDG_CURRENT_DESKTOP"
      display="$DISPLAY"
      wdisplay="$WAYLAND_DISPLAY"
      session="$XDG_SESSION_TYPE"

      if [[ "$XDG_CURRENT_DESKTOP" = "gamescope" ]]; then
        XDG_CURRENT_DESKTOP="$_GSC_PARENT_DESKTOP"
        DISPLAY="$_GSC_PARENT_DISPLAY"
        WAYLAND_DISPLAY="$_GSC_PARENT_WAYLAND_DISPLAY"
        XDG_SESSION_TYPE="$_GSC_PARENT_SESSION_TYPE"
      fi

      get_edid_luminance() {
        local monitor="$1"
        local edid_path=""

        # Find EDID dynamically under card*
        for card in /sys/class/drm/card*; do
          candidate="$card-$monitor/edid"
          if [ -f "$candidate" ]; then
            edid_path="$candidate"
            break
          fi
        done

        if [ -z "$edid_path" ]; then
          echo "0 0 0"
          return 0
        fi

        local edid_output
        edid_decoded=$(${pkgs.edid-decode}/bin/edid-decode < "$edid_path")

        if ! echo "$edid_decoded" | ${pkgs.gnugrep}/bin/grep -q "HDR Static Metadata Data Block"; then
          echo "0 0 0"
          return 0
        fi

        # Function to extract a luminance value given the line label
        extract_lum() {
          local label="$1"
          echo "$edid_decoded" \
            | ${pkgs.gnugrep}/bin/grep -A10 "HDR Static Metadata Data Block" \
            | ${pkgs.gnugrep}/bin/grep "$label" \
            | ${pkgs.gnused}/bin/sed -E 's/.*\(([0-9.]+) cd\/m\^2\).*/\1/' \
            | ${pkgs.gnused}/bin/sed -E 's/\..*//'
        }

        local max_lum avg_lum min_lum
        max_lum=$(extract_lum "Desired content max luminance")
        avg_lum=$(extract_lum "Desired content max frame-average luminance")
        min_lum=$(extract_lum "Desired content min luminance")

        # "''$()" 
        # Fallback if luminance fields are missing (Common with TVs)
        max_lum=''${max_lum:-1000}
        avg_lum=''${avg_lum:-1000}
        min_lum=''${min_lum:-0}
        # "''$()"

        echo "$max_lum $avg_lum $min_lum"
      }

      if [[ "$XDG_CURRENT_DESKTOP" = "sway" ]]; then
        # Use local swaymsg in case of using a different Sway package
        focused_display="$(swaymsg -t get_outputs | ${pkgs.jq}/bin/jq -r '.[] | select(.focused) | .name')"
        # hdr_support="$(swaymsg -t get_outputs | ${pkgs.jq}/bin/jq -r ".[] | select(.name==\"$focused_display\") | .features.hdr")"
        hdr_enabled="$(swaymsg -t get_outputs | ${pkgs.jq}/bin/jq -r ".[] | select(.name==\"$focused_display\") | .hdr")"
        if [[ "$hdr_enabled" == "true" ]]; then
          read edid_max edid_avg edid_min <<< "$(get_edid_luminance "$focused_display")"
          if [[ "$edid_max" != "0" ]]; then
            echo "1 203 $edid_max"
          else
            echo "0 0 0"
          fi
        else
          echo "0 0 0"
        fi
      elif [[ "$XDG_CURRENT_DESKTOP" = "jay" ]]; then
        primary_display="$(${pkgs.xrandr}/bin/xrandr 2>/dev/null | ${pkgs.gawk}/bin/awk '/ connected/&&!f{f=$1}/ connected primary/{print $1;found=1;exit}END{if(!found)print f}')"
        randr_output=$(WAYLAND_DISPLAY=$WAYLAND_DISPLAY ${pkgs.jay}/bin/jay randr)

        eotf=$(echo "$randr_output" | ${pkgs.gawk}/bin/awk "
          /^      $primary_display:/{found=1}
          found && /eotfs:/{in_eotf=1}
          in_eotf && /\(current\)/{print; exit}
          found && /^      [A-Z]/{if (!/^      $primary_display:/) exit}
        " 2>/dev/null)

        if echo "$eotf" | ${pkgs.gnugrep}/bin/grep -q "pq"; then
          max_brightness=$(echo "$randr_output" | ${pkgs.gawk}/bin/awk "
            /^      $primary_display:/{found=1}
            found && /max brightness:/{print \$3; exit}
          ")

          echo "1 203 $max_brightness"
        else
          echo "0 0 0"
        fi
      elif [[ "$XDG_CURRENT_DESKTOP" = "mango" ]]; then
        focused=$(${pkgs.mango}/bin/mmsg get all-monitors | ${pkgs.jq}/bin/jq -r '
          .monitors[]
          | select(.active == true)
          | .name
        ')

        is_hdr=$(${pkgs.mango}/bin/mmsg get monitor "$focused" | jq -r '.is_hdr')
        if [[ "$is_hdr" == "true" ]]; then
          read edid_max edid_avg edid_min <<< "$(get_edid_luminance "$focused")"
          if [[ "$edid_max" != "0" ]]; then
            echo "1 203 $edid_max"
          else
            echo "0 0 0"
          fi
        else
          echo "0 0 0"
        fi
      elif [[ "$XDG_CURRENT_DESKTOP" = "Hyprland" ]]; then
        focused_display=$(LD_LIBRARY_PATH="" hyprctl -j monitors | ${pkgs.jq}/bin/jq -r '.[] | select(.focused==true) | .name')
        read preset max_luminance < <(LD_LIBRARY_PATH="" hyprctl -j monitors | ${pkgs.jq}/bin/jq -r --arg monitor "$focused_display" \
          '.[] | select(.name == $monitor) | "\(.colorManagementPreset) \(.sdrMaxLuminance)"')

        if [[ "$preset" == "hdr" || "$preset" == "hdredid" ]] || (( $(echo "$max_luminance > 80" | bc -l) )); then
          read edid_max edid_avg edid_min <<< "$(get_edid_luminance "$focused_display")"
          if [[ "$edid_max" != "0" ]]; then
            echo "1 203 $edid_max"
          fi
        fi
        echo "0 0 0"
      elif [[ "$XDG_CURRENT_DESKTOP" = "KDE" ]]; then
        json=$(WAYLAND_DISPLAY=$WAYLAND_DISPLAY ${pkgs.kdePackages.libkscreen}/bin/kscreen-doctor -j)
        enabled=$(${pkgs.jq}/bin/jq -r '
          .outputs
          | map(select(.enabled == true and .priority == 1))
          | .[0].hdr
        ' <<< "$json")
        if [[ "$enabled" != "true" ]]; then
          echo "0 0 0"
        else
          # Get paper white
          paper_white=$(${pkgs.jq}/bin/jq -r '
            .outputs
            | map(select(.enabled == true and .priority == 1))
            | .[0]["sdr-brightness"]
          ' <<< "$json")
          
          # Get peak brightness (Currently not exposed to JSON)
          output=$(WAYLAND_DISPLAY=$WAYLAND_DISPLAY ${pkgs.kdePackages.libkscreen}/bin/kscreen-doctor -o | strip_ansi)
    
          block=$(${pkgs.gawk}/bin/awk '
            BEGIN { RS="Output: "; FS="\n" }
            $0 ~ /enabled/ && $0 ~ /priority 1/ {
              print $0
              exit
            }
          ' <<< "$output")
    
          line=$(${pkgs.gnugrep}/bin/grep -m1 "Peak brightness:" <<< "$block")
          peak=$(echo "$line" | ${pkgs.gnugrep}/bin/grep -o '[0-9]\+' | ${pkgs.coreutils}/bin/head -n1)
    
          echo "1 $paper_white ''${peak:-1000}"
          # "''$()"
        fi
      else
        echo "0 0 0"
      fi

      XDG_CURRENT_DESKTOP="$desktop"
      DISPLAY="$display"
      WAYLAND_DISPLAY="$wdisplay"
      XDG_SESSION_TYPE="$session"
    }

    if mode="$(${get_display_mode})"; then
      read width height refresh <<< "$mode"
    else
      width=1920 height=1080 refresh=60
    fi
    refresh=$(echo $refresh | ${pkgs.num-utils}/bin/round)

    if [[ -v MANGOHUD_FPS_LIMIT ]]; then
      fps_limit="$MANGOHUD_FPS_LIMIT"
    else
      fps_limit=""
    fi
    refresh_rate=""
    steam_mode=0

    #if [[ "$XDG_CURRENT_DESKTOP" == "Hyprland" ]]; then
    #  hypr-toggle-hdr off
    #fi

    # Use a loop to walk through the args
    extra_flags=()
    to_run=()
    i=0
    while [ $i -lt $# ]; do
      arg="''${@:$((i+1)):1}"
      echo "''$()"
      echo "Looping arg $arg"
    
      # Check for MANGOHUD_CONFIG
      if [[ "$arg" == MANGOHUD_CONFIG=* ]]; then
        config="''${arg#MANGOHUD_CONFIG=}"
        config="''${config#\"}"
        config="''${config%\"}"
    
        IFS=',' read -ra settings <<< "$config"
        for setting in "''${settings[@]}"; do
          if [[ "$setting" == fps_limit=* ]]; then
            fps_limit="''${setting#fps_limit=}"
            break
          fi
        done

      elif [[ "$arg" == MANGOHUD_FPS_LIMIT=* ]]; then
        fps_limit="''${arg#*=}"
        echo '''
      # Found to be unnecessary / potentially worse
      #elif [[ ( "$arg" == "ENABLE_LSFG=1" || "$arg" == "LSFG_LEGACY=1" || "$arg" == "lsfg-min" ) && -v hdr_enabled ]]; then
      #  export LSFG_HDR="$hdr_enabled"
      fi

      # Check for gamescope args
      if [[ -v scope_vars_done ]]; then
        to_run+=("$arg")
      else
        # Check for -r <value>
        if [[ "$arg" == "-r" ]]; then
          next="''${@:$((i+2)):1}"
          if [[ -n "$next" ]]; then
            refresh_rate="$next"
          fi
          i=$((i+2)) # skip the next one too
          continue
        fi

        if [[ "$arg" == "--steam" || "$arg" == "-e" ]]; then
          steam_mode=1
        fi

        if [[ "$arg" == "--" ]]; then
          scope_vars_done=1
        else
          extra_flags+=("$arg")
        fi
      fi

      i=$((i+1))
    done
    # "''$()"

    if [ -v scope_vars_done ]; then
      echo "Commands to run: $to_run"
      for arg in "''${to_run[@]}"; do
        printf "[%s] " "$arg"
      done
      echo "''$()"
    else
      echo "gsc requires explicit arg separation with '--'"
      exit 1
    fi

    read hdr_enabled hdr_paper_white hdr_peak <<< "$(get_hdr)"

    # Try to configure RenoDX HDR ReShade automatically
    if [[ -v RENODX_HDR && "$RENODX_HDR" == "1" ]]; then
      reshade_file="$(${pkgs.coreutils}/bin/timeout 5 ${pkgs.findutils}/bin/find "$PWD" -type f -name 'ReShade.ini' | ${pkgs.coreutils}/bin/head -n 1)"

      if [[ -n "$reshade_file" ]]; then
        reshade_dir="$(dirname "$reshade_file")"
        # Find matching .addon64 file containing 'renodx'
        addon_file="$(${pkgs.findutils}/bin/find "$reshade_dir" -maxdepth 1 -type f -name '*.addon64' -printf '%f\n' | ${pkgs.gnugrep}/bin/grep renodx | head -n1)"
        addon_id="RenoDX@$addon_file"

        if [[ "$hdr_enabled" == "1" ]]; then
          addon_file_bak="$(${pkgs.findutils}/bin/find "$reshade_dir" -maxdepth 1 -type f -name '*.addon64.bak' -printf '%f\n' | ${pkgs.gnugrep}/bin/grep renodx | head -n1)"
          # Enable: move .bak back to .addon64 if needed
          if [[ -n "$addon_file_bak" ]]; then
            mv -f "$addon_file_bak" "''${addon_file_bak%.bak}"
            # "''$()"
          fi
        fi

        # Try to enable/disable automatically
        if ${pkgs.gnugrep}/bin/grep -q '^\[ADDON\]' "$reshade_file"; then
          # Read current DisabledAddons value from [ADDON] section
          current=$(${pkgs.gawk}/bin/awk -F= '/^\[ADDON\]/{f=1} f && /^DisabledAddons=/{print substr($0, index($0,$2)) ; exit}' "$reshade_file" | ${pkgs.coreutils}/bin/tr -d '\r\n' | ${pkgs.gnused}/bin/sed 's/^,*//; s/,*$//; s/ //g')
          # Helper function
          contains() {
            [[ ",$1," == *",$2,"* ]]
          }

          if [[ "$hdr_enabled" == "0" ]]; then
            # Append addon_id if missing
            if ! contains "$current" "$addon_id"; then
              if [[ -z "$current" ]]; then
                new_disabled_addons="$addon_id"
              else
                new_disabled_addons="$current,$addon_id"
              fi
            fi
          elif [[ "$hdr_enabled" == "1" ]]; then
            # Remove addon_id if present
            if contains "$current" "$addon_id"; then
              # Filter the addon_id from the list
              IFS=',' read -ra arr <<< "$current"
              new_arr=()
              for addon in "''${arr[@]}"; do
                if [[ "$addon" != "$addon_id" && -n "$addon" ]]; then
                  new_arr+=("$addon")
                fi
              done
              new_disabled_addons=$(IFS=, ; echo "''${new_arr[*]}")
            fi
          fi

          if [[ -v new_disabled_addons ]]; then
            temp_file="$(${pkgs.mktemp}/bin/mktemp)"

            # Update the INI file DisabledAddons= line inside [ADDON]
            ${pkgs.gawk}/bin/awk -v new="$new_disabled_addons" '
            BEGIN{in_addon=0}
             /^\[ADDON\]/ {in_addon=1; print; next}
             /^\[/ && !/^\[ADDON\]/ {in_addon=0}
             in_addon && /^DisabledAddons=/ {print "DisabledAddons=" new; next}
             {print}
            ' "$reshade_file" > "$temp_file" && mv "$temp_file" "$reshade_file"
          fi
        else
          if [[ "$hdr_enabled" == "0" ]]; then
            # Disable: move .addon64 to .addon64.bak if exists
            if [[ -n "$addon_file" ]]; then
              mv -f "$addon_file" "$addon_file.bak"
            fi
          fi
        fi

        if [[ "$hdr_enabled" == "1" ]]; then
          if [[ "$XDG_CURRENT_DESKTOP" == "KDE" || "$_GSC_PARENT_DESKTOP" == "KDE" ]]; then
            windows_reference=$(${pkgs.gawk}/bin/awk -F= '/^\[Windows_HDR\]/{f=1;next} /^\[/{f=0} f && $1=="Reference"{print $2}' "~/.config/kwinrc")
            if [[ "$windows_reference" == "203" ]]; then
              adjusted_peak=$hdr_peak
            else
              # Scale peak brightness by luminance multiplier from base of 203 nits
              scale=$(echo "scale=4; $hdr_paper_white / 203" | ${pkgs.bc}/bin/bc)
              adjusted_peak=$(echo "$hdr_peak / $scale" | ${pkgs.bc}/bin/bc)
            fi
          else
            # Not KDE: don't scale
            adjusted_peak=$hdr_peak
          fi

          # Set peak brightness
          ${pkgs.gnused}/bin/sed -i "s/^ToneMapPeakNits=.*/ToneMapPeakNits=$adjusted_peak/" "$reshade_file"
          ${pkgs.gnused}/bin/sed -i "s/^toneMapPeakNits=.*/toneMapPeakNits=$adjusted_peak/" "$reshade_file"
        fi

      fi
    fi

    # Skip wrapping if we're already inside Gamescope. Execute everything after '--'
    if [ "$XDG_CURRENT_DESKTOP" = "gamescope" ]; then
      while [ "$#" -gt 0 ]; do
        if [ "$1" = "--" ]; then
          shift
          #exec "$@"
          if [[ "$hdr_enabled" == "1" ]]; then
            ${pkgs.gamescope}/bin/gamescopectl hdr_enabled 1
          fi
          if [[ -n "$refresh_rate" ]]; then
            echo "Setting FPS limit to $refresh_rate"
            ${pkgs.gamescope}/bin/gamescopectl debug_set_fps_limit $refresh_rate
          fi
          export DXVK_HDR="$hdr_enabled"
          "$@"
          #if [[ "$_GSC_PARENT_DESKTOP" == "Hyprland" || "$XDG_CURRENT_DESKTOP" == "Hyprland" ]]; then
          #  hypr-toggle-hdr off
          #fi
          if [[ -n "$refresh_rate" ]]; then
            echo "Re-setting FPS limit from $refresh_rate to $refresh"
            ${pkgs.gamescope}/bin/gamescopectl debug_set_fps_limit $refresh
          fi
          exit 0
        fi
        shift
      done
    
      echo "Error: '--' not found. No command to run." >&2
      exit 1
    else
      if [[ -n "$refresh_rate" ]]; then
        refresh="$refresh_rate"
      fi
    fi

    echo "Limits: $fps_limit,$refresh_rate"

    # Set environment variables
    ${lib.concatStringsSep "\n" (lib.mapAttrsToList (k: v: "export ${k}='${lib.escapeShellArg v}'") config.programs.gamescope.env)}

    # If MangoHud is enabled, translate to mangoapp
    mangoapp_flag=""
    # Avoid this path for now
    if [[ -v NO_MANGOHUD && "$MANGOHUD" = "1" ]]; then
      mangoapp_flag="--mangoapp"
    fi
    if [[ -v MANGOHUD_CONFIGFILE && -f "$MANGOHUD_CONFIGFILE" ]]; then
      mangohud_path="$MANGOHUD_CONFIGFILE"
    elif [[ -f "/home/$USER/.config/MangoHud/MangoHud.conf" ]]; then
      mangohud_path="/home/$USER/.config/MangoHud/MangoHud.conf"
    fi

    #mangoapp_file="$(${pkgs.mktemp}/bin/mktemp --tmpdir=/home/$USER)" # tmpdir required only for Steam mode since it has unique /tmp (on NixOS?)
    mangohud_file="$(${pkgs.mktemp}/bin/mktemp --tmpdir=/home/$USER)"

    if [[ -v mangohud_path ]]; then
      #${pkgs.coreutils}/bin/cat "$mangohud_path" > "$mangoapp_file" # Copy current config
      ${pkgs.coreutils}/bin/cat "$mangohud_path" > "$mangohud_file" # Copy current config

      # Remove settings that can affect gamescope's frame pacing (Primarily for Steam mode, but won't hurt in general)
      ${pkgs.gnused}/bin/sed -i '/^fps_limit=/d' "$mangohud_file" # Remove FPS limiter
      # ${pkgs.gnused}/bin/sed -i '/^fps_limit_method=/d' "$mangohud_file" # Remove FPS limit method: Used to cause issues, seems fine now(?)
      ${pkgs.gnused}/bin/sed -i "1i fps_limit=$refresh" "$mangohud_file"

      # Force 'late' FPS limiter because 'early' is broken
      if ${pkgs.gnugrep}/bin/grep -q '^fps_limit_method=early' "$mangohud_file"; then
        ${pkgs.gnused}/bin/sed -i 's/^fps_limit_method=early/fps_limit_method=late/' "$mangohud_file"
      elif ! ${pkgs.gnugrep}/bin/grep -q '^fps_limit_method=' "$mangohud_file"; then
        echo 'fps_limit_method=late' >> "$mangohud_file"
      fi

      #if [[ "$steam_mode" == "1" ]]; then
      #  # MangoApp's keybinds don't work in Steam mode
      #  mangoapp_flag=""
      #else
      #  mangoapp_flag="--mangoapp"
      #  MANGOHUD=0
      #fi

      #mangoapp_flag="--mangoapp -- env MANGOHUD_CONFIGFILE=$mangohud_file "
      #echo "$mangoapp_flag $@" > /home/damino/test.log
    fi

    export MANGOHUD_CONFIGFILE="$mangohud_file"

    #if [[ -v MANGOHUD_CONFIG ]]; then
      #export MANGOHUD_CONFIG="fps_limit=$internal_refresh,$MANGOHUD_CONFIG"
    #fi

    echo "Launching gamescope at $width"x"$height@$refresh"
    ld_preload_pass="''${LD_PRELOAD-}"

    if [[ "$hdr_enabled" == "1" ]]; then
      extra_flags+=("--hdr-debug-force-support")
    fi

    if [[ "$height" -gt 1440 ]]; then
      # "''$()"
      extra_flags=("--cursor-scale-height" "1440" "''${extra_flags[@]}")
    fi

    # --xwayland-count 2 Causes a limit of 1080p with -steamos3
    if [[ "$steam_mode" == "1" ]]; then
      extra_flags+=("--xwayland-count")
      extra_flags+=("2")
    fi

    # React to gamescope's errors
    set -o pipefail
    while true; do

      if env -u LD_PRELOAD env -u WLR_XWAYLAND ${pkgs.gamescope}/bin/gamescope \
      ${lib.concatMapStringsSep " " (arg: lib.escapeShellArgs (lib.splitString " " arg))
        config.programs.gamescope.args} \
        -r "$refresh" -w "$width" -h "$height" -W "$width" -H "$height" \
        $mangoapp_flag "''${extra_flags[@]}" \
        -- env STEAM_MULTIPLE_XWAYLANDS="$steam_mode" DXVK_HDR="$hdr_enabled" LD_PRELOAD="$ld_preload_pass" "''${to_run[@]}"

      then
        ## } -r "''${rate:-$refresh}" -W "$width" -H "$height" $mangoapp_flag "$@"; then
        break
      elif [[ "$steam_mode" == "0" ]]; then
        break
      else
        code=$?
        if [[ "$code" -eq 143 || "$code" -eq 137 ]]; then
          echo "gamescope exited normally"
          break
        fi
        echo "gamescope exited with code $code, retrying in 1 second..."
        sleep 1
      fi

    done

    #if [[ -v mangoapp_file ]]; then
    #  rm -f "$mangoapp_file"
    #fi
    if [[ -v mangohud_file ]]; then
      rm -f "$mangohud_file"
    fi
  '';

  gsc-watcher = pkgs.writeShellScriptBin "gsc-watcher" ''
    vrr_pid=""
    toggle_vrr() {
      # Work around Hyprland Auto-HDR modesetting instability with VRR on some displays (Thanks TCL)
      #echo "gsc: VRR mode: $vrr_mode"
      if [[ "$GSC_MODESET_NOVRR" == "1" ]]; then
        if ! ${pkgs.procps}/bin/pgrep -x "novrr" >/dev/null; then
          (${set_vrr} 0 && sleep 10 && ${set_vrr} "1") &
          vrr_pid=$!
        fi
      fi
    }

    # MangoWM specifically has an issue with gamescope losing fullscreen on first game launch
    mango_redo_fullscreen() {
      local client_json client_id is_fullscreen

      client_json=$(mmsg get focusing-client)
      client_id=$(jq -r '.id' <<< "$client_json")
      is_fullscreen=$(jq -r '.is_fullscreen' <<< "$client_json")

      if [[ "$is_fullscreen" == "false" ]]; then
        mmsg dispatch togglefullscreen client,"$client_id"
      fi
    }

    # Vars to help find screenshot dir
    USER_LOG="$HOME/.steam/steam/logs/connection_log.txt"
    STEAM_USERID=$(${pkgs.gnugrep}/bin/grep -Po '\[U:1:\K[0-9]+' "$USER_LOG" | tail -n1)
    SCREENSHOT_BASE="$HOME/.local/share/Steam/userdata/$STEAM_USERID/760/remote"
    app_id=""
    latest_screenshot=""
    ${pkgs.expect}/bin/unbuffer ${gsc}/bin/gsc "$@" 2>&1 | while IFS= read -r line; do
      echo "$line"

      # Strip ANSI escape codes
      line=$(echo "$line" | ${pkgs.gnused}/bin/sed -r 's/\x1B\[[0-9;]*[A-Za-z]//g')

      if [[ "$line" == "Adding process "*" for gameID "* ]]; then
        #"''$()"
        new_app_id="''${line##*for gameID }"
        if [[ "$app_id" != "$new_app_id" ]]; then
          app_id="$new_app_id"
          screenshot_dir="$SCREENSHOT_BASE/$app_id/screenshots"
          latest_jpg="$(ls -t "$screenshot_dir"/*.jpg 2>/dev/null | head -n1)"
        fi
      elif [[ "$line" == "[gamescope] [Info]  xwm: Screenshot saved to "*".png" ]]; then
        if [[ "$curr_colorspace" == "HDR" ]]; then
          # Brighten tonemapped HDR screenshot because Steam underexposes them
          screenshot_dir="$SCREENSHOT_BASE/$app_id/screenshots"
          echo "Checking screenshot dir for APPID $app_id: $screenshot_dir"

          loop_count=0
          while true; do
            sleep 1
            latest_jpg="$(ls -t "$screenshot_dir"/*.jpg 2>/dev/null | head -n1)"

            # Check if the newest file changed
            if [[ "$latest_jpg" != "$latest_screenshot" ]]; then
              echo "Brightening HDR screenshot: $latest_jpg"
              #cp "$latest_jpg" "$latest_jpg".orig
              thumbnail="$screenshot_dir/thumbnails/$(basename "$latest_jpg")"
              (
                ${pkgs.imagemagick}/bin/magick "$latest_jpg" -brightness-contrast 8x16 "$latest_jpg"
                ${pkgs.imagemagick}/bin/magick "$thumbnail" -brightness-contrast 8x16 "$thumbnail"
              ) &
              latest_screenshot="$latest_jpg"
              break
            fi
            (( loop_count++ ))
            if (( loop_count >= 5 )); then
              echo "No screenshot found, stopping."
              break
            fi
          done
        fi
      elif [[ "$line" == "[Gamescope WSI]"* && "$line" == *"colorspace:"* ]]; then
        if [[ "$line" == *"VK_COLOR_SPACE_HDR10_ST2084_EXT"* \
           || "$line" == *"VK_COLOR_SPACE_EXTENDED_SRGB_LINEAR_EXT"* ]]; then
          if [[ "''${last_colorspace:-}" != "HDR" ]]; then
            echo "gsc: Detected HDR swapchain: $line" >&2
            curr_colorspace="HDR"
            if [[ "$GSC_HDR_MODESET" == "1" ]]; then
              if [[ "$XDG_CURRENT_DESKTOP" == "sway" ]]; then
                if command -v sway-toggle-hdr >/dev/null 2>&1; then
                  sway-toggle-hdr on
                else
                  focused_display=$(swaymsg -t get_outputs | ${pkgs.jq}/bin/jq -r '.[] | select(.focused==true) | .name')
                  swaymsg output $focused_display hdr on
                fi
              elif [[ "$XDG_CURRENT_DESKTOP" == "jay" ]]; then
                jay-toggle-hdr on
              elif [[ "$XDG_CURRENT_DESKTOP" == "mango" ]]; then
                mmsg dispatch togglehdr,on
                mango_redo_fullscreen
              elif [[ "$XDG_CURRENT_DESKTOP" == "Hyprland" ]]; then
                hyprctl eval "hl.dispatch(hl.dsp.window.fullscreen())"
                hypr-toggle-hdr on
                hyprctl eval "hl.dispatch(hl.dsp.window.fullscreen())"
              fi
            fi
          fi
        elif [[ "$line" == *"VK_COLOR_SPACE_SRGB_NONLINEAR_KHR"* ]]; then
          if [[ "''${last_colorspace:-}" != "SDR" ]]; then
            echo "gsc: Detected SDR swapchain: $line" >&2
            curr_colorspace="SDR"
            if [[ "$GSC_HDR_MODESET" == "1" ]]; then
              if [[ "$XDG_CURRENT_DESKTOP" == "sway" ]]; then
                if command -v sway-toggle-hdr >/dev/null 2>&1; then
                  sway-toggle-hdr off
                else
                  focused_display=$(swaymsg -t get_outputs | ${pkgs.jq}/bin/jq -r '.[] | select(.focused==true) | .name')
                  swaymsg output $focused_display hdr off
                fi
              elif [[ "$XDG_CURRENT_DESKTOP" == "jay" ]]; then
                jay-toggle-hdr off
              elif [[ "$XDG_CURRENT_DESKTOP" == "mango" ]]; then
                mmsg dispatch togglehdr,off
                mango_redo_fullscreen
              elif [[ "$XDG_CURRENT_DESKTOP" == "Hyprland" ]]; then
                hyprctl eval "hl.dispatch(hl.dsp.window.fullscreen())"
                hypr-toggle-hdr off
                hyprctl eval "hl.dispatch(hl.dsp.window.fullscreen())"
              fi
            fi
          fi
        fi
        if [[ "$curr_colorspace" != "$last_colorspace" ]]; then
          #if [[ "$GSC_HDR_MODESET" == "1" ]]; then
          #  toggle_vrr
          #fi
          last_colorspace="$curr_colorspace"
        fi
      # "''$()"
      elif [[ "''${last_colorspace:-}" != "HDR" ]] && [[ "$line" == "Game Recording - game stopped"* || "$line" == "Removing process"*"for gameID"* ]]; then
        # Restore HDR on game exit, or Gamescope will lose HDR capability for next launched game
        if [[ "$GSC_HDR_MODESET" == "1" ]]; then
          if [[ "$XDG_CURRENT_DESKTOP" == "sway" ]]; then
            curr_colorspace="HDR"
            if command -v sway-toggle-hdr >/dev/null 2>&1; then
              sway-toggle-hdr on
            else
              focused_display=$(swaymsg -t get_outputs | ${pkgs.jq}/bin/jq -r '.[] | select(.focused==true) | .name')
              swaymsg output $focused_display hdr on
            fi
          elif [[ "$XDG_CURRENT_DESKTOP" == "jay" ]]; then
            jay-toggle-hdr on
          elif [[ "$XDG_CURRENT_DESKTOP" == "mango" ]]; then
            mmsg dispatch togglehdr,on
            mango_redo_fullscreen
          elif [[ "$XDG_CURRENT_DESKTOP" == "Hyprland" ]]; then
            # Assuming cm_auto_hdr > 0, switching back to SDR is fine
            hypr-toggle-hdr off
          fi

          toggle_vrr
        fi
        last_colorspace="HDR"
      else
        pattern='method return time=* sender=:* -> destination=:* serial=* reply_serial=2'
        if [[ "$line" == $pattern ]]; then
          # Respond to "Switch to Desktop" without -steamos3
          /usr/bin/env steam -shutdown
        fi
      fi
    done

    # Restore VRR if gamescope closes while toggle job is running
    if [[ -n "''${vrr_pid:-}" ]] && ${pkgs.procps}/bin/kill -0 "$vrr_pid" 2>/dev/null; then # "''$()"
      ${pkgs.procps}/bin/kill -9 "$vrr_pid" 2>/dev/null
      wait "$vrr_pid" 2>/dev/null
      ${set_vrr} "1"
    fi
  '';

  gsc-tv = let debandConfig = pkgs.writeText "deband.conf" ''
    # Ref: https://github.com/DadSchoorse/vkBasalt/issues/225
    effects = deband
    depthCapture = off
    enableOnLaunch = True
    debandAvgdiff = 2.0
    debandMaxdiff = 4.0
    debandMiddiff = 3.0
    debandRange = 20
    debandIterations = 1
  ''; in
  pkgs.writeShellScriptBin "gsc-tv" ''
    pushd ~
    
    if pgrep -x steam >/dev/null; then
      echo "Error: Steam is already running." >&2
      exit 1
    fi

    # Custom Res, Refresh
    OUTPUT="HDMI-A-1"
    WIDTH=3840
    HEIGHT=2160
    REFRESH=120
    SINK="alsa_output.pci-0000_03_00.1.pro-output-9"
    VRR=1

    usage() {
      echo "Usage: $0 [-W WIDTH] [-H HEIGHT] [-r REFRESH] [-O OUTPUT] [-A SINK] [-n (no VRR)]" >&2
      exit 1
    }

    while getopts ":W:H:r:O:A:n" opt; do
      case "$opt" in
        W) WIDTH="$OPTARG" ;;
        H) HEIGHT="$OPTARG" ;;
        r) REFRESH="$OPTARG" ;;
        O) OUTPUT="$OPTARG" ;;
        A) SINK="$OPTARG" ;;
        n) VRR=0 ;;
        \?) echo "Invalid option: -$OPTARG" >&2; usage ;;
        :)  echo "Option -$OPTARG requires an argument." >&2; usage ;;
      esac
    done

    shift $((OPTIND - 1))

    default_speakers="$(${pkgs.pulseaudio}/bin/pactl get-default-sink)"
    gsr_status="$(${pkgs.systemd}/bin/systemctl --user is-active gpu-screen-recorder.service)"
    
    ${pkgs.pulseaudio}/bin/pactl set-default-sink "$SINK" # TV speakers
    if [[ "$XDG_CURRENT_DESKTOP" = "KDE" ]]; then
      ${pkgs.kdePackages.libkscreen}/bin/kscreen-doctor output.HDMI-A-1.enable output.DP-1.disable output.DP-2.disable
      if [[ "$VRR" = "0" ]]; then
        kde_vrr_policy=$(${pkgs.kdePackages.libkscreen}/bin/kscreen-doctor -j | ${pkgs.jq}/bin/jq -r '.outputs[] | select(.name=="HDMI-A-1") | .vrrPolicy')
        ${pkgs.kdePackages.libkscreen}/bin/kscreen-doctor output.HDMI-A-1.vrrpolicy.never
      fi
    elif [[ "$XDG_CURRENT_DESKTOP" = "Hyprland" ]]; then
      # Set vrr in the same call that enables the output: Hyprland's monitor rule
      # comparison ignores vrr, so a later vrr-only hl.monitor() is a no-op.
      hyprctl eval "hl.monitor({ output = \"$OUTPUT\", disabled = false, mode = \"''${WIDTH}x''${HEIGHT}@''${REFRESH}\", scale = 1.5, vrr = $VRR, bitdepth = 10, cm = \"hdr\" })"
      hyprctl monitors -j | ${pkgs.jq}/bin/jq -r '.[].name' | while read -r m; do
        [[ "$m" != "$OUTPUT" ]] && hyprctl eval "hl.monitor({ output = \"$m\", disabled = true })"
      done

      (sleep 2 && [ "$gsr_status" = "active" ] && systemctl --user restart gpu-screen-recorder.service) &
    elif [[ "$XDG_CURRENT_DESKTOP" = "sway" ]]; then
      # Gamescope won't allow HDR when launching games, unless already in HDR
      # Lock keeps the sway VRR fullscreen script from re-enabling adaptive sync
      [[ "$VRR" = "0" ]] && touch "$XDG_RUNTIME_DIR"/sway_vrr_lock
      swaymsg output "$OUTPUT" enable mode "$WIDTH"x"$HEIGHT"@"$REFRESH"Hz pos 0 0 render_bit_depth 10 hdr on adaptive_sync $([ "$VRR" = "1" ] && echo on || echo off)
      swaymsg -t get_outputs | ${pkgs.jq}/bin/jq -r --arg output "$OUTPUT" '.[] | select(.name | test($output) | not).name' | ${pkgs.findutils}/bin/xargs -r -I{} swaymsg output {} disable
      (sleep 2 && [ "$gsr_status" = "active" ] && systemctl --user restart gpu-screen-recorder.service) &
    elif [[ "$XDG_CURRENT_DESKTOP" = "jay" ]]; then
      displays=$(${pkgs.jay}/bin/jay randr | ${pkgs.gawk}/bin/awk '
        /^      [A-Z].*:$/{
          connector = $1
          sub(/:$/, "", connector)
        }
        /product:/{print connector}
      ')

      # Snapshot current state
      declare -A jay_enabled
      while IFS= read -r line; do
        if [[ "$line" =~ ^[[:space:]]{6}([A-Z][^:]+):$ ]]; then
          connector="''${BASH_REMATCH[1]}"
        elif [[ "$line" =~ position: ]]; then
          jay_enabled["$connector"]=true
        fi
      done < <(${pkgs.jay}/bin/jay randr)

      ${pkgs.jay}/bin/jay randr output "$OUTPUT" colors set bt2020 pq
      ${pkgs.jay}/bin/jay randr output "$OUTPUT" format set xrgb2101010
      ${pkgs.jay}/bin/jay randr output "$OUTPUT" enable
      ${pkgs.jay}/bin/jay randr output "$OUTPUT" non-desktop false
      ${pkgs.jay}/bin/jay randr output "$OUTPUT" vrr set-mode $([ "$VRR" = "1" ] && echo variant1 || echo never)
      ${pkgs.jay}/bin/jay randr output "$OUTPUT" mode $WIDTH $HEIGHT $REFRESH
      jay-toggle-hdr on

      for display in $displays; do
        [ "$display" = "$OUTPUT" ] && continue
        echo "Disabling $display"
        ${pkgs.jay}/bin/jay randr output "$display" disable
      done

      if ! pgrep -f xwayland-satellite > /dev/null; then
        xwayland-satellite &
        disown %1
      fi

      sleep 3 && ${pkgs.xrandr}/bin/xrandr --output "$OUTPUT" --primary
    elif [[ "$XDG_CURRENT_DESKTOP" = "mango" ]]; then
      cp ~/.config/mango/monitors.conf ~/.config/mango/monitors.conf.bak

      CANDIDATE="$WIDTH"x"$HEIGHT"@"$REFRESH"

      if ${pkgs.wlr-randr}/bin/wlr-randr --output "$OUTPUT" --on --mode "$CANDIDATE"; then
        echo "Set $OUTPUT to $CANDIDATE"
      else
        BEST=$(${pkgs.wlr-randr}/bin/wlr-randr --json | ${pkgs.jq}/bin/jq -r \
          --arg output "$OUTPUT" --argjson tw "$WIDTH" --argjson th "$HEIGHT" --argjson tr "$REFRESH" '
          .[] | select(.name == $output) | .modes
          | map({w: .width, h: .height, r: .refresh,
             res_pen:  (if .width == $tw and .height == $th then 0 else 1000000 end),
             res_dist: (((.width - $tw) | fabs) + ((.height - $th) | fabs)),
             ref_dist: (if $tr > 0 then ((.refresh - $tr) | fabs) else 0 end)})
          | sort_by([.res_pen, .res_dist, .ref_dist])
          | .[0]
          | if . == null then "NONE" else "\(.w)x\(.h)@\(.r)Hz" end
        ')

        echo "Closest match: $BEST" >&2
        if ${pkgs.wlr-randr}/bin/wlr-randr --output "$OUTPUT" --on --mode "$BEST"; then
          echo "Set $OUTPUT to $BEST"
        fi
      fi

      # Disable every other enabled output.
      ${pkgs.wlr-randr}/bin/wlr-randr | ${pkgs.gawk}/bin/awk '
        /^[^[:space:]]/ { out=$1 }
        /Enabled: yes/ { print out }
      ' | while IFS= read -r out; do
        [ "$out" = "$OUTPUT" ] && continue
        ${pkgs.wlr-randr}/bin/wlr-randr --output "$out" --off
      done
      if [[ "$VRR" = "0" ]]; then
        # Lock keeps mango-fullscreen-vrr from re-enabling adaptive sync
        touch "$XDG_RUNTIME_DIR"/mango_vrr_lock
        ${pkgs.wlr-randr}/bin/wlr-randr --output "$OUTPUT" --adaptive-sync disabled
      fi
      sleep 0.5
      mmsg dispatch togglehdr,on,"$OUTPUT"
    fi

    # Workaround for HDMI 2.0 banding in 4K
    kernel="$(uname -r | cut -d- -f1)"
    if [[ $OUTPUT == HDMI* ]] && [[ "$(printf '%s\n' "$kernel" "7.1" | sort -V | head -n1)" != "7.1" ]]; then
      # Reduce banding for 4:2:0 chroma
      if [ $((WIDTH * HEIGHT)) -gt $((2560 * 1440)) ]; then
        export ENABLE_VKBASALT=1
        export VKBASALT_CONFIG_FILE="${debandConfig}"
      fi
    fi

    # -steamos3 flag prevents DualSense input from passing through the overlay, but limits to 1080p with --xwayland-count 2 -- env STEAM_MULTIPLE_XWAYLANDS=1
    # Doesn't fix all games, and breaks FSR1
    # Allows scripts like steamos-session-select to run when "Switch to Desktop" is selected, which we (can) override
    #  Also seems to prevent AVIF HDR screenshots from saving...
    (sleep 10 && ${pkgs.bluez}/bin/bluetoothctl power on) &
    #"''$()"
    sleep 3 && env GSC_HDR_MODESET="''${GSC_HDR_MODESET:-1}" GSC_MODESET_NOVRR=0 ${gsc-watcher}/bin/gsc-watcher -e -r $REFRESH -- env ENABLE_VKBASALT="$ENABLE_VKBASALT" steam -tenfoot -pipewire-dmabuf -console -cef-force-gpu
    # sleep 3 && env GSC_HDR_MODESET=1 ${gsc-watcher}/bin/gsc-watcher -e -r $REFRESH -- steam -tenfoot -pipewire-dmabuf -console -cef-force-gpu -steamos3
    # May also disable Bluetooth (toggle is default off...)

    if [[ "$XDG_CURRENT_DESKTOP" = "KDE" ]]; then
      ${pkgs.kdePackages.libkscreen}/bin/kscreen-doctor output.DP-1.enable output.DP-2.enable output.DP-1.position.0,0 output.DP-1.primary output.DP-2.position.2560,180 output.HDMI-A-1.disable # Restore monitor setup
      if [[ -n "''${kde_vrr_policy:-}" ]]; then
        case "$kde_vrr_policy" in
          0) kde_vrr_policy=never ;; 1) kde_vrr_policy=always ;; 2) kde_vrr_policy=automatic ;;
        esac
        ${pkgs.kdePackages.libkscreen}/bin/kscreen-doctor output.HDMI-A-1.vrrpolicy."$kde_vrr_policy"
      fi
    elif [[ "$XDG_CURRENT_DESKTOP" = "Hyprland" ]]; then
      #mv ~/.config/hypr/displays.conf.gsc ~/.config/hypr/displays.conf
      hyprctl reload
      (sleep 2 && [ "$gsr_status" = "active" ] && systemctl --user restart gpu-screen-recorder.service) &
    elif [[ "$XDG_CURRENT_DESKTOP" = "sway" ]]; then
      rm -f "$XDG_RUNTIME_DIR"/sway_vrr_lock
      (${pkgs.coreutils}/bin/timeout 5 kanshi) &
      swaymsg reload # Contains exec_always kanshi
      (sleep 2 && [ "$gsr_status" = "active" ] && systemctl --user restart gpu-screen-recorder.service) &
    elif [[ "$XDG_CURRENT_DESKTOP" = "jay" ]]; then
      # Restore previous state
      for display in "''${!jay_enabled[@]}"; do
        if [ "''${jay_enabled[$display]}" = "true" ]; then
          ${pkgs.jay}/bin/jay randr output "$display" enable
        else
          ${pkgs.jay}/bin/jay randr output "$display" disable
        fi
      done
      # Disable OUTPUT if it wasn't enabled before
      if [ "''${was_enabled[$OUTPUT]}" != "true" ]; then
        ${pkgs.jay}/bin/jay randr output "$OUTPUT" disable
      fi
    elif [[ "$XDG_CURRENT_DESKTOP" = "mango" ]]; then
      rm -f "$XDG_RUNTIME_DIR"/mango_vrr_lock
      mv ~/.config/mango/monitors.conf.bak ~/.config/mango/monitors.conf
      ${pkgs.mango}/bin/mmsg dispatch reload_config
      (sleep 1 && ${pkgs.coreutils}/bin/timeout 2 kanshi) &
      (sleep 5 && ${pkgs.coreutils}/bin/timeout 2 kanshi) &
    fi
    ${pkgs.pulseaudio}/bin/pactl set-default-sink "$default_speakers" # Desktop speakers
  '';
in 
{
  nixpkgs.overlays = [
  	outputs.overlays.unstable-packages
  	outputs.overlays.legacy-packages
  	outputs.overlays.additions
  	outputs.overlays.modifications
  ];

  programs = {
    steam = {
      extraPackages = with pkgs; [
        gamescope
        gamescope-wsi
      ];

      extraCompatPackages = with pkgs; [
        gamescope-wsi
      ];

      gamescopeSession = {
        enable = true;
        env = {
          #MANGOHUD = "0";
          #MANGOHUD_CONFIG = "read_cfg,no_display";
          #MANGOHUD_CONFIGFILE="~/.config/MangoHud/MangoHud.conf";
          #VK_LOADER_LAYERS_DISABLE = "VK_LAYER_MANGOHUD_overlay_64_x86_64,VK_LAYER_MANGOHUD_overlay_32_x86";
          #WLR_RENDERER = "vulkan";
          DXVK_HDR = "1"; # Works with VKD3D-Proton, confirmed required as of Proton 9.0-3
          ENABLE_GAMESCOPE_WSI = "1";
          ENABLE_HDR_WSI = "0";
          STEAM_MULTIPLE_XWAYLANDS = "1";
          PROTON_ENABLE_AMD_AGS = "1";
          WLR_XWAYLAND = "${pkgs.xwayland}/bin/Xwayland";
        };
        args = [
          "-f"
          "--xwayland-count 2"
          #"--mangoapp"
          #"--expose-wayland" # Seems to break games when HDR enabled
          "--hdr-enabled"
          "--adaptive-sync"
          "-F fsr"
          #"--hdr-debug-force-output"
          #"--hdr-sdr-content-nits 500"
          #"--hdr-itm-enable"
          #"--hdr-itm-target-nits=700"
          #"--hdr-itm-sdr-nits=300"
        ];
      };
    };

    gamescope = {
      enable = true;
      capSysNice = false; # Needed or gamescope fails within Steam; Band-aided with ananicy
      env = {
        #MANGOHUD = "0";
        #MANGOHUD_CONFIG = "read_cfg,no_display,blacklist=test";
        #MANGOHUD_CONFIGFILE="~/.config/MangoHud/MangoHud.conf";
        #VK_LOADER_LAYERS_DISABLE = "VK_LAYER_MANGOHUD_overlay_64_x86_64,VK_LAYER_MANGOHUD_overlay_32_x86";
        #WLR_RENDERER = "vulkan";
        DXVK_HDR = "1";
        ENABLE_GAMESCOPE_WSI = "1";
        ENABLE_HDR_WSI = "0";
        WLR_XWAYLAND = "${pkgs.xwayland}/bin/Xwayland";
      };
      args = [
        "-f"
        #"--backend sdl" # https://github.com/ValveSoftware/gamescope/issues/1622 and causes stutter (maybe https://github.com/ValveSoftware/gamescope/issues/995)
        "--hdr-enabled"
        "--adaptive-sync"
        "--force-grab-cursor"
        "--immediate-flips"
        #"-r 360" # Default that is a multiple of 120 and 180
        #"--mangoapp"
        "-F fsr"
        "--fsr-sharpness 8"
        "--hide-cursor-delay 10000"
        "--sdr-gamut-wideness 0"
        "--hdr-sdr-content-nits 203"
        "--hdr-itm-sdr-nits 203"
      ];
    };
  };

  environment = {
  	systemPackages = with pkgs; [
  	  gsc
  	  gsc-tv
  	  gsc-watcher
  	  optifg-min
  	  lsfg-min
  	  lsfg-vk
  	  novrr

  	  # https://github.com/ValveSoftware/steam-for-linux/issues/11479
  	  # cd to /tmp to somehow avoid stutters with VRR
  	  (if config.programs.steam.gamescopeSession.enable then (pkgs.writeTextDir "share/applications/steam-gamescope.desktop" ''
  	    [Desktop Entry]
  	    Name=Steam (Gamescope)
  	    Comment=Launch Steam via Gamescope (Embedded)
  	    Exec=/usr/bin/env bash -c "cd /tmp && gsc -e -- steam -tenfoot -pipewire-dmabuf -console -cef-force-gpu"
  	    Icon=steam
  	    Type=Application
  	    Categories=Game;
  	  '') else null)
  	  (if config.programs.gamescope.enable then gamescope-wsi else null)
  	];
  };
}
