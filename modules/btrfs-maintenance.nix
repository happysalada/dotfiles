# Scheduled btrfs upkeep for both disks: a monthly scrub and a daily balance.
# Data is the `single` profile, so a scrub detects bad data but can only repair
# metadata (DUP); it tells you when to restore from backup.
{
  lib,
  pkgs,
  ...
}:
let
  # The usage filters live in the script: a fixed threshold goes dead once the
  # filesystem fills past it, and a filter below the fill selects nothing.
  balanceService = fs: {
    name = "btrfs-balance-${fs.name}";
    value = {
      description = "Balance sparse btrfs chunks on ${fs.path}";
      # the backup drive is nofail and may be absent
      unitConfig.ConditionPathIsMountPoint = fs.path;
      path = [ pkgs.btrfs-progs ];
      # A balance can run for hours; a switch must not abort it mid-pass.
      restartIfChanged = false;
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "${pkgs.nushell}/bin/nu --no-config-file ${./btrfs-balance.nu} ${fs.path}";
        Nice = 19;
        IOSchedulingClass = "idle";
      };
    };
  };

  # Daily, after the nightly backups and clear of the monthly check and scrub.
  balanceTimer = fs: {
    name = "btrfs-balance-${fs.name}";
    value = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = "*-*-* 05:00:00";
        Persistent = true;
      };
    };
  };

  filesystems = [
    {
      name = "root";
      path = "/";
    }
    {
      name = "backup";
      path = "/mnt/backup";
    }
  ];
in
{
  services.btrfs.autoScrub = {
    enable = true;
    fileSystems = map (fs: fs.path) filesystems;
    # clear of the nightly backups; the units run at idle IO priority
    interval = "*-*-01 04:30:00";
  };

  systemd.services = lib.listToAttrs (map balanceService filesystems);

  systemd.timers = lib.listToAttrs (map balanceTimer filesystems);
}
