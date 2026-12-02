# Desktop alert when a filesystem crosses a free-space threshold, or when btrfs
# metadata runs out of room to grow. The unit runs as the desktop user, because
# notify-send talks to that user's session bus.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.storageSpaceAlert;

  script = pkgs.writeText "storage-space-alert.nu" ''
    def main [] {
      let path = $env.ALERT_PATH
      let df = (df-reading $path)
      let btrfs = (btrfs-reading $path)
      let level = ([$df.level $btrfs.level] | math max)
      let names = ["ok" "warning" "critical"]
      let state = ($env.STATE_DIR | path join "level")
      let previous = (try { open --raw $state | str trim } catch { "ok" })
      let meta = if $btrfs.detail == "" { "" } else { ", " + $btrfs.detail }
      print $"storage-space-alert: ($path) ($df.used_pct)% used, ($df.free_gib) GiB free($meta) -> ($names | get $level); previous ($previous)"
      if ($names | get $level) == $previous { return }
      save-level $state ($names | get $level)
      if ($names | get $level) == "ok" { return }
      notify $level $df $btrfs $path
    }

    def save-level [state: string, level: string] {
      $level | save --force $state
    }

    def notify [level: int, df: record, btrfs: record, path: string] {
      let urgency = if $level == 2 { "critical" } else { "normal" }
      let title = if $btrfs.level > $df.level {
        $"($path) btrfs metadata headroom is low"
      } else {
        $"($path) filesystem ($df.used_pct)% used"
      }
      let meta = if $btrfs.detail == "" { "" } else { ", " + $btrfs.detail }
      let body = $"($df.free_gib) GiB free($meta)"
      let sent = (^notify-send --app-name storage --urgency $urgency $title $body | complete)
      if $sent.exit_code != 0 {
        print --stderr $"notify-send failed: ($sent.stderr)"
      }
    }

    # Thresholds are free space left, as in disk-space-guard; df's used % is
    # only shown, not compared.
    def df-reading [path: string] {
      let fields = (^df --output=size,avail --block-size=1 $path
        | lines | last | str trim | split row --regex '\s+')
      let size = ($fields.0 | into int)
      let avail = ($fields.1 | into int)
      let free_pct = (($avail * 100) // $size)
      let level = if $free_pct <= ($env.CRITICAL_PERCENT | into int) {
        2
      } else if $free_pct <= ($env.WARNING_PERCENT | into int) {
        1
      } else {
        0
      }
      { level: $level, used_pct: (100 - $free_pct), free_gib: ($avail // 1073741824) }
    }

    # df cannot see this: btrfs refuses a new chunk with hundreds of GiB still
    # free inside existing chunks, which is how metadata exhausted the root
    # filesystem on 2026-12-05. Metadata can grow until the free space inside
    # its chunks and the unallocated pool are both gone.
    def btrfs-reading [path: string] {
      if not (is-btrfs $path) { return { level: 0, detail: "" } }
      let df = (^btrfs filesystem df --raw $path | complete)
      let usage = (^btrfs filesystem usage --raw $path | complete)
      if $df.exit_code != 0 or $usage.exit_code != 0 {
        return { level: 0, detail: "" }
      }
      let m = (metadata-usage $df.stdout)
      let unallocated = (unallocated $usage.stdout)
      let headroom_gib = ((($m.total - $m.used) + $unallocated) // 1073741824)
      let used_pct = (($m.used * 100) // $m.total)
      let level = if $headroom_gib < ($env.METADATA_CRITICAL_GIB | into int) {
        2
      } else if $headroom_gib < ($env.METADATA_WARNING_GIB | into int) {
        1
      } else {
        0
      }
      let unallocated_gib = ($unallocated // 1073741824)
      {
        level: $level,
        detail: $"metadata ($used_pct)% used, ($headroom_gib) GiB headroom, ($unallocated_gib) GiB unallocated",
      }
    }

    def is-btrfs [path: string] {
      (^stat --file-system --format '%T' $path | str trim) == "btrfs"
    }

    # "Metadata, DUP: total=824633720832, used=605247762432"
    def metadata-usage [text: string] {
      let fields = ($text | lines
        | where {|l| $l | str starts-with 'Metadata' }
        | first
        | parse --regex 'total=(?<total>\d+), used=(?<used>\d+)'
        | first)
      { total: ($fields.total | into int), used: ($fields.used | into int) }
    }

    # "    Device unallocated:              181463420928"
    def unallocated [text: string] {
      $text | lines
      | where {|l| $l | str trim | str starts-with 'Device unallocated:' }
      | first
      | str trim
      | split row --regex '\s+'
      | last
      | into int
    }
  '';
in
{
  options.services.storageSpaceAlert = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Alert the desktop when a filesystem crosses a free-space threshold.";
    };

    path = lib.mkOption {
      type = lib.types.str;
      default = "/";
      description = "The filesystem to watch.";
    };

    warningPercent = lib.mkOption {
      type = lib.types.ints.between 1 99;
      default = 15;
      description = "Notify when free space on the filesystem falls to this percentage.";
    };

    criticalPercent = lib.mkOption {
      type = lib.types.ints.between 1 99;
      default = 8;
      description = "Notify with critical urgency when free space falls to this percentage.";
    };

    metadataWarningGiB = lib.mkOption {
      type = lib.types.ints.positive;
      default = 32;
      description = "Notify when btrfs metadata can grow by less than this many GiB: free space in its chunks plus the device's unallocated pool.";
    };

    metadataCriticalGiB = lib.mkOption {
      type = lib.types.ints.positive;
      default = 8;
      description = "Notify with critical urgency when btrfs metadata headroom falls below this many GiB.";
    };

    onCalendar = lib.mkOption {
      type = lib.types.str;
      default = "*:0/10";
      description = "How often to check.";
    };

    user = lib.mkOption {
      type = lib.types.str;
      default = "yt";
      description = "The desktop user whose session bus receives the notification.";
    };

    group = lib.mkOption {
      type = lib.types.str;
      default = "users";
      description = "The group the check runs as.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.criticalPercent < cfg.warningPercent;
        message = "services.storageSpaceAlert.criticalPercent must be below warningPercent.";
      }
      {
        assertion = cfg.metadataCriticalGiB < cfg.metadataWarningGiB;
        message = "services.storageSpaceAlert.metadataCriticalGiB must be below metadataWarningGiB.";
      }
    ];

    systemd.services.storage-space-alert = {
      description = "Alert when ${cfg.path} is running out of space";
      wantedBy = [ ];
      serviceConfig = {
        Type = "oneshot";
        User = cfg.user;
        Group = cfg.group;
        Nice = 10;
        NoNewPrivileges = true;
        StateDirectory = "storage-space-alert";
        StateDirectoryMode = "0755";
        Environment = [
          "ALERT_PATH=${cfg.path}"
          "WARNING_PERCENT=${toString cfg.warningPercent}"
          "CRITICAL_PERCENT=${toString cfg.criticalPercent}"
          "METADATA_WARNING_GIB=${toString cfg.metadataWarningGiB}"
          "METADATA_CRITICAL_GIB=${toString cfg.metadataCriticalGiB}"
          "STATE_DIR=/var/lib/storage-space-alert"
          "XDG_RUNTIME_DIR=/run/user/%U"
          "DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/%U/bus"
        ];
        path = [
          pkgs.coreutils
          pkgs.btrfs-progs
          pkgs.libnotify
        ];
        ExecStart = "${lib.getExe pkgs.nushell} --no-config-file ${script}";
      };
    };

    systemd.timers.storage-space-alert = {
      description = "Check ${cfg.path} free space";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "2min";
        OnCalendar = cfg.onCalendar;
        Persistent = true;
        Unit = "storage-space-alert.service";
      };
    };
  };
}
