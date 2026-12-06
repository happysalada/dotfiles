#!/usr/bin/env nu
# Daily balance for one btrfs filesystem. A usage filter only selects chunks
# below its threshold, so a fixed one goes dead once the filesystem fills past
# it: the data balance escalates until there is room for another metadata
# chunk, and metadata is compacted only when it cannot grow.

def main [path: string, --dry-run] {
  balance-data $path $dry_run
  balance-metadata $path $dry_run
}

# Metadata chunks grow in 256 MiB steps, so this is plenty of headroom and
# still small next to a 1.8 TiB device.
const min_unallocated = 34359738368

# Without unallocated space btrfs cannot grow metadata, even with hundreds of
# GiB free inside data chunks - that is what ran the root filesystem out of
# space. Escalate until the pool can hold the next metadata chunk again.
def balance-data [path: string, dry_run: bool] {
  for threshold in [5 10 20 30 50] {
    if (unallocated $path) >= $min_unallocated { return }
    balance $path $"-dusage=($threshold)" $dry_run
  }
}

# Compaction only pays when metadata cannot grow: relocating chunks under 95%
# used is the expensive pass, and it is worth it only for the unallocated space
# it returns. With headroom, the cheap filter keeps the sparse tail in check.
def balance-metadata [path: string, dry_run: bool] {
  let filter = if (unallocated $path) < $min_unallocated { "-musage=95" } else { "-musage=50" }
  balance $path $filter $dry_run
}

def balance [path: string, filter: string, dry_run: bool] {
  print $"btrfs balance start ($filter) ($path)"
  if not $dry_run { ^btrfs balance start $filter $path }
}

# "    Device unallocated:              181463420928"
def unallocated [path: string] {
  ^btrfs filesystem usage --raw $path
  | lines
  | where {|l| $l | str trim | str starts-with 'Device unallocated:' }
  | first
  | str trim
  | split row --regex '\s+'
  | last
  | into int
}
