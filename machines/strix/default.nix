{
  home-manager,
  agenix,
  nixos-hardware,
  rust-overlay,
  fundies,
  nix-index-database,
  llm-agents,
  iets,
  openlogi,
  bookokratOverlay,
}:
[
  (
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      # The M.2 drive on root port 00:1b.0 reports a correctable Receiver Error
      # about once a second: 519k journal lines in the nine days to 2026-10-13,
      # which is most of what an error scan has to wade through. The identical
      # drive behind 00:1d.4 is silent and this link trains at its full
      # 16 GT/s x4, and both real fixes are closed - the platform disables ASPM
      # outright ("ACPI FADT declares the system doesn't support PCIe ASPM")
      # and both drives already run the newest firmware LVFS has.
      #
      # So mask the three bits that actually fire - RxErr (0), Bad TLP (6), Bad
      # DLLP (7) - in the endpoint's AER Correctable Error Mask. That stops the
      # ERR_COR message reaching the port and nothing else: a replay timer
      # timeout (12) or an advisory non-fatal (13) is the link genuinely
      # degrading and still logs, and uncorrectables are untouched. The counters
      # keep counting whether or not they are masked, so `aer_dev_correctable`
      # under the device stays the way to tell if it is still happening.
      aerMask = pkgs.writeShellScript "nvme-aer-mask" ''
        setpci=${pkgs.pciutils}/bin/setpci
        dev=0000:6c:00.0

        # read-modify-write, so whatever the firmware masked stays masked
        mask=$($setpci -s $dev ECAP_AER+0x14.L)
        test -n "$mask" || { echo "$dev exposes no AER correctable mask" >&2; exit 1; }
        new=$(printf '%08x' $(( 0x$mask | 0xc1 )))
        $setpci -s $dev ECAP_AER+0x14.L=$new
        echo "AER correctable mask on $dev: $mask -> $new"
      '';

      # `asusctl aura effect ...` resets brightness back to Med, so the effect
      # and the per-zone power states go first and `leds set off` goes last -
      # the other way round leaves the keyboard lit. `aura power <zone>` with no
      # flags sets boot/awake/sleep/shutdown all false, i.e. off in every state.
      asusTuning = pkgs.writeShellScript "asus-tuning" ''
        asusctl=${pkgs.asusctl}/bin/asusctl

        $asusctl aura effect static -c 000000 || true
        for zone in keyboard lightbar logo lid rear-glow; do
          $asusctl aura power "$zone" || true
        done
        # last, so nothing above can raise it again
        $asusctl leds set off

        # asusd owns the charge threshold and re-applies its own stored value
        # at boot, so set it through asusctl rather than only via sysfs
        $asusctl battery limit 80
      '';
    in
    {
      imports = [
        ./hardware-configuration.nix
        ./dbus-service-files.nix

        # Batch units are capped, the kernel's first victims, and killed by systemd-oomd under
        # pressure or full swap, after a 03:27 OOM took Firefox and codex and a later freeze.
        {
          systemd.services =
            let
              # The unit names the fundies modules define on this host that run batch work.
              heavy = [
                "fundies-funds-derive"
                "fundies-funds-roll-compare"
                "fundies-openpermid"
                "fundies-pipeline"
                "fundies-ownership"
                "fundies-ownership-walk"
                "fundies-ownership-projection"
                "fundies-ownership-exports"
              ];
              light = [
                # Works a report month at a time, so a few GB: a failure costs one month, not the history.
                "fundies-funds-flow"
                "fundies-corrections-audit"
                "fundies-dart"
                "fundies-edgar-corpus"
                "fundies-edinet"
                "fundies-esef"
                "fundies-fetch"
                "fundies-filing-text"
                "fundies-filing-vocabulary"
                "fundies-funds-fetch"
                "fundies-funds-figi"
                "fundies-funds-walk"
                "fundies-gc"
                "fundies-gc-prune"
                "fundies-gc-purge"
                "fundies-gc-sweep"
                "fundies-gleif"
                "fundies-house"
                "fundies-house-failed"
                "fundies-iex"
                "fundies-index-coverage"
                "fundies-indexes"
                "fundies-issuer-ir"
                "fundies-mops"
                "fundies-openfigi"
                "fundies-ownership-migrate"
                "fundies-pipeline-prune"
                "fundies-recent"
                "fundies-search-catalog"
                "fundies-sweep"
              ];
              batch = high: max: {
                MemoryHigh = high;
                MemoryMax = max;
                # Above user@.service's 100 and nixbld's 250, so these go before the desktop.
                OOMScoreAdjust = 500;
                ManagedOOMMemoryPressure = "kill";
                ManagedOOMSwap = "kill";
              };
            in
            lib.genAttrs heavy (_: {
              serviceConfig = batch "16G" "20G";
            })
            // lib.genAttrs light (_: {
              serviceConfig = batch "8G" "12G";
            });
        }

        # clamd, freshclam, fangfrisch and the SecuriteInfo feeds, shared with
        # bee and hetz. Only what to scan stays below.
        ../../modules/clamav.nix

        # Local GreptimeDB standalone, plus the collector that feeds it.
        ../../modules/greptimedb.nix
        ../../modules/otel-collector.nix

        # loopback-only SearXNG: firefox's default engine, and the search
        # backend `crw search` / the `crw_search` MCP tool proxy to.
        ../../modules/searx-local.nix

        # local search engine on localhost:7700, for tools and agents. The
        # module is shared with bee, where caddy exposes it publicly.
        ../../modules/meilisearch.nix

        # local LLM server on 127.0.0.1:11434, on the 4090 - see below.
        ../../modules/ollama.nix

        # WireGuard mesh to the phone, plus the sshd and firewall holes
        # that only make sense across it.
        ../../modules/netbird.nix

        # Comics/manga server (Komga) on 127.0.0.1, published by the tunnel below.
        ../../modules/komga.nix

        # OpenPanel web analytics (with Postgres, Redis, ClickHouse and
        # Redpanda alongside) on 127.0.0.1, published by the tunnel below.
        ../../modules/openpanel-local.nix

        # Runtime syscall detection (modern eBPF), with desktop toasts for alerts.
        ../../modules/falco.nix

        # prefect's server on 127.0.0.1:4200 - the UI and run history for
        # the flows in homes/programs/starred-digest.
        ../../modules/prefect-local.nix

        # Offsite backups to Backblaze B2, daily at midnight; the timer wakes
        # the machine for the run. See modules/rustic.nix.
        ../../modules/rustic.nix

        # Monthly scrub and daily balance of both disks; the balance hands
        # empty metadata chunks back, which btrfs never does on its own.
        ../../modules/btrfs-maintenance.nix

        # Desktop alert when the root filesystem crosses a free-space
        # threshold, so a full disk is seen before something fails to write.
        ../../modules/storage-space-alert.nix

        # fundies: the backend, frontend and data pipelines from the project's
        # own flake. Meilisearch and the loopback Caddy are wired by that module.
        fundies.nixosModules.default
        {
          options.systemd.tmpfiles.rules = lib.mkOption {
            # The pinned Fundies rule omits the user tag in its default ACL.
            apply =
              let
                user = config.services.fundies.correctionsReview.user;
                rule = "a+ /var/lib/fundies-corrections-audit/reports - - - - u:${user}:r-x,d:";
              in
              map (line: if line == "${rule}${user}:r-x" then "${rule}u:${user}:r-x" else line);
          };
        }

        # The 14 paused EDGAR/ESEF jobs keep running as yt instead, so yt is in the
        # fundies group and the data tree is group-writable and setgid for both.
        ../../modules/fundies-shared.nix
        ../../modules/fundies-r2.nix

        # fundies.io: the fundies frontend through a Cloudflare tunnel. It
        # fronts the flake's Caddy proxy, not the bun process directly.
        ../../modules/fundies-tunnel.nix

        # Logitech HID++ control for the MX Master 3S. The module is the point
        # of the flake input: it installs the package, the udev rules that
        # grant the desktop user uaccess on the mouse's /dev/hidraw, uinput and
        # event node (so no `input` group is involved), and the agent unit.
        openlogi.nixosModules.default
        # nixpkgs now ships a bare programs.openlogi (no launchAtLogin, no agent
        # unit) that clashes with upstream's.
        { disabledModules = [ "programs/openlogi.nix" ]; }

        # The Rust Nix client, under the classic names `nix`, `nix-build`,
        # `nix-instantiate`, `nix-shell` and `nix-eval-jobs`. It answers what it
        # implements and execs the real nix for the rest, one line on stderr, so
        # the fallback is what makes it safe ahead of nix in the path - and what
        # makes it useless for a `nixosConfigurations` attribute path, which
        # needs import-from-derivation (homes/programs/reasonix.nix:97). The
        # Tooling section of ai-context.nix is where the agents are told that.
        iets.nixosModules.default

        # modules/kanata.nix is deliberately NOT imported: its chord processing
        # reorders ordinary typing. The header of that file has the detail.

        # --- nixos-hardware -------------------------------------------------
        # there's no g834 profile upstream, so this is the g533zw profile
        # rebuilt for ada lovelace instead of ampere.
        nixos-hardware.nixosModules.common-cpu-intel
        nixos-hardware.nixosModules.common-pc-laptop
        nixos-hardware.nixosModules.common-pc-ssd
        # prime.nix -> nvidia offload + the `nvidia-offload` wrapper
        nixos-hardware.nixosModules.common-gpu-nvidia
        # not exported under a nixosModules name, so import by path
        "${nixos-hardware}/common/gpu/nvidia/ada-lovelace"
        # gives hardware.asus.battery.chargeUpto
        nixos-hardware.nixosModules.asus-battery
      ];

      # Local GreptimeDB; the OTel collector in modules/otel-collector.nix
      # ships journald and host metrics into it. nixpkgs builds it with the
      # dashboard feature, so the UI is at http://127.0.0.1:4000/dashboard/ on
      # the DB's own port - no second package and no proxy in front.
      services.greptimedb.enable = true;

      # agenix decrypts the system secrets (rustic/b2/meilisearch, declared in
      # modules/*.nix) during activation, as root; the home-manager half
      # (deepseek, github) decrypts as yt. Both read the same native age
      # identity - the `yt_at_strix` recipient in secrets/agenix-rules.nix is a
      # post-quantum age1pq key, which only a matching age identity can open.
      age.identityPaths = [ "/home/yt/.ssh/id_ed25519_pq" ];

      # The fundies services run as their own system user, out of /var/lib.
      # Every key arrives as a systemd credential, so the agenix files stay
      # root-only.
      age.secrets = {
        edinet-api-key.file = ../../secrets/edinet.api.key.age;
        dart-api-key.file = ../../secrets/dart.api.key.age;
        openpermid-api-key.file = ../../secrets/openpermid.api.key.age;
        openfigi-api-key.file = ../../secrets/openfigi.api.key.age;
      };

      services.postgresql = {
        package = pkgs.postgresql_19;
        dataDir = "/mnt/backup/postgresql/19";
        # Sized for 32 cores, 62 GB shared with the pipeline, meilisearch and the page cache,
        # SSD storage, and a 260 GB data set whose hot part is the rolling index. 16 GB of
        # shared buffers was too much beside the server and DuckDB: the machine ran out of memory. The defaults
        # gave a 69% cache hit ratio, 149 GB of temp spill, and 88% of checkpoints forced by WAL.
        settings = {
          shared_preload_libraries = "pg_stat_statements";
          track_io_timing = true;

          shared_buffers = "8GB";
          effective_cache_size = "36GB";
          work_mem = "32MB";
          maintenance_work_mem = "2GB";
          autovacuum_work_mem = "1GB";

          random_page_cost = 1.1;
          effective_io_concurrency = 200;

          max_wal_size = "16GB";
          min_wal_size = "4GB";
          checkpoint_timeout = "15min";
          checkpoint_completion_target = 0.9;
          wal_compression = "zstd";
          wal_buffers = "64MB";

          max_worker_processes = 32;
          max_parallel_workers = 16;
          max_parallel_workers_per_gather = 4;
          max_parallel_maintenance_workers = 4;

          # artifacts rewrites about 130 rows per commit and has never been vacuumed.
          autovacuum_max_workers = 6;
          autovacuum_vacuum_cost_limit = 2000;
          autovacuum_vacuum_scale_factor = 0.05;
        };
      };
      # Strix does not import modules/caddy.nix, so its cap never applied: caddy sat at 15 GB with
      # swap full. The cap makes the Go runtime return memory (see that module).
      systemd.services.caddy.serviceConfig = {
        MemoryHigh = "3G";
        MemoryMax = "4G";
      };
      systemd.services.postgresql-setup.postStart = lib.mkAfter ''
        ${config.services.postgresql.package}/bin/psql -X --dbname=fundies \
          --set=ON_ERROR_STOP=1 --command='CREATE EXTENSION IF NOT EXISTS pg_stat_statements'
      '';
      systemd.services.postgresql.unitConfig = {
        AssertPathIsMountPoint = "/mnt/backup";
        AssertPathExists = "${config.services.postgresql.dataDir}/PG_VERSION";
      };

      # Meilisearch keeps its index on the second drive too: the first carries the pipeline's
      # file writes. A fixed user, because a dynamic one cannot own a directory outside its
      # state directory.
      users.users.meilisearch = {
        isSystemUser = true;
        group = "meilisearch";
      };
      users.groups.meilisearch = { };
      services.meilisearch.settings = {
        db_path = "/mnt/backup/meilisearch/data";
        dump_dir = "/mnt/backup/meilisearch/dumps";
        snapshot_dir = "/mnt/backup/meilisearch/snapshots";
        # Indexing takes two thirds of the RAM unless told otherwise: 15 GB at its peak here,
        # beside a 16 GB shared_buffers and the pipeline.
        max_indexing_memory = "4 GiB";
      };
      systemd.tmpfiles.rules = [
        "d /mnt/backup/meilisearch 0750 meilisearch meilisearch -"
        "d /mnt/backup/meilisearch/data 0750 meilisearch meilisearch -"
        "d /mnt/backup/meilisearch/dumps 0750 meilisearch meilisearch -"
        "d /mnt/backup/meilisearch/snapshots 0750 meilisearch meilisearch -"
      ];
      systemd.services.meilisearch = {
        unitConfig = {
          RequiresMountsFor = "/mnt/backup";
          AssertPathIsMountPoint = "/mnt/backup";
          AssertPathExists = "/mnt/backup/meilisearch/data/VERSION";
        };
        serviceConfig = {
          DynamicUser = lib.mkForce false;
          User = "meilisearch";
          Group = "meilisearch";
          MemoryHigh = "8G";
        };
      };

      systemd.services.fundies-gc-sweep.after = [ "rustic-fundies-backup.service" ];
      # Bound the pipeline's process-wide decode and partition permits as well as its company
      # workers (rolling.concurrency below); the default is half the cores (16).
      systemd.services.fundies-pipeline.environment.FUNDIES_JOBS = "4";

      services.fundies = {
        enable = true;
        dataDir = "/var/lib/fundies";
        storeDir = "/var/lib/fundies/store";

        correctionsReview = {
          enable = true;
          user = "yt";
          checkout = "/home/yt/dev/fundies";
          onCalendar = "Mon *-*-* 09:00:00";
        };

        # The archive's blobs live only in the bucket: the store asks it by key, and the
        # long-running readers keep what they read on local disk. There is no mount.
        blobs = {
          enable = true;
          bucket = "fundies-store";
          endpoint = "https://46d381004464b9e0c88b3bb5a0f0f100.r2.cloudflarestorage.com";
          environmentFile = config.age.secrets.r2-credentials.path;
        };

        # Batch units (the rolling pipeline, derivations, extractors) read the disk at up to 700 MB/s
        # for minutes, and the site, which shares it, stalls behind them. The scheduler is `none`,
        # so only a bandwidth cap helps; this leaves most of the disk to serving.
        batch = {
          device = "/dev/mapper/cryptroot";
          readBandwidthMax = "300M";
          cpuWeight = 50;
        };

        # Both readers are enabled together and pointed at one immutable
        # manifest, so the API and the frontend cannot disagree about which
        # release they serve. The pool is append-only, so that path never
        # changes under them; a new publication means a new path here. The
        # handoff - what was published, the proofs and the recorded coverage -
        # is docs/plans/2026-10-23-serving-publication.md in the fundies tree,
        # with the proof files under /var/lib/fundies/publication-work/2026-10-23.
        releaseManifest = "/var/lib/fundies/releases/20f7b2d6437c412fe309dfe7065f14c31baabba07eb2004fe48438ff5842fc1a.json";
        backend.enable = true;
        backend.filingTextStore = "/var/lib/fundies/filings/filing_text";
        # Insider transactions, 5% holders and 13F holdings: read from the archive into this
        # store by `fundies-ownership` (hourly), with the SEC ownership-tier walk daily. The
        # securities join places 13F positions with companies; both are read, never written, by
        # the server.
        backend.ownershipStore = "/var/lib/fundies/ownership/ownership";
        backend.cusipIssuerDir = "/var/lib/fundies/securities/current";
        pipelines.ownership.holderProjection.enable = true;
        # Archive and remove 13F quarters once the export's files are verified; the server reads
        # the files for the holder history and manager pages.
        pipelines.ownership.managersIndex.trim = true;
        # A sweep reads nothing unless the release ledger holds something, so hourly costs almost
        # nothing and keeps the pool closer to the truth; the trash purge stays nightly.
        pipelines.gc.onCalendar = "*:10";
        # The full sweep competes with Rustic's nightly prune for memory and disk.
        pipelines.gc.sweepOnCalendar = "Sat *-*-* 10:15:00";
        # Fund holdings (N-PORT) serving tables, built by the funds derive and its daily refresh.
        backend.fundServingDir = "/var/lib/fundies/funds/serving";
        frontend.enable = true;
        # One bun process is one thread, and at the crawler's ~50 requests a second it was one
        # core busy: every search waited behind page renders.
        frontend.instances = 4;

        # The live rolling worker: it follows completed ingestions and keeps the
        # catalog and the search index current, which is what the batch release
        # and full index rebuild used to do in one pass. `releaseManifest` above is
        # its baseline - the module passes it as `--base-manifest` - so it starts
        # from the release that is being served instead of an empty catalog. Gated
        # by this flag alone, so it runs even with `pipelines.enable` false.
        rolling.enable = true;
        # One worker per logical core is the module default, which is 32 here. Each worker
        # decodes whole companies and holds their filings in memory; 32 workers and 16 decode
        # permits peaked at 12.7G beside Postgres, the server and the nightly rustic backup,
        # and the resulting global OOM killed fundies-openpermid and a funds-flow duckdb. Eight
        # keeps most of the throughput with a fifth of the memory.
        rolling.concurrency = 8;
        # The schemas the DART decoder resolves imports against; FSS publishes them
        # only as a portal download, so they come from the archive.
        rolling.dartTaxonomy = [
          "/var/lib/fundies/archiver/dart-taxonomy/official/2023-09-25/dart_2022-12-01.xsd"
          "/var/lib/fundies/archiver/dart-taxonomy/official/2023-09-25/dart-gcd_2022-12-01.xsd"
          "/var/lib/fundies/archiver/dart-taxonomy/official/2023-09-25/dart_all_2022-12-01.xsd"
          "/var/lib/fundies/archiver/dart-taxonomy/official/2023-09-25/gcd/rol_dart-gcd_2022-12-01.xsd"
          "/var/lib/fundies/archiver/dart-taxonomy/official/2023-09-25/labels/rol_dart-label_2022-12-01.xsd"
          "/var/lib/fundies/archiver/dart-taxonomy/official/2024-09-26/generated/dart_2024-06-30.xsd"
          "/var/lib/fundies/archiver/dart-taxonomy/official/2024-09-26/generated/dart-gcd_2024-06-30.xsd"
          "/var/lib/fundies/archiver/dart-taxonomy/official/2024-09-26/generated/full_ifrs-cor_2021-03-24.xsd"
          "/var/lib/fundies/archiver/dart-taxonomy/official/2026-06-30/generated/dart_2026-01-31.xsd"
          "/var/lib/fundies/archiver/dart-taxonomy/official/2026-06-30/generated/dart-gcd_2026-01-31.xsd"
          "/var/lib/fundies/archiver/dart-taxonomy/official/2026-06-30/generated/full_ifrs-cor_2024-03-27.xsd"
          "/var/lib/fundies/archiver/dart-taxonomy/xbrl/negated-2009-12-16.xsd"
          "/var/lib/fundies/archiver/dart-taxonomy/xbrl/net-2009-12-16.xsd"
          "/var/lib/fundies/archiver/dart-taxonomy/xbrl/nonNumeric-2009-12-16.xsd"
          "/var/lib/fundies/archiver/dart-taxonomy/xbrl/numeric-2009-12-16.xsd"
          "/var/lib/fundies/archiver/dart-taxonomy/xbrl/ref-2006-02-27.xsd"
          "/var/lib/fundies/archiver/dart-taxonomy/xbrl/xbrldt-2005.xsd"
          "/var/lib/fundies/archiver/dart-taxonomy/xbrl/xbrl-instance-2003-12-31.xsd"
          "/var/lib/fundies/archiver/dart-taxonomy/xbrl/xbrl-linkbase-2003-12-31.xsd"
          "/var/lib/fundies/archiver/dart-taxonomy/xbrl/xl-2003-12-31.xsd"
          "/var/lib/fundies/archiver/dart-taxonomy/xbrl/xlink-2003-12-31.xsd"
          # The 2013-2019 and 2024-2026 trees the older filings import, fetched with
          # scripts/archiver/fetch-dart-taxonomy-tree.nu; a directory stands for its schemas.
          "/var/lib/fundies/archiver/dart-taxonomy/fss"
        ];

        meilisearch = {
          index = "fundies_full_v2";
          keyFile = config.age.secrets.meilisearch-master-key.path;
        };
        secrets = {
          EDINET_API_KEY = config.age.secrets.edinet-api-key.path;
          DART_API_KEY = config.age.secrets.dart-api-key.path;
          OPENPERMID_API_KEY = config.age.secrets.openpermid-api-key.path;
          OPENFIGI_API_KEY = config.age.secrets.openfigi-api-key.path;
        };
        # Acquisition is on: the walkers and fetchers below start on their timers.
        # The rolling worker above still supplies the catalog and the index, so the
        # batch release and the full index rebuild stay off - the module asserts
        # that pair together with `enable`.
        pipelines = {
          enable = true;
          edinet.enable = true;
          dart.enable = true;
          esef.enable = true;
          funds = {
            enable = true;
            entities = "/var/lib/fundies/company/entities.parquet";
            # cusipsFile = "/path/to/13f-cusips.txt"; # when the 13F agent provides it
          };
          # House periodic transaction reports, daily from the Clerk. Fetching and reading text
          # PDFs is cheap; the scan reader is slow, so it takes a few filings a run and the
          # backlog is read once by hand.
          house = {
            enable = true;
            # Members and companies, from the legislators dataset and the SEC's ticker lists.
            link.enable = true;
            scanText = {
              ppocr = true;
              # Tesseract as a second reader of the PP-OCR rows: a match makes a row `agreed`.
              ocr = true;
              verifyLimit = 100;
              endpoint = "http://127.0.0.1:11434";
              # The instruct build: the default tag thinks even with `think: false` and on hard rows runs
              # out its context with no answer. Benchmarked 2026-11-25 against it on 100 rows: ~6x
              # faster, no failed reads (it had 10), no less accurate.
              model = "qwen3-vl:8b-instruct";
              limit = 20;
              # The model re-reads handwritten and disputed rows OCR garbled, a few seconds a row.
              handLimit = 1000;
              # A third reader of another kind checks the handwritten rows: a match is
              # `handwritten_confirmed`. Benchmarked 2026-12-01 on 50 rows: 1 of 17 confirmed was
              # wrong, against 6 of 34 the model alone accepted; olmOCR-2 confirmed 20 with 3 wrong,
              # at 100x the time. Under a second a row.
              confirmModel = "AuditAid/PaddleOCR-VL-1.6-0.9B";
              confirmLimit = 1000;
            };
          };
          release.enable = false;
          searchIndex.enable = false;
        };
      };

      # boot
      boot = {
        loader.systemd-boot.enable = true;
        loader.efi.canTouchEfiVariables = true;

        # Long enough to reach the `battery-saver` specialisation, which only
        # exists as a boot entry. 10 cost 10s on every boot; holding space
        # during boot keeps the menu open regardless.
        loader.timeout = 3;

        # Cap how many generations get an entry written to /boot. Note this
        # limits the *menu*, not the store: `nix-collect-garbage` still decides
        # which generations survive, and /boot is only ever rewritten during a
        # `nixos-rebuild boot|switch`. Each generation also gets a second entry
        # for the battery-saver specialisation, so the menu holds roughly twice
        # this number of lines.
        loader.systemd-boot.configurationLimit = 10;

        kernelPackages = pkgs.linuxPackages_latest;

        tmp.cleanOnBoot = true;

        # The dgpu's display engine times out being torn down under s2idle
        # ("Failed to tear down display engine channel"), which is what breaks
        # resume. Firmware offers real S3, and nvidia's suspend path is far
        # better tested against it.
        # pcie_aspm=off: ~35/h correctable Data Link Layer timeouts on the nvme
        # root port (00:1b.0) before an unclean crash; see if the rate drops.
        kernelParams = [
          "mem_sleep_default=deep"
          "pcie_aspm=off"
        ];

        # Every agent session starts its own fff-mcp, and each one recursively
        # watches its whole checkout - roughly 38k directories for nixpkgs. A
        # few concurrent sessions ate the entire 512k the desktop module
        # defaults to, and inotify reports that as ENOSPC ("No space left on
        # device") in whatever tool asks for the next watch.
        kernel.sysctl."fs.inotify.max_user_watches" = 1048576;

        # Swapping to zram costs a decompress, not an NVMe round trip, so it is
        # worth doing far earlier than the default 60 assumes.
        kernel.sysctl."vm.swappiness" = 150;

        # Readahead exists to amortise seeks. zram has none, so faulting in the
        # default 8 pages just decompresses 7 nobody asked for.
        kernel.sysctl."vm.page-cluster" = 0;
      };

      # The DDR5 SPD hub sits on the i801 SMBus, where the firmware's SPD Write
      # Disable bit blocks writes, and i801 restores that bit on every sleep
      # cycle. The page-register write spd5118 makes on resume is therefore
      # NAKed - the `failed to resume async: error -6` after every wake.
      # Unbinding across the sleep window skips that write and keeps the
      # temperature sensor for the awake hours, which is when anything reads it.
      #
      # sleep.target rather than powerManagement.powerUpCommands, which nixpkgs
      # deprecated in 26.11 in favour of exactly this.
      systemd.services.spd5118-power-cycle = {
        description = "Unbind the DDR5 SPD hub across sleep";
        before = [ "sleep.target" ];
        wantedBy = [ "sleep.target" ];
        unitConfig.StopWhenUnneeded = true;
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          # `-`: an already-unloaded module is not a reason to fail a unit that
          # the sleep is ordered behind
          ExecStart = "-${pkgs.kmod}/bin/modprobe -r spd5118";
          ExecStop = "${pkgs.kmod}/bin/modprobe spd5118";
        };
      };

      # The Thunderbolt controller's xHCI fails its own resume on every wake -
      # `xHC error in resume, USBSTS 0x401, Reinit` - and resets its two root
      # hubs getting back up. Nothing is attached to them (buses 3 and 4 are
      # empty), and no newer controller firmware is on offer, so all that is
      # left is the message: 31 of them across the 31 wakes to 2026-10-13.
      # Unbinding across the sleep window skips the resume callback that
      # complains, and the rebind is an ordinary probe. A docked device would
      # come back re-enumerated - which is what the kernel's reinit does anyway.
      systemd.services.xhci-sleep-cycle = {
        description = "Unbind the Thunderbolt xHCI across sleep";
        before = [ "sleep.target" ];
        wantedBy = [ "sleep.target" ];
        unitConfig.StopWhenUnneeded = true;
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          # `-`: as above, a device already in the state we want is not a reason
          # to fail a unit that the sleep is ordered behind
          ExecStart = "-${pkgs.bash}/bin/bash -c 'echo 0000:38:00.0 > /sys/bus/pci/drivers/xhci_hcd/unbind'";
          ExecStop = "-${pkgs.bash}/bin/bash -c 'echo 0000:38:00.0 > /sys/bus/pci/drivers/xhci_hcd/bind'";
        };
      };

      # Applied at boot...
      systemd.services.nvme-aer-mask = {
        description = "Mask the false-alarm AER correctables on nvme0";
        wantedBy = [ "multi-user.target" ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = aerMask;
        };
      };

      # ...and again on the way back up, rather than trusting the mask to
      # survive a sleep: it lives in extended config space, which is well
      # outside the standard config the sleep path restores. No-op writes are
      # free, so this rewrites it on both edges of the sleep window - the same
      # shape as spd5118 above, which is the one on this machine we have watched
      # run at every wake.
      systemd.services.nvme-aer-mask-resume = {
        description = "Re-mask the nvme0 AER correctables after resume";
        before = [ "sleep.target" ];
        wantedBy = [ "sleep.target" ];
        unitConfig.StopWhenUnneeded = true;
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = "-${aerMask}";
          ExecStop = "-${aerMask}";
        };
      };

      # A compressed swap device held in RAM. Buys roughly 3x its own footprint
      # back as headroom for the cold, highly compressible pages a wide rustc
      # fan-out leaves behind, and absorbs the spike far faster than the 8 GB
      # disk partition can. 25% rather than the 50% default: this only has to
      # cover a spike, and every page it stores is RAM the build cannot use.
      zramSwap = {
        enable = true;
        memoryPercent = 25;
      };

      # networking / locale
      networking = {
        hostName = "strix";
        networkmanager.enable = true;

        # Public wifi would otherwise log every probe; the default is on.
        firewall.logRefusedConnections = false;
      };

      # Pinned so the first connection is not trust-on-first-use. Keys from
      # srvos's shared/common/well-known-hosts.nix.
      programs.ssh.knownHosts = {
        "github.com".publicKey =
          "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl";
        "gitlab.com".publicKey =
          "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAfuCHKVTjquxvt6CM6tdG4SLp1Btn/nOeHHE5UOzRdf";
        "git.sr.ht".publicKey =
          "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMZvRd4EtM7R+IHVMWmDkVU3VLQTSwQDSAvW0t2Tkj60";
      };

      # nixos-upgrade's rebuild runs as root, which has no key: a bump that moves
      # the private fundies input to an uncached rev died with "Permission
      # denied (publickey)". Same key as age.identityPaths above.
      programs.ssh.extraConfig = ''
        Host github.com
          IdentityFile /home/yt/.ssh/id_ed25519
          IdentitiesOnly yes
      '';

      # Held boot for ~5s waiting on a link. Nothing here needs the network up
      # before login, and a laptop is often offline anyway.
      systemd.services.NetworkManager-wait-online.enable = false;

      time.timeZone = "America/Toronto";
      i18n.defaultLocale = "en_CA.UTF-8";

      # nvidia: prime offload - the intel igpu drives the display; the 4090 stays
      # powered down until something asks for it via `nvidia-offload <cmd>`.
      hardware.nvidia = {
        modesetting.enable = true;
        nvidiaSettings = true;
        powerManagement = {
          enable = true;
          # lets the driver fully power down the dgpu when idle
          finegrained = true;
        };
        prime = {
          # from lspci: 00:02.0 intel, 01:00.0 nvidia
          intelBusId = "PCI:0:2:0";
          nvidiaBusId = "PCI:1:0:0";
        };
      };
      # adds a "battery-saver" boot entry that disables the dgpu outright
      hardware.nvidia.primeBatterySaverSpecialisation = true;

      # ollama: the cuda build is what puts it on the 4090, and
      # `services.ollama.package` is the only thing that selects a backend since
      # `acceleration` was removed upstream. It does NOT need the `nvidia-offload`
      # wrapper - that only redirects GLX/Vulkan; creating a cuda context alone
      # pulls the dgpu back out of its finegrained runtime suspend, so the gpu
      # stays awake while a model is resident. Under the battery-saver
      # specialisation the dgpu is gone and ollama falls back to CPU.
      services.ollama = {
        package = pkgs.ollama-cuda;
        # Keeps a loaded model resident for a day instead of ollama's 5 minute
        # default - the point is the embedding model staying warm, so the first
        # search after a pause does not pay the model load. The cost is the
        # same trade as above: a resident model is what holds the dgpu out of
        # its runtime suspend, so on battery this keeps it powered.
        environmentVariables.OLLAMA_KEEP_ALIVE = "24h";
        # ~7GB of the 16GB of VRAM; add more with `ollama pull`, or here to
        # have them fetched on rebuild.
        loadModels = [
          "mistral-nemo"
          "qwen3-embedding:4b"
          # Reads the text of scanned House filings (`fundies-house`); ~6GB, loaded on demand.
          "qwen3-vl:8b-instruct"
          # Confirms its handwritten rows; ~1GB.
          "AuditAid/PaddleOCR-VL-1.6-0.9B"
        ];
      };

      # The pipeline's vision model shares the box with the serving stack; the batch share
      # keeps a scan from starving the site.
      systemd.services.ollama.serviceConfig.CPUWeight = 50;

      # Disabled: ollaya 0.18.0 needs the old llama.cpp (.so.0), nixpkgs has
      # 1.0.0 (.so.1), so the model loader fails. Re-enable once they match.
      services.ollaya = {
        enable = false;
        package = pkgs.ollaya.override {
          onnxruntime = pkgs.onnxruntime.override { cudaSupport = true; };
          llama-cpp = pkgs.llama-cpp.override { cudaSupport = true; };
        };
        loadModels = [ "winnow:e4b" ];
        settings.OLLAYA_DEVICE = "auto";
      };

      # asus: rgb off + battery charge limit
      services.asusd.enable = true;

      # stop charging at 80% to keep the cells happy. re-applied on resume by
      # the nixos-hardware module. `charge-upto 100` overrides until reboot,
      # or `asusctl battery oneshot` for a single full charge before travel.
      hardware.asus.battery.chargeUpto = 80;

      # Applied after asusd is up, and again after resume by the unit below.
      systemd.services.asus-tuning = {
        description = "Aura RGB off + battery charge limit";
        wantedBy = [ "multi-user.target" ];
        after = [ "asusd.service" ];
        requires = [ "asusd.service" ];
        startLimitBurst = 5;
        startLimitIntervalSec = 60;
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          # asusd needs a moment to claim the dbus name after boot
          Restart = "on-failure";
          RestartSec = 3;
          ExecStart = asusTuning;
        };
      };

      # `post-resume.target` is not a unit this machine has, so the resume half of
      # the above never ran: the aura came back lit on wake and nothing turned it
      # off again. Re-applied through the sleep window instead - the same shape
      # as spd5118 and nvme-aer-mask-resume, and the shape the journal shows
      # actually running at every wake.
      systemd.services.asus-tuning-resume = {
        description = "Re-apply the aura settings after resume";
        before = [ "sleep.target" ];
        wantedBy = [ "sleep.target" ];
        unitConfig.StopWhenUnneeded = true;
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          # `-`: the keyboard colour must never hold up a sleep
          ExecStart = "-${asusTuning}";
          ExecStop = "-${asusTuning}";
        };
      };

      # desktop (gnome, as installed)
      services.xserver = {
        enable = true;
        xkb = {
          layout = "us";
          variant = "";
        };
      };
      services.displayManager.gdm.enable = true;
      services.desktopManager.gnome.enable = true;

      # gnome turns this on (mkDefault true, type "ibus"), which drops an
      # ibus-daemon XDG autostart entry marked NotShowIn=GNOME;KDE - gnome-shell
      # and kwin each start ibus themselves. niri is neither, so the entry fires,
      # ibus finds a wayland session nobody wired it into, and notifies about it
      # on every login. Nothing here uses an input engine beyond xkb:us, so drop
      # ibus rather than teach niri to host it.
      i18n.inputMethod.enable = false;

      # niri: a scrollable-tiling wayland compositor, and the session GDM logs
      # into by default. GNOME stays installed as the fallback - pick it from the
      # gear menu at the login screen if something is broken under niri. The
      # nixpkgs module handles the session file, the portals
      # (xdg-desktop-portal-gnome, needed for screen sharing) and gnome-keyring;
      # everything user-facing (config.kdl, bar, launcher, notifications, idle)
      # lives in homes/niri/.
      programs.niri.enable = true;

      # programs.niri already sets this with mkDefault; stated explicitly so the
      # choice is recorded here rather than inherited from the module.
      services.displayManager.defaultSession = "niri";

      # swaylock authenticates through PAM and there is no NixOS module for it.
      # Without this stanza it rejects every password and the only way out of
      # the lock screen is a VT switch.
      security.pam.services.swaylock = { };

      # Remap the MX Master 3S over HID++. launchAtLogin would put the agent on
      # graphical-session.target, which GNOME reaches too, so it is off here and
      # the agent is started by niri.service instead - the same treatment the
      # bar and the idle daemon get in homes/niri/. partOf is what stops it
      # again on logout rather than leaving it to the user manager's linger.
      # Disabled: the package fails to build (zstd-sys cannot find libzstd).
      # Re-enable with the unit below once upstream's fix lands (PR #2494).
      programs.openlogi = {
        enable = false;
        launchAtLogin = false;
      };
      # systemd.user.services.openlogi-agent = {
      #   wantedBy = [ "niri.service" ];
      #   partOf = [ "niri.service" ];
      # };

      # Handy (packages/gui.nix) types by injecting below the compositor, which
      # is the only path that reaches native Wayland windows here - XTest
      # through xwayland-satellite reaches X11 clients only. Its handy_keys
      # backend grabs /dev/input and re-injects through a uinput clone, so it
      # wants the module, the udev rule and the group this brings (granted to
      # the user below). ydotool is the fallback typing tool it shells out to
      # when wtype is unusable, and this is what puts the daemon behind it up.
      hardware.uinput.enable = true;
      programs.ydotool.enable = true;

      # LocalSend: the phone's counterpart to AirDrop. The module opens its one
      # port (53317 TCP+UDP) on every interface, because discovery is UDP
      # multicast and has to reach whatever wifi this laptop is on; every
      # transfer still needs an accept here.
      programs.localsend.enable = true;

      # KDE Connect: the phone's other half, running rather than one-shot -
      # notifications and clipboard both ways, file send, remote input.
      # kdePackages.kdeconnect-kde and not the module's other spelling,
      # gnomeExtensions.gsconnect: that one is a gnome-shell extension, and the
      # default session here is niri.
      #
      # It opens TCP and UDP 1714-1764 on every interface - the same trade
      # LocalSend makes above, for the same reason: discovery is UDP broadcast
      # and has to reach whatever wifi this laptop has joined. An open port is
      # an invitation rather than access, because pairing is trust-on-first-use
      # over a TLS cert and needs an accept at *both* ends.
      #
      # No session wiring either. The package ships its daemon as
      # /etc/xdg/autostart/org.kde.kdeconnect.daemon.desktop, this puts that in
      # the system profile, and /run/current-system/sw/etc/xdg is already in
      # XDG_CONFIG_DIRS - so systemd's xdg-autostart generator starts
      # kdeconnectd at login under niri and GNOME alike. The tray icon niri
      # wants on top of that is spawned in homes/niri/config.kdl.nix.
      programs.kdeconnect.enable = true;

      services.printing.enable = true;

      # Firmware updates from LVFS: the NVMe drives, thunderbolt, and whatever
      # ASUS publishes there. `fwupdmgr get-updates`, then `fwupdmgr update`.
      services.fwupd.enable = true;

      # smartd watches the NVMe SMART attributes and flags a drive that is
      # genuinely degrading, so a warning lands in the journal and, here, on the
      # desktop. mail/x11/wall cannot reach a niri session - no MTA, xmessage is
      # X11-only, wall only writes TTYs - so notifications go over
      # systembus-notify, whose user half bridges the system bus to whatever
      # notification daemon owns the session (mako). autodetect stays on, which
      # covers both NVMe drives at start.
      services.smartd = {
        enable = true;
        notifications = {
          mail.enable = false;
          x11.enable = false;
          wall.enable = false;
          systembus-notify.enable = true;
        };
      };

      # Nightly clamscan over the places untrusted files land. The module's
      # default list would sweep /home and /var/lib as well - ollama's models
      # and podman's layers. A hit is printed, not removed: `journalctl -u
      # clamscan`.
      systemd.timers.clamscan = {
        wantedBy = [ "timers.target" ];
        timerConfig.OnCalendar = "*-*-* 04:00:00";
      };

      systemd.services.clamscan = {
        onFailure = [ "clamscan-failed.service" ];
        after = [ "clamav-freshclam.service" ];
        wants = [ "clamav-freshclam.service" ];
        serviceConfig = {
          Type = "oneshot";
          Slice = "system-clamav.slice";
          # The read cap the Fundies batch units get, above.
          IOReadBandwidthMax = "/dev/mapper/cryptroot 300M";
          ExecStart = lib.concatStringsSep " " [
            "${config.services.clamav.package}/bin/clamscan"
            "--recursive --infected --allmatch --alert-exceeds-max=yes"
            "--max-filesize=100M --max-scansize=400M"
            # Noise that failed the unit: temp extension installs match an
            # unofficial phishing signature, scratch parquet exceeds the size cap.
            "--exclude='[.]xpi' --exclude='^/tmp/fundies-screen-'"
            "/home/yt/Downloads /tmp /var/tmp"
          ];
        };
      };

      # Runs as the desktop user to reach its session bus; shows the last hit.
      systemd.services.clamscan-failed = {
        description = "announce that clamscan failed";
        serviceConfig = {
          Type = "oneshot";
          User = "yt";
          ExecStart = pkgs.writeShellScript "clamscan-failed" ''
            export XDG_RUNTIME_DIR="/run/user/$(id -u)"
            export DBUS_SESSION_BUS_ADDRESS="unix:path=$XDG_RUNTIME_DIR/bus"
            detail=$(journalctl -u clamscan -n 200 --no-pager -o cat | grep ' FOUND' | tail -n 1 | cut -c1-240)
            ${pkgs.libnotify}/bin/notify-send -a clamscan -u critical "clamscan failed" "''${detail:-journalctl -u clamscan}"
          '';
        };
      };

      # A House run that fails (a lock never freed, the store unwritable) says so on the desktop.
      # `OnFailure=` is no use here: with `Restart=on-failure` and no start limit the unit never
      # reaches the failed state, so each run's result is read after it ends instead. A stop by
      # signal (a deploy) is not a failure.
      systemd.services.fundies-house.serviceConfig.ExecStopPost =
        "+${pkgs.writeShellScript "fundies-house-result" ''
          case "$SERVICE_RESULT" in
            exit-code|timeout|core-dump|watchdog|resources)
              ${pkgs.systemd}/bin/systemctl start --no-block fundies-house-failed.service ;;
          esac
        ''}";
      systemd.services.fundies-house-failed = {
        description = "announce that a fundies-house run failed";
        serviceConfig = {
          Type = "oneshot";
          User = "yt";
          ExecStart = pkgs.writeShellScript "fundies-house-failed" ''
            export XDG_RUNTIME_DIR="/run/user/$(id -u)"
            export DBUS_SESSION_BUS_ADDRESS="unix:path=$XDG_RUNTIME_DIR/bus"
            detail=$(journalctl -u fundies-house -n 40 --no-pager -o cat | grep -E 'rror|locked|Failed' | tail -n 1 | cut -c1-240)
            ${pkgs.libnotify}/bin/notify-send -a fundies-house -u critical "fundies-house failed" "''${detail:-journalctl -u fundies-house}"
          '';
        };
      };

      # No resident daemon: its ~1.5 GB of signatures sat idle all day, and the
      # module's scanner asserts on one, so the scan above is our own unit.
      services.clamav.daemon.enable = lib.mkForce false;

      # Rootless containers, so an agent can `docker run postgres` for an
      # integration test instead of guessing. dockerCompat puts `docker` on
      # PATH as podman.
      virtualisation.podman = {
        enable = true;
        dockerCompat = true;
        # containers on a compose network resolve each other by name
        defaultNetwork.settings.dns_enabled = true;
      };

      # Cargo's target/ is build output that changes on every compile. A nested
      # btrfs subvolume is skipped by snapshots, so backup runs leave it out and
      # the data stays on this disk; the mount also keeps target/ out of the
      # root subvolume.
      fileSystems."/home/yt/dev/fundies/target" = {
        device = config.fileSystems."/".device;
        fsType = "btrfs";
        options = [
          "subvol=fundies-target"
          "noatime"
        ];
      };

      # `nh os switch` = nixos-rebuild + nom + a closure diff, in one command.
      # Its clean timer is left off: nix.gc below already owns that.
      programs.nh = {
        enable = true;
        flake = "/home/yt/dotfiles";
      };

      # GNOME brings avahi, and resolved answers mDNS too: two responders on
      # one port, which avahi warns makes discovery unreliable. Avahi is the one
      # cups and GNOME talk to, so it keeps the job and gets the NSS hook.
      services.avahi.nssmdns4 = true;
      services.resolved.settings.Resolve.MulticastDNS = false;

      # LLMNR is on by default and spoofable on any shared network.
      services.resolved.settings.Resolve.LLMNR = "false";

      # Restart rather than stop+start on switch, so DNS does not drop
      # mid-activation (the Saturday autoUpgrade, agents fetching).
      systemd.services.systemd-resolved.stopIfChanged = false;

      # Hours-long timer jobs: a switch must not SIGTERM a running one and then
      # wait for the fresh run. They pick up the new unit on their next timer fire.
      systemd.services.fundies-filing-text.restartIfChanged = false;
      systemd.services.fundies-house.restartIfChanged = false;
      systemd.services.fundies-index-coverage.restartIfChanged = false;
      systemd.services.fundies-issuer-ir.restartIfChanged = false;
      systemd.services.fundies-ownership.restartIfChanged = false;
      systemd.services.fundies-ownership-exports.restartIfChanged = false;
      systemd.services.rustic-backup.restartIfChanged = false;
      systemd.services.rustic-check.restartIfChanged = false;
      systemd.services.rustic-fundies-backup.restartIfChanged = false;

      # Disabled: iextrading.com/api/1.0/hist returns 403, so every run fails.
      # Re-enable once IEX prices have a replacement source.
      systemd.timers.fundies-iex.enable = false;

      services.pulseaudio.enable = false;
      # No screen reader here, and speechd's mbrola voices are ~700MB. GNOME's
      # orca requires speechd, so it goes too.
      services.orca.enable = false;
      services.speechd.enable = false;
      security.rtkit.enable = true;
      services.pipewire = {
        enable = true;
        alsa.enable = true;
        alsa.support32Bit = true;
        pulse.enable = true;
      };

      # users. NOTE: mutableUsers stays true, unlike bee/hetz - the install-time
      # password is kept; switch to hashedPassword + mutableUsers = false once
      # you've run `mkpasswd -m sha-512`.
      users.users.yt = {
        isNormalUser = true;
        description = "yt";
        # `input`, `uinput` and `ydotool` are Handy's, not the session's: it
        # reads /dev/input directly, re-injects through /dev/uinput, and falls
        # back to the socket ydotoold owns.
        extraGroups = [
          "networkmanager"
          "wheel"
          "video"
          "input"
          "uinput"
          "ydotool"
        ];
        shell = pkgs.nushell;
      };

      environment = {
        shells = [ pkgs.nushell ];
        systemPackages = with pkgs; [
          vim
          git
          lsof
          perf
          bpftrace
          gptfdisk # sgdisk
          cryptsetup
          agenix.packages.x86_64-linux.default
          # Run as `sudo -u fundies`: only the data's owner can set the trash's timestamps.
          fundies.packages.x86_64-linux.fundies-gc

          # nushell 0.116 deprecated the positional external-completer input, and
          # both vendored files still declare it - nh's comes from caress, iets's
          # from src/cli/complete/iets.nu. The file itself is what nushell calls,
          # so it has to be rewritten: config.nu loads first, and a completer set
          # there is merely wrapped by these. Each substitution is exact, and the
          # lower priority number wins the collision, so buildEnv keeps this copy
          # and drops the packages' own. Becomes a no-op once either ships the new
          # form, which is what upstream nh and iets have not done yet.
          (runCommand "nushell-completions-place" { meta.priority = 1; } ''
            install -Dm644 ${pkgs.nh}/share/nushell/vendor/autoload/nh.nu \
              $out/share/nushell/vendor/autoload/nh.nu
            substituteInPlace $out/share/nushell/vendor/autoload/nh.nu \
              --replace 'do $previous $spans' 'do $previous $place' \
              --replace '{|spans|' '{|place|' \
              --replace '$spans' '$place.command'

            install -Dm644 ${
              iets.packages.${pkgs.stdenv.hostPlatform.system}.default
            }/share/nushell/vendor/autoload/iets.nu \
              $out/share/nushell/vendor/autoload/iets.nu
            substituteInPlace $out/share/nushell/vendor/autoload/iets.nu \
              --replace 'do $iets_previous $spans' 'do $iets_previous $place' \
              --replace '{|spans|' '{|place|' \
              --replace '$spans' '$place.command'
          '')
        ];

        # /etc/set-environment, so the desktop session and sudo get helix too:
        # neither reads nushell's env.nu, and a tool with an `EDITOR-or-vi`
        # default would open vim. nixpkgs only ships nano here, by mkDefault.
        variables = {
          EDITOR = "hx";
          VISUAL = "hx";
        };
      };

      fonts.packages = import ../../packages/fonts.nix { inherit pkgs; };

      # firefox is configured per-user in homes/programs/firefox.nix.
      # Epiphany (GNOME Web, webkitgtk) is excluded: GNOME registers it as the
      # https handler and claude.ai rejects it as an unsupported browser.
      environment.gnome.excludePackages = [ pkgs.epiphany ];
      programs.dconf.enable = true;

      # lets unpatched dynamically-linked binaries (python wheels, mise-installed
      # tools) find a libc/libstdc++. replaces the global LD_LIBRARY_PATH that
      # used to be set in nushell env.nu, which could shadow the right libs.
      programs.nix-ld.enable = true;

      # nix
      nix = {
        # No `package` here: since iets 0.2.0 its module sets `nix.package` to
        # the classic-mode wrapper, and a second definition of the option is a
        # conflict rather than a precedence. The version underneath is picked
        # by `iets.classic.nix`, next to `iets.classic.enable` below.
        settings = {
          # cores = 0 gave each cuda build all 32 threads - one cicc per .cu at
          # 1-2GB - and two such jobs at once (llama-cpp + onnxruntime) took 33GB.
          cores = 8;
          max-jobs = 2;
          download-buffer-size = 104857600; # 100 Mb
          experimental-features = [
            "nix-command"
            "flakes"
          ];
          trusted-users = [
            "root"
            "yt"
          ];
          substituters = [
            "https://cache.nixos.org"
            "https://nix-community.cachix.org"

            # numtide's cache. Its key names niks3.numtide.com even though the
            # URL is cache.numtide.com - the key name is what the signature
            # carries, so that string is what has to be trusted. The llm-agents
            # flake declares both in its own nixConfig, but that only applies
            # when you build that flake directly, so they are declared here.
            #
            # It carries their packages built against nixpkgs-unstable's current
            # HEAD, not only against their own pin, which is what lets the
            # llm-agents overlay in the nixpkgs block above follow nixpkgs and
            # still substitute: codex, reasonix, openresearch, rtk, icm, nono,
            # opencode2 and claude-code all come down as downloads. A miss would
            # not break anything, it would build that one package here.
            "https://cache.numtide.com"

            # carries cudaPackages and CUDA-variant apps, which Hydra never
            # builds - without it every cuda13 toolkit bump is a local compile.
            # Its key is named without the usual -1 suffix; the name is what
            # the signature carries, so it is trusted as-is. Its ollama build
            # uses the default CUDA arch list, so narrowing `cudaCapabilities`
            # in the nixpkgs block below would take it back off the cache.
            "https://cache.nixos-cuda.org"
          ];
          trusted-public-keys = [
            "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
            "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
            "niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g="
            "cache.nixos-cuda.org:74DUi4Ye579gUqzH4ziL9IyiJBlDpMRn9MBN8oNan9M="
          ];
        };
        extraOptions = ''
          keep-outputs = false
          keep-derivations = true
          builders-use-substitutes = true
          connect-timeout = 5
          log-lines = 25
          min-free = 128000000 # 128 MB
          max-free = 1000000000 # 1 GB
        '';
        gc = {
          automatic = true;
          options = "--delete-older-than 14d";
          # A laptop is rarely up at 03:15, so the default Persistent=true turns
          # every missed run into a catch-up that fires seconds into the next
          # boot. After five days down that was 16.7 GB and 15041 paths, which
          # held the screen black for 37s past the password prompt.
          persistent = false;
        };

        # A timer rather than auto-optimise-store, which hardlinks inline and
        # slows every build. Not persistent, for the reason given for gc above.
        optimise = {
          automatic = true;
          persistent = false;
        };

        channel.enable = false;
      };

      # The classic names in the system path, ahead of nix's own - the module
      # writes the nix this host runs into share/iets/real-nix-bin, so the
      # fallback finds it even where the farm shadowed it out of PATH. With
      # `enable`, `nix.package` *is* that wrapper, so `classic.nix` is where
      # the real binary is named now - the nixVersions.latest the bare
      # `nix.package` used to carry. (iets 0.1.0 only hiPrio'd a wrapper into
      # systemPackages and read `nix.package`; 0.2.0 took the option over.)
      iets.classic.enable = true;
      iets.classic.nix = pkgs.nixVersions.latest;

      # Belt to the above's braces, for the runs that do land while I am typing.
      # Only the CPU half bites on this machine: ionice needs a scheduler that
      # honours ioprio and both NVMEs run `none`.
      systemd.services.nix-gc.serviceConfig = {
        CPUSchedulingPolicy = "idle";
        IOSchedulingClass = "idle";
      };

      # RTC alarm, so the 03:15 GC runs with the lid shut rather than at whatever
      # resume - and it is the only every-night wake, since the upgrade's 00:30
      # alarm below fires on Sundays only. It no longer buys the build anything:
      # that one now lands at 00:30, ahead of this. A machine off at 03:15 still
      # skips it; no alarm can help there.
      systemd.timers.nix-gc.timerConfig.WakeSystem = true;

      # Weekly bump, build and activation - nothing to wait for during the day,
      # and Sunday because a bad bump then has the week to be noticed rather than
      # landing on a working morning. `switch`: it takes effect in the running
      # system rather than at the next boot, restarting whatever changed under
      # whatever is awake at 04:30, and `nixos-rebuild switch --rollback` undoes
      # it.
      system.autoUpgrade = {
        enable = true;
        flake = "/home/yt/dotfiles#strix";
        operation = "switch";
        dates = "Sat 00:30";

        # Off, as nix-gc's is above: a missed Sunday must not become a catch-up
        # activation at the next boot. Skipping one costs nothing here, since the
        # next run resolves the newest inputs anyway - it just means a week on
        # inputs that are a week old.
        persistent = false;

        # --upgrade drives nix-channel and nothing else, which it warns about for
        # a flake: the bump is the preStart below.
        upgrade = false;
      };

      # The job writes flake.lock in my working tree, so it runs as me, and only
      # the flip is elevated.
      #
      # Passwordless, rather than a password at the end of every switch. The
      # prompt gated nothing: the nixos-rebuild grant this replaces already let
      # this account activate any config (the weekly job below does exactly that
      # with `sudo -n`). The one command that actually needed it was
      # `nh os switch`, and no narrower rule can cover it: nh elevates by
      # re-execing itself as `sudo env … nh __privileged`, which sudo matches as
      # `env`, and allowing `env` with SETENV is equivalent to allowing ALL.
      security.sudo.wheelNeedsPassword = false;

      systemd.services.nixos-upgrade = {
        # sudo is a setuid wrapper, and the module's PATH has neither it nor
        # /run/wrappers on it.
        path = [ "/run/wrappers" ];

        # mkForce: the module's own script is this one command, minus the sudo.
        # `-n` so a rule that stops matching fails loudly instead of prompting
        # into a tty that is not there.
        script = lib.mkForce ''
          sudo -n ${config.system.build.nixos-rebuild}/bin/nixos-rebuild \
            ${config.system.autoUpgrade.operation} \
            ${toString config.system.autoUpgrade.flags}
        '';

        # A bump that never built must not be left in the tree - that lock is what
        # my own `n switch` reads, and one broken run would leave me unable to
        # build at all. The snapshot goes down before the bump, and one still here
        # at the start of a run means an earlier run was cut short before it could
        # put its bump back, so that gets undone first.
        preStart = ''
          if [ -f /var/lib/nixos-upgrade/flake.lock.prev ]; then
            cp -p /var/lib/nixos-upgrade/flake.lock.prev /home/yt/dotfiles/flake.lock
          fi
          cp -p /home/yt/dotfiles/flake.lock /var/lib/nixos-upgrade/flake.lock.prev
          nix flake update --flake /home/yt/dotfiles
        '';

        # Built and flipped, so the bump stands and the snapshot is spent.
        postStart = "rm -f /var/lib/nixos-upgrade/flake.lock.prev";

        # Stop-post commands run whether the run succeeded or not, and
        # $SERVICE_RESULT is what tells the two apart - hence the early exit rather
        # than an unconditional restore. The failed attempt is kept for the diff.
        postStop = ''
          if [ "$SERVICE_RESULT" = success ]; then
            exit 0
          fi
          cp -p /home/yt/dotfiles/flake.lock /var/lib/nixos-upgrade/flake.lock.failed
          cp -p /var/lib/nixos-upgrade/flake.lock.prev /home/yt/dotfiles/flake.lock
          rm -f /var/lib/nixos-upgrade/flake.lock.prev
          echo "run failed ($SERVICE_RESULT): flake.lock reverted, attempt kept in /var/lib/nixos-upgrade/flake.lock.failed"
        '';

        # The wake is unconditional, the work is not: on battery the bump, the
        # build and the activation are all skipped, so a Sunday in a bag costs the
        # wake and not a cuda build. Conditions are [Unit] keys, and they run
        # before the preStart, so the lock is left alone too.
        #
        # StartLimit is what bounds the retry below: something that is not the
        # network - a config that stops evaluating - must not be retried all
        # night with a cuda build on every attempt.
        unitConfig = {
          ConditionACPower = true;
          StartLimitIntervalSec = 3600;
          StartLimitBurst = 10;
        };

        # The bump is mine, so that half has to look in my home; the elevated
        # half gets root's environment from sudo either way.
        environment.HOME = lib.mkForce "/home/yt";

        serviceConfig = {
          # 04:30 lands about a second after resume, and nix said so itself on the
          # one night this ran: "you don't have Internet access", half a second
          # before the error. Nothing here waits for a link - network-online.target
          # has no provider, and would not re-run on resume anyway - so the retry
          # is the barrier. The whole unit retries rather than the bump alone, so a
          # drop after the bump is covered too; a run that gets far enough to build
          # resumes from what it already realised.
          Restart = "on-failure";
          RestartSec = "30s";

          # Where the lock snapshots below live. The scripts name this path
          # literally rather than through $STATE_DIRECTORY, so nothing depends on
          # what environment stop-post commands are handed.
          StateDirectory = "nixos-upgrade";

          User = "yt";

          # The build yields to whatever is awake at 04:30; the activation that
          # follows runs in nixos-rebuild's own transient unit and does not.
          CPUSchedulingPolicy = "idle";
          IOSchedulingClass = "idle";
        };
      };

      # RTC alarm, so Sunday 00:30 happens with the lid shut instead of at the
      # next resume - and the GC at 03:15 now follows the build rather than the
      # two landing back to back. Nothing arms a sleep afterwards: the machine
      # stays up until something else suspends it.
      systemd.timers.nixos-upgrade.timerConfig.WakeSystem = true;

      # Root runs the build above and the checkout is mine, so libgit2 refused to
      # open the work tree at all ("not owned by current user", its
      # post-CVE-2022-24765 check) and the run died right there. Root
      # cannot own the repo, so allowlist the path - the system gitconfig is what
      # libgit2 reads safe.directory from.
      environment.etc."gitconfig".text = ''
        [safe]
          directory = /home/yt/dotfiles
      '';

      # Without a ceiling the OOM killer takes the desktop instead: user@.service
      # carries OOMScoreAdjust=100 while nixbld sits at 0, so a 12 GB rustc outranks
      # every session process. Kill inside the build cgroup instead.
      systemd.services.nix-daemon.serviceConfig = {
        MemoryHigh = "40G";
        MemoryMax = "48G";
        # Builds inherit it, so under system-wide pressure they die before the
        # session does. 100 is user@.service's.
        OOMScoreAdjust = 250;
      };

      # An OOM took the whole box with fundies-server at 38-45 GB anon RSS.
      # Kill and restart it inside its own cgroup instead. The caps sit on the template, so each
      # of the two instances a rollout runs side by side carries them.
      systemd.services."fundies-server@".serviceConfig = {
        MemoryHigh = "24G";
        MemoryMax = "32G";
      };

      # Rebuilds yield the CPU to whatever I am doing. No IO class: both NVMEs
      # run `none`, which ignores it.
      nix.daemonCPUSchedPolicy = "idle";

      # Every reboot sat 90s on a terminal scope: claude processes spawned after
      # the reboot request ignore SIGTERM until the stop timeout SIGKILLs them.
      systemd.user.settings.Manager.DefaultTimeoutStopSec = "10s";

      nixpkgs = {
        config.allowUnfree = true;
        # No `cudaCapabilities` here. Narrowing it to sm_89 did shrink the
        # local ollama-cuda build (747 MiB, one arch), but it also changed the
        # derivation's arch list, so the one build cache.nixos-cuda.org has
        # (all ten arches, 1.2 GiB) stopped matching and every nixpkgs bump
        # recompiled. sm_89 is in the default list, so the 4090 is still native.
        overlays = [
          # puts `rust-bin` in scope for packages/dev/rust-toolchain.nix.
          # Everything it provides is fetched from static.rust-lang.org rather
          # than built, so this costs a download, not a compile.
          rust-overlay.overlays.default

          # Every agent CLI this machine runs, from numtide/llm-agents.nix. This
          # is the only place it is read: it shadows the nixpkgs names -
          # claude-code, codex, handy,
          # rtk, icm, nono, tuicr, herdr - so homes/programs/*.nix and
          # packages/*.nix go on saying pkgs.claude-code and pkgs.rtk without
          # knowing where they came from.
          #
          # `opencode` is that flake's `opencode2`. Upstream v2's binary really is
          # called `opencode`, which llm-agents renames so it can coexist with
          # v1's; only v2 is used here, and the HM module, the serve unit, the
          # state directory and the agent instructions all say `opencode`, so the
          # symlink buys the name back. A symlinkJoin rather than an
          # overrideAttrs: an override would rebuild llm-agents' cached path,
          # this keeps its patched binary and only adds a link.
          #
          # `reasonix` is the one package that is overridden, and not by
          # rebuilding it either - see the wrapper below for the two env defaults
          # this machine wants and llm-agents does not set.
          (
            final: _prev:
            let
              sys = final.stdenv.hostPlatform.system;
              lm = llm-agents.packages.${sys};
            in
            {
              claude-code = lm.claude-code;
              codex = lm.codex;
              opencode2 = lm.opencode2;
              rtk = lm.rtk;
              icm = lm.icm;
              funes = lm.funes;
              nono = lm.nono;
              terminal-browser = lm.terminal-browser;
              openresearch = lm.openresearch;
              tuicr = lm.tuicr;
              ccusage = lm.ccusage;
              codegraph = lm.codegraph;
              jscpd = lm.jscpd;
              # ck is wrapped because it opens ~50 threads here - 16 named
              # tokio-rt-worker plus 33 unnamed - and spins them through an
              # index. Nothing configures that, and the reason sits one level
              # below ck: ck passes no thread count to fastembed (its InitOptions
              # is built with model, cache dir and max_length only), and
              # fastembed's own InitOptions has no thread field to pass - it
              # hardcodes available_parallelism() in text_embedding/impl.rs. So
              # no ck flag, no env var (the only two named ones are
              # CK_MCP_ALLOWED_ROOTS and CK_CHUNK_QUERY_DIR) and no config file
              # other than ck/tui.json can reach it. Confining the process is
              # what works: on the dotfiles repo 32 CPUs burned 6m34s to finish
              # in 13.1s, and 16 burned 3m27s to finish in 13.2s. The cost is
              # that the threads are confined to 0-15 rather than merely capped.
              ck = final.writeShellScriptBin "ck" ''
                exec ${final.util-linux}/bin/taskset -c 0-15 ${lm.ck}/bin/ck "$@"
              '';
              plannotator-tui = lm.plannotator-tui;
              agent-browser = lm.agent-browser;
              handy = lm.handy;

              # llm-agents' herdr, relinked with lld - the one binding here that
              # is rebuilt rather than merely repackaged. Theirs does not link
              # on this machine: rustc passes `-Wl,--eh-frame-hdr`, and ld.bfd then
              # rejects the FDEs in the vendored zig-built libghostty-vt with
              # ".eh_frame_hdr refers to overlapping FDEs". mold gets past that and
              # then refuses zig's compiler_rt.o outright (undefined symbols with
              # no name at all). lld links it and keeps the .eh_frame_hdr table;
              # turning the header off links too, but throws that table away.
              #
              # Overriding costs no substitution: this output path is not in
              # numtide's cache either way, which is the same reason there is
              # nothing to preserve here the way the reasonix wrapper preserves
              # theirs. Delete it when their derivation links on its own.
              herdr = lm.herdr.overrideAttrs (old: {
                nativeBuildInputs = (old.nativeBuildInputs or [ ]) ++ [ final.lld ];
                RUSTFLAGS = "-C link-arg=-fuse-ld=lld";
              });

              opencode = final.symlinkJoin {
                name = "opencode-${lm.opencode2.version}";
                paths = [ lm.opencode2 ];
                # The link has to be absolute because the second line removes
                # its target: symlinkJoin links every file of the input, so
                # llm-agents' `opencode2` name comes along and would sit on PATH
                # next to this one. Nothing here asks for that name.
                postBuild = ''
                  ln -s ${lm.opencode2}/bin/opencode2 "$out/bin/opencode"
                  rm "$out/bin/opencode2"
                '';
                inherit (lm.opencode2) version;
                meta = lm.opencode2.meta // {
                  mainProgram = "opencode";
                };
              };

              # llm-agents wraps reasonix with codegraph, ripgrep and bubblewrap
              # on PATH but leaves the environment alone. Three things go on top,
              # all in reasonix.nu, which is what stands in front of the binary:
              #
              # REASONIX_TELEMETRY=0 is this machine's standing choice - see
              # homes/programs/ai-context.nix for the other tools it is set for.
              #
              # The other is the renderer. reasonix has exactly one that stays
              # out of the alternate screen and appends to the terminal's own
              # scrollback, and since 2.28.0 `reasonix tui --inline` is the only
              # way to ask for it: the Termux sniff that used to select it is
              # gone from the binary, so the TERMUX_VERSION this wrapper set for
              # the same purpose went inert on that bump. Unasked, a zellij pane
              # running reasonix keeps alt-screen content only, and Ctrl+S and
              # the wheel stop at the top of the current frame.
              #
              # The third is the approval posture: YOLO for the interactive
              # sessions the router starts itself, since no config key can set
              # it - see the note at the top of reasonix.nu.
              #
              # Wrapped as a symlinkJoin rather than an overrideAttrs so the Go
              # binary stays the one llm-agents built, which substitutes; an
              # override would recompile it on this machine on every bump.
              reasonix = final.symlinkJoin {
                name = "reasonix-${lm.reasonix.version}";
                paths = [ lm.reasonix ];
                postBuild = ''
                  # reasonix-bin is llm-agents' own entry point, left beside the
                  # router, which finds it by its own directory.
                  mv "$out/bin/reasonix" "$out/bin/reasonix-bin"
                  install -m 755 ${./reasonix.nu} "$out/bin/reasonix"
                '';
                inherit (lm.reasonix) version meta;
              };

              # mcptoon installs an agent-visible skill for every coding agent it
              # detects, and its config module does that on *import* - so any
              # invocation, `mcptoon --help` included, drops a SKILL.md into
              # ~/.claude/skills, ~/.codex/skills, ~/.agents/skills and friends,
              # all of which this repo generates. Measured, not assumed: a run
              # against a scratch HOME created six of them before printing help.
              #
              # Its own escape hatch is MCPTOON_SKIP_SELF_HEAL, so the wrapper
              # forces it rather than defaulting it - a guard a stray environment
              # variable can lift is not a guard. The store binary is still there
              # unwrapped if the skill install is ever wanted deliberately.
              mcptoon = final.symlinkJoin {
                name = "mcptoon-${lm.mcptoon.version}";
                paths = [ lm.mcptoon ];
                nativeBuildInputs = [ final.makeBinaryWrapper ];
                postBuild = ''
                  wrapProgram "$out/bin/mcptoon" \
                    --set MCPTOON_SKIP_SELF_HEAL 1
                '';
                inherit (lm.mcptoon) version meta;
              };
            }
          )

          (final: prev: {
            pythonPackagesExtensions = prev.pythonPackagesExtensions ++ [
              (pyFinal: pyPrev: {
                # curl-cffi (pulled in by yt-dlp) has a handful of tests that
                # assume working DNS/TLS against 127.0.0.1, which the nix
                # sandbox doesn't provide. The other ~370 still run.
                curl-cffi = pyPrev.curl-cffi.overridePythonAttrs (old: {
                  disabledTests = (old.disabledTests or [ ]) ++ [
                    "test_verify"
                    "test_delete_cookies"
                  ];
                });
              })
            ];
          })

          # bookokrat, the terminal EPUB/PDF/DJVU reader. Not in nixpkgs, so it
          # comes from its own flake - flake.nix holds the why, the input and
          # the test override.
          bookokratOverlay
        ];
        flake = {
          setFlakeRegistry = true;
          setNixPath = true;
        };
      };

      services.journald.settings.Journal = {
        MaxFileSec = "1day";
        MaxRetentionSec = "1month";
        SystemMaxUse = "2G";
      };

      # Shows what changed before every switch, from srvos's update-diff. A
      # pre-switch check rather than an activation script, so it prints ahead of
      # the switch; `|| true` because a failing check would abort it.
      system.preSwitchChecks.update-diff = ''
        incoming="''${1-}"
        if [[ -e /run/current-system && -e "$incoming" ]]; then
          ${lib.getExe pkgs.dix} diff /run/current-system "$incoming" || true
        fi
      '';

      # New-style user creation, as srvos defaults to. Try with `nixos-rebuild
      # test` first: mutableUsers stays true here, so the install-time password
      # has to survive it.
      services.userborn.enable = true;

      # Drops the /lib/ld-linux.so.2 stub. alsa.support32Bit is on above, so
      # undo this if a 32-bit binary stops finding its loader.
      environment.ldso32 = null;

      system.stateVersion = "26.05";
    }
  )
  agenix.nixosModules.age
  home-manager.nixosModules.home-manager
  {
    home-manager.useGlobalPkgs = true;
    # Install user packages into /etc/profiles/per-user/yt (managed by NixOS)
    # rather than ~/.nix-profile. Conventional when running home-manager as a
    # NixOS module, and it keeps HM out of the profile that `nix profile`
    # owns. Note: does NOT help gnome-shell notice newly added .desktop
    # entries - that still needs a re-login, since this path gets swapped
    # wholesale on activation too.
    home-manager.useUserPackages = true;

    # programs.claude-code takes ownership of ~/.claude/CLAUDE.md and
    # ~/.claude/settings.json, which already exist as plain files. Without a
    # backup extension, activation aborts rather than clobbering them; with it,
    # the originals are moved to *.hm-bak on the first rebuild.
    home-manager.backupFileExtension = "hm-bak";
    home-manager.users.yt = (
      {
        pkgs,
        config,
        lib,
        ...
      }:
      let
        # dconf needs a type for an empty array; a bare [] is ambiguous
        noKey = lib.hm.gvariant.mkEmptyArray lib.hm.gvariant.type.string;
      in
      {
        imports = [
          agenix.homeManagerModules.default
          # nix-index with a prebuilt database, plus comma: `, sqlite3` runs a
          # command that is not installed, instead of "command not found"
          nix-index-database.homeModules.nix-index
          ../../homes/niri
          {
            options.dbus.packages = lib.mkOption {
              # Both packages already export their activation files through the user profile.
              apply = lib.filter (
                package: package != config.programs.ghostty.package && package != config.services.mako.package
              );
            };
          }
          # Shared MCP registry first - all four agents read it.
          ../../homes/programs/ai-mcp.nix
          ../../homes/programs/claude-code.nix
          ../../homes/programs/opencode.nix
          ../../homes/programs/codex.nix
          # ~/.reasonix/config.toml, which is what turns that registry into
          # plugins for the fourth agent. Last of the four on purpose: it reads
          # programs.mcp.servers, including crw's entry below.
          ../../homes/programs/reasonix.nix
          # Sandboxed launchers over those three, nono-claude / nono-codex /
          # nono-reasonix. After them on purpose: it reads
          # programs.claude-code.finalPackage and programs.codex.package.
          ../../homes/programs/nono.nix
          # Serves that same opencode over the mesh, for the phone.
          ../../homes/programs/opencode-server.nix
          # Registers its own MCP server next to the units it talks to.
          ../../homes/programs/crw.nix
          # ~/.symposium/config.toml, so `cargo agents init` never has to run.
          ../../homes/programs/symposium.nix
          # ~/.cargo/config.toml, which is what makes rustc cache through sccache
          # and link with mold.
          ../../homes/programs/cargo.nix
          # The server those builds talk to, so that it belongs to systemd rather
          # than to whichever client happened to compile first.
          ../../homes/programs/sccache.nix
          # ctrl-space command search. Seeds its own store, so it is a module
          # rather than a programs entry.
          ../../homes/programs/intelli-shell
          # Monday-morning digest of releases in my starred repos.
          ../../homes/programs/starred-digest
          # `programs.gh`'s config.yml, plus the agenix PAT that the agent entry
          # points read as GH_TOKEN at launch. A module rather than a
          # `programs.gh = ...` fragment because it also declares a secret.
          ../../homes/programs/gh.nix
          # The pueued user service and ~/.config/pueue/pueue.yml, so a queue
          # outlives the terminal that started it.
          ../../homes/programs/pueue.nix
          # An hourly reading of / with a toast once it crosses 90%. The last
          # boot that filled the disk failed journald, nix-daemon and most user
          # units at once; this says so while there is still room to act.
          ../../homes/programs/disk-space-guard.nix
          # The ccusage prompt segment. Separate from homes/common.nix's starship
          # block because it needs a package only strix has.
          ../../homes/programs/ccusage.nix
          # Seeds ~/.config/openlogi/config.toml for the MX Master 3S, once.
          ../../homes/programs/openlogi.nix
          # The ten-minute stop Handy has no setting for. A tap on the shortcut
          # locks a recording on until the next press, and nothing else ends it.
          ../../homes/programs/handy-recording-timeout.nix
          # ~/.config/terminal-browser/settings.json, which no upstream module
          # writes, so the render settings it would otherwise take by default
          # are declared there instead.
          ../../homes/programs/terminal-browser.nix
          # `programs.zed-editor`: Zed's settings and its share of the MCP
          # list. A module rather than a line in packages/gui.nix because the
          # settings have to be merged into the file the editor owns.
          ../../homes/programs/zed.nix

          # The `taste` skill's browser inspector (registered in
          # homes/programs/ai-skills.nix) drives a real Chrome over the DevTools
          # protocol, and its scripts/lib/cdp.mjs resolves that browser from
          # CHROME_PATH before falling back to a list of well-known paths -
          # whose only Linux entries are /usr/bin/chromium and friends, none of
          # which exist on NixOS. Without this the agent gets "No Chrome/Edge/
          # Chromium found" and the measured half of the skill is dead.
          #
          # A module rather than `programs.nushell.extraEnv` beside `home`
          # below, because `programs` is already built by the `//` merge at the
          # bottom of this block and a second `programs` in the same attrset is
          # a redefinition. A module also merges per-option, so
          # homes/common.nix's nushell set survives untouched.
          #
          # Strix only, deliberately: homes/common.nix shares
          # homes/programs/nushell.nix with bee and hetz, and naming
          # pkgs.chromium there would pull its closure onto two servers that
          # have no agents to run the inspector with. chromium is already in
          # strix's closure - packages/ai/crw.nix builds against it - so this is
          # a reference to a path that exists, not a new build. Node 22+ for the
          # rest of the skill's scripts comes from nodejs-slim in packages/ai.nix.
          ({ pkgs, lib, ... }: {
            programs.nushell.extraEnv = ''
              $env.CHROME_PATH = "${lib.getExe pkgs.chromium}"
            '';
          })

          # pkg-config searches only its own store path, so it never sees the
          # openssl.pc that packages/dev/tools.nix installs into the profile -
          # and openssl-sys, which is what native-tls builds through, then
          # fails before it can link anything. The profile is the whole path
          # rather than openssl's own, so every dev output installed there is
          # found the same way. Nushell's env rather than
          # home.sessionVariables: the nushell module never loads the latter.
          ({ config, ... }: {
            programs.nushell.extraEnv = ''
              $env.PKG_CONFIG_PATH = "${config.home.profileDirectory}/lib/pkgconfig"
            '';
          })

          # moviebox-tui (packages/gui.nix): play in mpv, and draw posters over
          # ghostty's kitty graphics protocol rather than relying on detection.
          # Nushell's env, as above - the module never loads home.sessionVariables.
          {
            programs.nushell.extraEnv = ''
              $env.MOVIEBOX_PLAYER = "mpv"
              $env.MOVIEBOX_IMAGE_PROTOCOL = "kitty"
            '';
          }
        ];

        home = {
          username = "yt";
          # fresh home, no prior state to migrate, so track the current release.
          # NOTE: system.stateVersion above deliberately stays at 26.05 - that one
          # pins stateful service layouts and should keep the install-time value.
          stateVersion = "26.11";

          # ssh will not create the ControlPath directory itself; without it
          # multiplexing dies with `unix_listener: cannot bind to path ...`
          file.".ssh/control/.keep".text = "";

          packages =
            with pkgs;
            [
              # process viewer is `bottom` (btm), from basic_cli_set.nix below
              nvtop # intel + nvidia
              smartmontools
              pciutils
              usbutils
              # The patched rustic the backup units run, so an operator can inspect
              # and restore with the same binary: `sudo rustic snapshots` finds it
              # because sudo keeps the caller's PATH. Store path, not nixpkgs'.
              (import ../../modules/rustic-package.nix pkgs)
            ]
            ++ (import ../../packages/basic_cli_set.nix { inherit pkgs; })
            ++ (import ../../packages/ai.nix { inherit pkgs; })
            ++ (import ../../packages/linux_cli_set.nix { inherit pkgs; })
            ++ (import ../../packages/gui.nix { inherit pkgs; })
            ++ (import ../../packages/office.nix { inherit pkgs; })
            ++ (import ../../packages/data.nix { inherit pkgs; })
            ++ (import ../../packages/package_managers.nix { inherit pkgs; })
            ++ (import ../../packages/dev/rust.nix { inherit pkgs; })
            # rustc/cargo/clippy/rustfmt/rust-analyzer at stable latest, plus the
            # cargo subcommands worth having on PATH. Workstation only - it needs
            # the rust-overlay overlay applied above.
            ++ (import ../../packages/dev/rust-toolchain.nix { inherit pkgs; })
            ++ (import ../../packages/dev/python.nix { inherit pkgs; })
            # general dev and debugging tools an agent expects to find
            ++ (import ../../packages/dev/tools.nix { inherit pkgs; })
            ++ (import ../../packages/dev/nix.nix { inherit pkgs; });
        };

        # The module defaults to ~/.ssh/id_ed25519 and id_rsa, neither of which
        # the secrets are encrypted to.
        age.identityPaths = [ "/home/yt/.ssh/id_ed25519_pq" ];

        age.secrets.deepseek-api-key = {
          file = ../../secrets/deepseek.api.key.age;
          path = "${config.home.homeDirectory}/.reasonix/.env";
        };

        # The same ciphertext again, for the second Reasonix home that
        # `nono-reasonix` runs with (homes/programs/nono.nix). Separate entry
        # rather than a symlink between the two so that neither home depends on
        # the other existing.
        age.secrets.deepseek-api-key-nono = {
          file = ../../secrets/deepseek.api.key.age;
          path = "${config.home.homeDirectory}/.reasonix-nono/.env";
        };

        news.display = "silent";

        fonts.fontconfig.enable = true;

        # Pinning the default browser declaratively. Left OFF for now: owning
        # ~/.config/mimeapps.list makes it a read-only store symlink, so no app
        # can register a handler at runtime any more - claude-code writes to
        # this file to register claude-cli:// for claude.ai deep links.
        #
        # Not strictly needed while epiphany is excluded: firefox is then the
        # only registered https handler, so GNOME picks it anyway. Re-enable
        # if the default ever drifts.
        #
        # xdg.mimeApps = {
        #   enable = true;
        #   defaultApplications = {
        #     "text/html" = "firefox.desktop";
        #     "x-scheme-handler/http" = "firefox.desktop";
        #     "x-scheme-handler/https" = "firefox.desktop";
        #     "x-scheme-handler/about" = "firefox.desktop";
        #     "x-scheme-handler/unknown" = "firefox.desktop";
        #     "x-scheme-handler/claude-cli" = "claude-code-url-handler.desktop";
        #   };
        # };

        # Tridactyl's rc file. Not a home-manager module, so it is wired by
        # hand; `programs.firefox.nativeMessagingHosts` in firefox.nix is what
        # actually lets the extension read it.
        xdg.configFile."tridactyl/tridactylrc".text = import ../../homes/programs/tridactylrc.nix {
          inherit pkgs;
        };

        # super+t -> new ghostty window
        dconf.settings = {
          "org/gnome/settings-daemon/plugins/media-keys" = {
            custom-keybindings = [
              "/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/ghostty/"
            ];
          };
          "org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/ghostty" = {
            name = "Ghostty";
            command = "${pkgs.ghostty}/bin/ghostty";
            binding = "<Super>t";
          };

          # Key repeat: GNOME ships 500ms before the first repeat and 30ms
          # between them (~33/s). Both are sluggish for helix/vim-style
          # movement. `delay` is the hold time before repeating starts and
          # `repeat-interval` is the gap between repeats, both in ms - so
          # smaller is faster for each.
          #
          # niri does not read dconf; homes/niri/config.kdl.nix carries the
          # matching values for that session (as a rate in Hz: 20ms = 50/s).
          #
          # Both are uint32 in the schema; a bare nix int serialises as int32
          # and dconf silently refuses to load it.
          "org/gnome/desktop/peripherals/keyboard" = {
            delay = lib.hm.gvariant.mkUint32 200;
            repeat-interval = lib.hm.gvariant.mkUint32 20;
            repeat = true;
          };

          # super+left/right moves the window to the workspace on that side and
          # follows it there. GNOME binds those to mutter's toggle-tiled-*,
          # which only snaps the window to half of the *current* workspace, so
          # clear those first - a key bound in two schemas fires neither
          # reliably.
          #
          # Workspaces are dynamic, so "right" off the end creates a new one.
          "org/gnome/mutter/keybindings" = {
            toggle-tiled-left = noKey;
            toggle-tiled-right = noKey;
          };
          "org/gnome/desktop/wm/keybindings" = {
            # keeping the stock super+shift+pgup/pgdn as a second binding
            move-to-workspace-left = [
              "<Super>Left"
              "<Super><Shift>Page_Up"
            ];
            move-to-workspace-right = [
              "<Super>Right"
              "<Super><Shift>Page_Down"
            ];
          };
        };

        programs =
          import ../../homes/common.nix { inherit pkgs config lib; }
          // (import ../../homes/programs/git.nix { inherit pkgs; })
          // {
            ghostty = import ../../homes/programs/ghostty.nix { inherit pkgs; };
            firefox = import ../../homes/programs/firefox.nix { inherit pkgs; };
            # Keeps the cache behind a bare `tldr <cmd>` fresh, via the
            # services.tldr-update user timer this pulls in.
            tealdeer = import ../../homes/programs/tealdeer.nix { inherit pkgs; };
            nix-index-database.comma.enable = true;

          };
      }
    );
  }
]
