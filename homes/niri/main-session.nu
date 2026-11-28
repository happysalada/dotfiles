#!/usr/bin/env nu
# Workspace "main" opens as three equal columns, left to right: the main zellij
# session, the `yt` firefox profile, the dotfiles zellij session.
#
# niri places a new column where it maps, and a cold browser takes seconds where
# ghostty takes milliseconds - spawn all three at once and the browser lands on
# the right instead of in the middle. Waiting for its window before starting the
# third is the only ordering knob niri exposes, so that is what this does.
#
# Paths come in as arguments because niri's spawn-at-startup cannot interpolate
# them at the call site, and because a script with no store paths baked in can
# be run by hand.
def main [
    --terminal: string # ghostty
    --firefox: string # the home-manager-wrapped firefox
    --zellij: string
    --niri: string = "niri"
] {
    ^$terminal --class=yt.term.main -e $zellij attach --create main
    ^$firefox -P yt --name yt.browser.yt

    # 30s is generous for a cold browser and still leaves the session usable if
    # it never maps - the terminal then opens second instead of third.
    for attempt in 1..120 {
        if (^$niri msg --json windows | str contains '"app_id":"yt.browser.yt"') {
            break
        }
        sleep 250ms
    }

    ^$terminal --class=yt.term.dotfiles --working-directory=/home/yt/dotfiles -e $zellij attach --create dotfiles
}
