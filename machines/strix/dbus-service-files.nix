{
  config,
  lib,
  pkgs,
  ...
}:
let
  deduplicated = pkgs.runCommand "dbus-service-files" { } ''
    ${lib.getExe pkgs.nushell} --no-config-file ${./dbus-service-files.nu} \
      ${generated} ${config.system.path}/share/dbus-1/services "$out"
  '';
  generated = pkgs.makeDBusConf.override {
    inherit (config.services.dbus) apparmor;
    dbus = config.services.dbus.dbusPackage;
    suidHelper = "${config.security.wrapperDir}/dbus-daemon-launch-helper";
    serviceDirectories = config.services.dbus.packages;
  };
in
{
  environment.etc."dbus-1".source = lib.mkForce deduplicated;
  systemd.services.dbus-broker.restartTriggers = [ deduplicated ];
  systemd.user.services.dbus-broker.restartTriggers = [ deduplicated ];
}
