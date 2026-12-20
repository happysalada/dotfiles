# Symposium - "AI the Rust way". Ships as `cargo agents`, a cargo subcommand.
#
# It reads the workspace dependency graph (`cargo metadata`), matches each crate
# against symposium-dev/recommendations plugin manifests, and installs the
# skills/hooks/MCP servers those plugins declare, so guidance comes from the
# crate version in the lock file rather than the model's memory.
#
# The build is nixpkgs' `symposium`, so it comes from the binary cache instead
# of compiling the crate; this file is only the runtime wiring nixpkgs leaves
# out. Wrapped with cargo and git on PATH: it shells out to both, and neither
# is a build input, so unwrapped it would pick up the ambient PATH.
{
  lib,
  symlinkJoin,
  makeBinaryWrapper,
  symposium,
  cargo,
  git,
}:

# symlinkJoin rather than overrideAttrs, for the same reason as crw.nix: a
# postInstall would change symposium's derivation hash and cost a source build
# for a PATH prefix.
symlinkJoin {
  name = "symposium-${symposium.version}";
  paths = [ symposium ];

  nativeBuildInputs = [ makeBinaryWrapper ];

  # cargo metadata probes rustc even though it never compiles, and sccache
  # cannot reach its server from Codex's network-restricted sandbox.
  postBuild = ''
    wrapProgram $out/bin/cargo-agents \
      --set-default RUSTC_WRAPPER "" \
      --prefix PATH : ${
        lib.makeBinPath [
          cargo
          git
        ]
      }
  '';

  inherit (symposium) version;

  meta = symposium.meta // {
    platforms = lib.platforms.unix;
  };
}
