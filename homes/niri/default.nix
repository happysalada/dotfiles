# The niri session, as a home-manager module. It sits *alongside* GNOME rather
# than replacing it: GDM offers both, and nothing here runs inside the GNOME
# session. So waybar/swayidle/cliphist are pinned to `niri.service` instead of
# `graphical-session.target` - GNOME reaches that target too, and waybar would
# otherwise start (and fail: mutter has no layer-shell) on every GNOME login.
# mako needs no such treatment: home-manager wires it as a D-Bus activated
# service, so it starts only when something asks for a notification and nothing
# else owns org.freedesktop.Notifications.
{
  pkgs,
  config,
  lib,
  ...
}:
let
  systemctl = "${pkgs.systemd}/bin/systemctl";
  systemdRun = "${pkgs.systemd}/bin/systemd-run";

  # swayidle fires a timeout action exactly once, so "skip if busy" would leave
  # the laptop awake all night after a build that ended at minute 40 - retry
  # instead. Its resume command kills the waiter on the first keypress, so it
  # can only ever fire while you are actually away.
  #
  # `systemctl suspend` fails while any logind *block* inhibitor is up, which
  # makes this honour the lock Claude holds and `keepawake`. --check-inhibitors=yes
  # is not redundant: logind enforces the lock either way, but the default "auto"
  # only client-side-checks TTY callers, and this runs from a systemd unit -
  # asking explicitly gets the refusal before the D-Bus call and names the
  # blocker. The pgrep covers the one case with no lock holder: nix-daemon forks
  # a child per connection, so a count above 1 means a build is live (`nix
  # develop` and `nix repl` hold an idle connection and read as busy too).
  deferredSuspend = pkgs.writeShellScript "deferred-suspend" ''
    sleep_inhibited() {
      ${pkgs.systemd}/bin/systemd-inhibit --list --json=short \
        | ${pkgs.jq}/bin/jq -e \
          'any(.[]; .mode == "block" and (.what | split(":") | index("sleep") != null))' >/dev/null
    }

    while true; do
      if [ "$(${pkgs.procps}/bin/pgrep -c -x nix-daemon)" -le 1 ] \
        && ! sleep_inhibited \
        && ! ${systemctl} is-active --quiet 'fundies-server@*.service' \
        && ${systemctl} suspend --check-inhibitors=yes; then
        exit 0
      fi
      ${pkgs.coreutils}/bin/sleep 60
    done
  '';

  # swayidle execs its commands with wordexp+execvp rather than a shell, so a
  # `|| true` in the config string would arrive at systemctl as an argument. The
  # shell has to live here instead: `--collect` unloads the unit the moment the
  # suspend script exits, so by the time this runs there is usually nothing left
  # to stop - which systemctl reports as a failed stop on every single wake.
  cancelDeferredSuspend = pkgs.writeShellScript "cancel-deferred-suspend" ''
    ${systemctl} --user stop deferred-suspend 2>/dev/null || true
  '';
in
{
  home.packages = with pkgs; [
    # screenshot/annotate pipeline; niri's own `screenshot` action covers the
    # common case, these are for scripting and for `grim -g "$(slurp)"`
    grim
    slurp
    swappy

    # media keys in the niri config call these
    brightnessctl
    playerctl
    wireplumber # wpctl

    # X11 shim - niri from nixpkgs is built without built-in XWayland
    xwayland-satellite

    # polkit_gnome deliberately NOT here: config.kdl.nix spawns it by store
    # path, and its XDG autostart entry would start a second, failing agent.

    # what the GNOME session gives you for free and niri does not
    networkmanagerapplet # nm-applet, for the tray
    blueman # bluetooth tray applet
    pavucontrol # audio device picker
    wdisplays # arrange monitors when you dock

    adwaita-icon-theme
  ];

  # Without an explicit cursor theme, wayland clients fall back to a tiny X11
  # cursor under niri. This sets it for GTK, XWayland and the compositor at once.
  home.pointerCursor = {
    enable = true;
    package = pkgs.adwaita-icon-theme;
    name = "Adwaita";
    size = 24;
    gtk.enable = true;
    x11.enable = true;
  };

  # niri hot-reloads this file on save, so most tweaks need no rebuild - but
  # the file is a read-only store symlink, so edit it here and `switch`.
  xdg.configFile."niri/config.kdl".text = import ./config.kdl.nix { inherit pkgs config; };

  # launcher (the rofi replacement)
  programs.fuzzel = import ./fuzzel.nix { inherit pkgs; };

  programs.waybar = import ./waybar.nix { inherit pkgs; } // {
    systemd = {
      enable = true;
      # see the header comment - not graphical-session.target
      targets = [ "niri.service" ];
    };
  };

  # notifications (D-Bus activated)
  services.mako = import ./mako.nix { inherit pkgs; };

  # lock screen
  #
  # NOTE: swaylock authenticates through PAM, so it needs
  # `security.pam.services.swaylock = { };` at the NixOS level. Without it the
  # lock screen accepts no password and you must switch VTs.
  programs.swaylock = {
    enable = true;
    settings = {
      color = "000000";
      bs-hl-color = "ee5396";
      key-hl-color = "3ddbd9";
      inside-color = "00000000";
      inside-clear-color = "00000000";
      inside-ver-color = "00000000";
      inside-wrong-color = "00000000";
      ring-color = "262626";
      ring-clear-color = "fedc69";
      ring-ver-color = "78a9ff";
      ring-wrong-color = "ee5396";
      line-color = "00000000";
      line-clear-color = "00000000";
      line-ver-color = "00000000";
      line-wrong-color = "00000000";
      separator-color = "00000000";
      text-color = "c8ccd4";
      indicator-radius = 90;
      indicator-thickness = 6;
      # a stray Enter on an empty field is not a failed attempt
      ignore-empty-password = true;
      show-failed-attempts = true;
    };
  };

  # idle: dim -> lock -> screen off -> suspend
  #
  # Timeouts assume AC as often as not, deliberately conservative because the
  # display is the biggest draw here. Only the last step is conditional:
  # dimming, locking and blanking happen on schedule whatever is running -
  # suspending mid-build is what costs you. swayidle itself is not
  # inhibitor-aware (its only lock is a `delay` for before-sleep), so the
  # condition has to live in the action.
  services.swayidle = {
    enable = true;
    systemdTargets = [ "niri.service" ];
    events = {
      # lock before suspending, so resuming always lands on the lock screen
      before-sleep = "${lib.getExe pkgs.swaylock} -f";
      # `loginctl lock-session` routes here
      lock = "${lib.getExe pkgs.swaylock} -f";
    };
    timeouts = [
      {
        timeout = 300; # 5 min - dim, and let a keypress undo it
        command = "${lib.getExe pkgs.brightnessctl} -s set 10%";
        resumeCommand = "${lib.getExe pkgs.brightnessctl} -r";
      }
      {
        timeout = 600; # 10 min - lock
        command = "${lib.getExe pkgs.swaylock} -f";
      }
      {
        timeout = 660; # 11 min - screen off (locked one minute earlier)
        command = "${pkgs.niri}/bin/niri msg action power-off-monitors";
      }
      {
        timeout = 1800; # 30 min - suspend, unless something is still running
        command = "${systemdRun} --user --quiet --collect --unit=deferred-suspend ${deferredSuspend}";
        resumeCommand = "${cancelDeferredSuspend}";
      }
    ];
  };

  # clipboard history, bound to Mod+V through fuzzel
  services.cliphist = {
    enable = true;
    systemdTargets = [ "niri.service" ];
    allowImages = true;
  };
}
