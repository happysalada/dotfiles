#!/usr/bin/env nu
# Weekly balance for one btrfs filesystem. A usage filter only selects chunks
# below its threshold, so a fixed one goes dead once the filesystem fills past
# it: the data balance escalates until there is room for another metadata
# chunk, and metadata is only compacted when enough of it is wasted.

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

# Compaction only pays once this much metadata sits in chunks it can be moved
# out of; below it the cheap filter alone keeps the sparse tail in check.
const min_waste = 8589934592

def balance-metadata [path: string, dry_run: bool] {
  let m = (metadata-usage $path)
  # Below the waste trigger the sparse tail is small and the cheap filter is
  # enough; above it, compact almost everything so the returned chunks pay for
  # the rewrite.
  let filter = if ($m.total - $m.used) >= $min_waste { "-musage=95" } else { "-musage=50" }
  balance $path $filter $dry_run
}

def balance [path: string, filter: string, dry_run: bool] {
  print $"btrfs balance start ($filter) ($path)"
  if not $dry_run { ^btrfs balance start $filter $path }
}

# "Metadata, DUP: total=824633720832, used=605247762432"
def metadata-usage [path: string] {
  let fields = (^btrfs filesystem df --raw $path
    | lines
    | where {|l| $l | str starts-with 'Metadata' }
    | first
    | parse --regex 'total=(?<total>\d+), used=(?<used>\d+)'
    | first)
  { total: ($fields.total | into int), used: ($fields.used | into int) }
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
