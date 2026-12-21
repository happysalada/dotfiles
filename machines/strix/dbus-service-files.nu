#!/usr/bin/env nu

def main [generated: path, profile_services: path, out: path] {
    mkdir $out
    write_config $generated $out system []
    # The standard session directories already include the system profile via XDG_DATA_DIRS.
    write_config $generated $out session (service_files $profile_services)
}

def write_config [generated: path, out: path, scope: string, already_loaded: list<record>] {
    let name = $"($scope).conf"
    mut xml = open --raw ($generated | path join $name)
    let dirs = $xml | parse -r '<servicedir>(?<dir>[^<]+)</servicedir>' | get dir | enumerate
    mut seen = $already_loaded

    for entry in $dirs {
        let dest = $out | path join $scope ($entry.index | into string)
        mut kept = false
        for file in (service_files $entry.item) {
            if $file not-in $seen {
                mkdir $dest
                ^ln -s -- $file.target ($dest | path join $file.name)
                $seen = $seen | append $file
                $kept = true
            }
        }
        let tag = $"<servicedir>($entry.item)</servicedir>"
        let replacement = if $kept { $"<servicedir>($dest)</servicedir>" } else { '' }
        $xml = $xml | str replace $tag $replacement
    }

    $xml | save ($out | path join $name)
}

def service_files [dir: path] {
    if not ($dir | path exists) { return [] }
    ls -a $dir | where name ends-with '.service' | get name | each {|file|
        {name: ($file | path basename), target: (^realpath -- $file | str trim)}
    }
}
